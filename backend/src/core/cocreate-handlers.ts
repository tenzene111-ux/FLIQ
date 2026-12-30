import { z } from "zod";
import { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import { CREDIT_ROLES, MAX_CONTRIBUTORS, OWNER_MIN_SHARE, logLineage, promisedShare } from "./dna.js";
import {
  EDITING_NOW_MS,
  INVITE_PERMISSIONS,
  MAX_MEMBERS,
  canComment,
  canEdit,
  checkDoc,
  mergeDocs,
  settle,
  summarize,
  type Conflict,
  type Doc,
} from "./cocreate.js";

// FLIQ CO-CREATE request handlers (/api/cocreate/...), shared by the
// website's route and the AWS API's controller so both answer alike. Rate
// limits stay with each server.

export type Viewer = { id: string; isAdmin: boolean } | null;
type Query = { since?: string | null; editing?: string | null };
type Tx = Prisma.TransactionClient;

const brief = serializeUserBrief;
const asDoc = (v: unknown): Doc => (v && typeof v === "object" && !Array.isArray(v) ? (v as Doc) : {});
const json = (d: Doc) => d as Prisma.InputJsonValue;

const memberInclude = { user: { select: publicUserSelect } } as const;
type MemberRow = Prisma.CoProjectMemberGetPayload<{ include: typeof memberInclude }>;

async function loadProject(id: string) {
  return prisma.coProject.findUnique({
    where: { id },
    include: { members: { include: memberInclude, orderBy: { createdAt: "asc" } } },
  });
}
type ProjectRow = NonNullable<Awaited<ReturnType<typeof loadProject>>>;

const memberOf = (p: ProjectRow, userId: string) => p.members.find((m) => m.userId === userId) ?? null;
const activeMembers = (p: ProjectRow) => p.members.filter((m) => m.status === "active");

function serializeMember(m: MemberRow) {
  return {
    user: brief(m.user),
    permission: m.permission,
    creditRole: m.creditRole,
    status: m.status,
    sharePct: m.sharePct,
    shareStatus: m.shareStatus,
    editingNow: m.status === "active" && !!m.lastSeenAt && Date.now() - m.lastSeenAt.getTime() < EDITING_NOW_MS,
    joinedAt: m.joinedAt?.toISOString() ?? null,
  };
}

/** Owner's share once everyone else's accepted share is taken off. */
const ownerShare = (p: ProjectRow) =>
  100 - p.members.filter((m) => m.permission !== "owner" && m.shareStatus === "accepted").reduce((a, m) => a + m.sharePct, 0);

async function serializeProject(p: ProjectRow, viewerId: string, withDoc: boolean) {
  const me = memberOf(p, viewerId)!;
  const [comments, suggestions] = await Promise.all([
    prisma.coProjectComment.count({ where: { projectId: p.id, resolved: false } }),
    prisma.coProjectSuggestion.count({ where: { projectId: p.id, status: "pending" } }),
  ]);
  return {
    id: p.id,
    title: p.title,
    status: p.status,
    version: p.version,
    videoId: p.videoId,
    owner: brief(p.members.find((m) => m.permission === "owner")!.user),
    me: { permission: me.permission, status: me.status, sharePct: me.sharePct, shareStatus: me.shareStatus, creditRole: me.creditRole },
    members: p.members.filter((m) => m.status === "active" || m.status === "invited").map(serializeMember),
    ownerSharePct: ownerShare(p),
    openComments: comments,
    pendingSuggestions: suggestions,
    hasEdit: Object.keys(asDoc(p.doc)).length > 0,
    doc: withDoc && me.status === "active" ? asDoc(p.doc) : undefined,
    createdAt: p.createdAt.toISOString(),
    updatedAt: p.updatedAt.toISOString(),
  };
}

async function notify(recipientId: string, actorId: string, projectId: string, text: string, videoId: string | null = null) {
  if (recipientId === actorId) return;
  await prisma.notification
    .create({ data: { recipientId, actorId, type: "cocreate", coProjectId: projectId, videoId, commentText: text.slice(0, 300) } })
    .catch(() => undefined);
}
async function notifyAll(p: ProjectRow, actorId: string, text: string, videoId: string | null = null) {
  for (const m of activeMembers(p)) await notify(m.userId, actorId, p.id, text, videoId);
}

/**
 * Saves [doc] as the next version, but only if nobody saved in between
 * (the version number is checked in the same write). Returns null when
 * someone else got there first.
 */
async function saveVersion(p: { id: string; version: number; doc: unknown }, doc: Doc, authorId: string, summary?: string) {
  return prisma.$transaction(async (tx: Tx) => {
    const next = p.version + 1;
    const changed = await tx.coProject.updateMany({ where: { id: p.id, version: p.version }, data: { version: next, doc: json(doc) } });
    if (changed.count === 0) return null;
    await tx.coProjectVersion.create({
      data: { projectId: p.id, version: next, doc: json(doc), authorId, summary: summary ?? summarize(asDoc(p.doc), doc) },
    });
    return next;
  });
}

async function versionDoc(projectId: string, version: number): Promise<Doc | null> {
  const row = await prisma.coProjectVersion.findUnique({ where: { projectId_version: { projectId, version } }, select: { doc: true } });
  return row ? asDoc(row.doc) : null;
}

/**
 * Saves a change someone made starting from [baseVersion]. If others saved
 * meanwhile, both are merged; parts both changed differently come back as
 * conflicts (nothing is saved then) for the person to pick.
 */
async function saveChange(projectId: string, baseVersion: number, mine: Doc, authorId: string, prefer: "mine" | "theirs" | null, summary?: string) {
  for (let attempt = 0; attempt < 4; attempt++) {
    const p = await prisma.coProject.findUnique({ where: { id: projectId }, select: { id: true, version: true, doc: true } });
    if (!p) return { error: fail("Project not found", 404) };
    if (baseVersion > p.version) return { error: fail("That version doesn't exist yet. Reload the project.", 409) };
    let doc = mine;
    let merged = false;
    let conflicts: Conflict[] = [];
    if (baseVersion < p.version) {
      const base = await versionDoc(p.id, baseVersion);
      if (!base) return { error: fail("That version is gone. Reload the project.", 409) };
      const m = mergeDocs(base, mine, asDoc(p.doc));
      conflicts = m.conflicts;
      doc = conflicts.length && prefer ? settle(m.doc, conflicts, prefer) : m.doc;
      merged = true;
      if (conflicts.length && !prefer) {
        return {
          conflict: {
            status: 409,
            body: {
              error: "Someone changed the same part at the same time. Pick which to keep.",
              conflicts,
              merged: m.doc,
              version: p.version,
              doc: asDoc(p.doc),
            },
          } satisfies Reply,
        };
      }
    }
    if (stableEq(doc, asDoc(p.doc))) return { version: p.version, doc, merged, unchanged: true };
    const version = await saveVersion(p, doc, authorId, summary);
    if (version !== null) return { version, doc, merged, conflictsSettled: conflicts.length };
  }
  return { error: fail("Lots of people are saving at once. Try again.", 409) };
}
const stableEq = (a: Doc, b: Doc) => JSON.stringify(sortKeys(a)) === JSON.stringify(sortKeys(b));
function sortKeys(v: unknown): unknown {
  if (Array.isArray(v)) return v.map(sortKeys);
  if (v && typeof v === "object") return Object.fromEntries(Object.keys(v as object).sort().map((k) => [k, sortKeys((v as Record<string, unknown>)[k])]));
  return v;
}

const createSchema = z.object({ title: z.string().trim().min(1).max(80) });
const docSchema = z.object({ baseVersion: z.number().int().min(0), doc: z.unknown(), prefer: z.enum(["mine", "theirs"]).optional() });
const inviteSchema = z.object({
  username: z.string().trim().min(1).max(40),
  permission: z.enum(INVITE_PERMISSIONS).default("editor"),
  creditRole: z.enum(CREDIT_ROLES).default("co_creator"),
});
const memberSchema = z.object({ permission: z.enum(INVITE_PERMISSIONS).optional(), creditRole: z.enum(CREDIT_ROLES).optional() });
const shareSchema = z.object({ sharePct: z.number().int().min(0).max(100 - OWNER_MIN_SHARE) });
const answerSchema = z.object({ accept: z.boolean() });
const commentSchema = z.object({ text: z.string().trim().min(1).max(1000), atSecond: z.number().min(0).max(3600).nullable().optional() });
const suggestSchema = z.object({ note: z.string().trim().max(300).default(""), baseVersion: z.number().int().min(0), doc: z.unknown() });
const acceptSchema = z.object({ prefer: z.enum(["suggestion", "current"]).optional() });
const publishSchema = z.object({ videoId: z.string().min(1).max(40) });

/** GET/POST /api/cocreate and everything under /api/cocreate/:id. */
export async function cocreate(method: string, path: string[], viewer: Viewer, body: unknown, query: Query = {}): Promise<Reply> {
  if (!viewer) return fail("Sign in to work on shared projects.", 401);
  const uid = viewer.id;

  if (path.length === 0) {
    if (method === "GET") {
      const rows = await prisma.coProjectMember.findMany({
        where: { userId: uid, status: { in: ["active", "invited"] } },
        include: { project: { include: { members: { include: memberInclude, orderBy: { createdAt: "asc" } } } } },
        orderBy: { project: { updatedAt: "desc" } },
        take: 100,
      });
      const projects: Awaited<ReturnType<typeof serializeProject>>[] = [];
      const invites: Awaited<ReturnType<typeof serializeProject>>[] = [];
      for (const r of rows) {
        const s = await serializeProject(r.project, uid, false);
        (r.status === "invited" ? invites : projects).push(s);
      }
      return ok({ projects, invites });
    }
    if (method === "POST") {
      const parsed = createSchema.safeParse(body);
      if (!parsed.success) return fail("Give the project a name.", 422);
      const p = await prisma.coProject.create({
        data: {
          ownerId: uid,
          title: parsed.data.title,
          members: { create: { userId: uid, permission: "owner", status: "active", joinedAt: new Date() } },
          versions: { create: { version: 0, doc: {}, authorId: uid, summary: "Started the project" } },
        },
      });
      return ok({ project: await serializeProject((await loadProject(p.id))!, uid, true) }, 201);
    }
    return fail("Not found", 404);
  }

  const [id, section, sub, action] = path;
  const p = await loadProject(id);
  const me = p ? memberOf(p, uid) : null;
  if (!p || !me || (me.status !== "active" && me.status !== "invited")) return fail("Project not found", 404);
  const active = me.status === "active";
  const perm = active ? me.permission : null;
  const isOwner = perm === "owner";
  const open = p.status === "active";

  // ---- The project itself ----
  if (!section) {
    if (method === "GET") return ok({ project: await serializeProject(p, uid, true) });
    if (method === "PATCH") {
      if (!isOwner) return fail("Only the project's owner can rename it.", 403);
      const parsed = createSchema.safeParse(body);
      if (!parsed.success) return fail("Give the project a name.", 422);
      await prisma.coProject.update({ where: { id }, data: { title: parsed.data.title } });
      return ok({ project: await serializeProject((await loadProject(id))!, uid, true) });
    }
    if (method === "DELETE") {
      if (!isOwner) return fail("Only the project's owner can delete it.", 403);
      await prisma.coProject.delete({ where: { id } });
      return ok({ deleted: true });
    }
    return fail("Not found", 404);
  }

  // ---- Joining ----
  if (section === "join" && method === "POST") {
    if (me.status !== "invited") return fail("You're already in this project.", 409);
    const parsed = answerSchema.safeParse(body ?? { accept: true });
    const accept = parsed.success ? parsed.data.accept : true;
    await prisma.coProjectMember.update({
      where: { id: me.id },
      data: accept ? { status: "active", joinedAt: new Date() } : { status: "declined" },
    });
    await notify(p.ownerId, uid, id, accept ? `joined your project "${p.title}"` : `said no to your project "${p.title}"`);
    if (!accept) return ok({ declined: true });
    return ok({ project: await serializeProject((await loadProject(id))!, uid, true) });
  }
  if (!active) return fail("Join the project first.", 403);

  if (section === "leave" && method === "POST") {
    if (isOwner) return fail("The owner can't leave. Delete the project instead.", 409);
    await prisma.coProjectMember.update({ where: { id: me.id }, data: { status: "left", lastSeenAt: null } });
    await notify(p.ownerId, uid, id, `left your project "${p.title}"`);
    return ok({ left: true });
  }

  // ---- The shared edit ----
  if (section === "doc") {
    if (method === "GET") {
      if (query.editing === "1") await prisma.coProjectMember.update({ where: { id: me.id }, data: { lastSeenAt: new Date() } });
      const fresh = (await loadProject(id))!;
      const editing = fresh.members.filter((m) => m.status === "active" && m.userId !== uid && m.lastSeenAt && Date.now() - m.lastSeenAt.getTime() < EDITING_NOW_MS);
      const since = query.since != null ? Number(query.since) : NaN;
      const editingNow = editing.map((m) => brief(m.user));
      if (Number.isFinite(since) && since === fresh.version) return ok({ version: fresh.version, changed: false, editingNow });
      return ok({ version: fresh.version, changed: true, doc: asDoc(fresh.doc), editingNow });
    }
    if (method === "PUT") {
      if (!canEdit(perm)) return fail("You can comment and suggest changes, but not edit.", 403);
      if (!open) return fail("This project has been posted, so its edit is final.", 409);
      const parsed = docSchema.safeParse(body);
      if (!parsed.success) return fail("Send the edit and the version it started from.", 422);
      const doc = checkDoc(parsed.data.doc, p.members.filter((m) => m.status === "active" || m.status === "left").map((m) => m.userId));
      if (typeof doc === "string") return fail(doc, 422);
      const r = await saveChange(id, parsed.data.baseVersion, doc, uid, parsed.data.prefer ?? null);
      if ("error" in r && r.error) return r.error;
      if ("conflict" in r && r.conflict) return r.conflict;
      await prisma.coProjectMember.update({ where: { id: me.id }, data: { lastSeenAt: new Date() } });
      return ok({ version: r.version, doc: r.doc, merged: !!r.merged });
    }
    return fail("Not found", 404);
  }

  // ---- Version history ----
  if (section === "versions") {
    if (method === "GET" && !sub) {
      const rows = await prisma.coProjectVersion.findMany({
        where: { projectId: id },
        orderBy: { version: "desc" },
        take: 200,
        select: { version: true, summary: true, authorId: true, createdAt: true },
      });
      const people = new Map(p.members.map((m) => [m.userId, brief(m.user)]));
      return ok({
        versions: rows.map((v) => ({
          version: v.version,
          summary: v.summary,
          author: v.authorId ? people.get(v.authorId) ?? null : null,
          createdAt: v.createdAt.toISOString(),
          current: v.version === p.version,
        })),
      });
    }
    const n = Number(sub);
    if (!Number.isInteger(n)) return fail("Not found", 404);
    const doc = await versionDoc(id, n);
    if (!doc) return fail("Version not found", 404);
    if (method === "GET" && !action) return ok({ version: n, doc });
    if (method === "POST" && action === "restore") {
      if (!canEdit(perm)) return fail("Only editors can restore a version.", 403);
      if (!open) return fail("This project has been posted, so its edit is final.", 409);
      const cur = await prisma.coProject.findUnique({ where: { id }, select: { id: true, version: true, doc: true } });
      const version = await saveVersion(cur!, doc, uid, `Restored version ${n}`);
      if (version === null) return fail("Someone saved just now. Try again.", 409);
      await notifyAll(p, uid, `restored version ${n} of "${p.title}"`);
      return ok({ version, doc });
    }
    return fail("Not found", 404);
  }

  // ---- People, roles and shares ----
  if (section === "members") {
    if (method === "POST" && !sub) {
      if (!isOwner) return fail("Only the project's owner can invite people.", 403);
      const parsed = inviteSchema.safeParse(body);
      if (!parsed.success) return fail("Say who to invite and what they can do.", 422);
      const user = await prisma.user.findFirst({
        where: { username: { equals: parsed.data.username.replace(/^@/, ""), mode: "insensitive" }, status: "active" },
        select: { id: true },
      });
      if (!user) return fail("No one has that username.", 404);
      if (user.id === uid) return fail("You're already the owner.", 409);
      const blocked = await prisma.blockedUser.findFirst({
        where: { OR: [{ blockerId: user.id, blockedId: uid }, { blockerId: uid, blockedId: user.id }] },
        select: { id: true },
      });
      if (blocked) return fail("You can't invite this person.", 403);
      const existing = p.members.find((m) => m.userId === user.id);
      if (existing && (existing.status === "active" || existing.status === "invited")) return fail("They're already in this project.", 409);
      const count = p.members.filter((m) => m.status === "active" || m.status === "invited").length;
      if (count >= Math.min(MAX_MEMBERS, MAX_CONTRIBUTORS)) return fail(`A project can have up to ${MAX_MEMBERS} people.`, 422);
      const data = { permission: parsed.data.permission, creditRole: parsed.data.creditRole, status: "invited", invitedById: uid, sharePct: 0, shareStatus: "none", lastSeenAt: null, joinedAt: null };
      if (existing) await prisma.coProjectMember.update({ where: { id: existing.id }, data });
      else await prisma.coProjectMember.create({ data: { projectId: id, userId: user.id, ...data } });
      await notify(user.id, uid, id, `invited you to make "${p.title}" together`);
      return ok({ project: await serializeProject((await loadProject(id))!, uid, true) }, 201);
    }
    const target = sub ? p.members.find((m) => m.userId === sub) : null;
    if (!target || (target.status !== "active" && target.status !== "invited")) return fail("Not in this project", 404);
    if (method === "PATCH" && !action) {
      if (!isOwner || target.permission === "owner") return fail("Only the owner can change people's roles.", 403);
      const parsed = memberSchema.safeParse(body);
      if (!parsed.success) return fail("Pick a role.", 422);
      await prisma.coProjectMember.update({ where: { id: target.id }, data: parsed.data });
      if (parsed.data.permission && parsed.data.permission !== target.permission) {
        await notify(target.userId, uid, id, `made you ${parsed.data.permission === "editor" ? "an editor" : `a ${parsed.data.permission}`} on "${p.title}"`);
      }
      return ok({ project: await serializeProject((await loadProject(id))!, uid, true) });
    }
    if (method === "DELETE" && !action) {
      if (!isOwner || target.permission === "owner") return fail("Only the owner can take people off.", 403);
      await prisma.coProjectMember.update({ where: { id: target.id }, data: { status: "left", lastSeenAt: null, sharePct: 0, shareStatus: "none" } });
      await notify(target.userId, uid, id, `took you off "${p.title}"`);
      return ok({ project: await serializeProject((await loadProject(id))!, uid, true) });
    }
    if (method === "POST" && action === "share") {
      if (!isOwner || target.permission === "owner") return fail("Only the owner offers shares.", 403);
      if (!open) return fail("This project has been posted.", 409);
      const parsed = shareSchema.safeParse(body);
      if (!parsed.success) return fail(`A share can be 0 to ${100 - OWNER_MIN_SHARE}%.`, 422);
      const others = p.members
        .filter((m) => m.userId !== target.userId && m.permission !== "owner" && (m.status === "active" || m.status === "invited") && (m.shareStatus === "accepted" || m.shareStatus === "proposed"))
        .reduce((a, m) => a + m.sharePct, 0);
      if (others + parsed.data.sharePct > 100 - OWNER_MIN_SHARE) {
        return fail(`Shares can add up to ${100 - OWNER_MIN_SHARE}%: you always keep at least ${OWNER_MIN_SHARE}%.`, 422);
      }
      const pct = parsed.data.sharePct;
      await prisma.coProjectMember.update({ where: { id: target.id }, data: { sharePct: pct, shareStatus: pct === 0 ? "none" : "proposed" } });
      if (pct > 0) await notify(target.userId, uid, id, `offered you ${pct}% of the gifts on "${p.title}"`);
      return ok({ project: await serializeProject((await loadProject(id))!, uid, true) });
    }
    return fail("Not found", 404);
  }

  if (section === "share" && sub === "answer" && method === "POST") {
    if (me.shareStatus !== "proposed") return fail("There's no share waiting for your answer.", 409);
    const parsed = answerSchema.safeParse(body);
    if (!parsed.success) return fail("Say yes or no.", 422);
    await prisma.coProjectMember.update({ where: { id: me.id }, data: { shareStatus: parsed.data.accept ? "accepted" : "declined" } });
    await notify(p.ownerId, uid, id, `${parsed.data.accept ? "agreed to" : "said no to"} a ${me.sharePct}% share on "${p.title}"`);
    return ok({ project: await serializeProject((await loadProject(id))!, uid, true) });
  }

  // ---- Comments ----
  if (section === "comments") {
    if (method === "GET" && !sub) {
      const rows = await prisma.coProjectComment.findMany({ where: { projectId: id }, orderBy: { createdAt: "asc" }, take: 500 });
      const people = new Map(p.members.map((m) => [m.userId, brief(m.user)]));
      return ok({
        comments: rows.map((c) => ({
          id: c.id,
          text: c.text,
          atSecond: c.atSecond,
          version: c.version,
          resolved: c.resolved,
          author: people.get(c.authorId) ?? null,
          mine: c.authorId === uid,
          createdAt: c.createdAt.toISOString(),
        })),
      });
    }
    if (method === "POST" && !sub) {
      if (!canComment(perm)) return fail("Viewers can't comment.", 403);
      const parsed = commentSchema.safeParse(body);
      if (!parsed.success) return fail("Write a comment.", 422);
      const c = await prisma.coProjectComment.create({
        data: { projectId: id, authorId: uid, text: parsed.data.text, atSecond: parsed.data.atSecond ?? null, version: p.version },
      });
      await notifyAll(p, uid, `commented on "${p.title}": ${parsed.data.text}`);
      return ok({ comment: { id: c.id } }, 201);
    }
    const c = sub ? await prisma.coProjectComment.findFirst({ where: { id: sub, projectId: id } }) : null;
    if (!c) return fail("Comment not found", 404);
    if (method === "POST" && action === "resolve") {
      if (!canEdit(perm) && c.authorId !== uid) return fail("Only editors or the writer can mark this done.", 403);
      const parsed = z.object({ resolved: z.boolean() }).safeParse(body ?? { resolved: true });
      await prisma.coProjectComment.update({ where: { id: c.id }, data: { resolved: parsed.success ? parsed.data.resolved : true } });
      return ok({ resolved: parsed.success ? parsed.data.resolved : true });
    }
    if (method === "DELETE" && !action) {
      if (c.authorId !== uid && !isOwner) return fail("You can only delete your own comments.", 403);
      await prisma.coProjectComment.delete({ where: { id: c.id } });
      return ok({ deleted: true });
    }
    return fail("Not found", 404);
  }

  // ---- Suggestions (a whole proposed edit, for editors to take or leave) ----
  if (section === "suggestions") {
    if (method === "GET" && !sub) {
      const rows = await prisma.coProjectSuggestion.findMany({ where: { projectId: id }, orderBy: { createdAt: "desc" }, take: 100 });
      const people = new Map(p.members.map((m) => [m.userId, brief(m.user)]));
      return ok({
        suggestions: rows.map((s) => ({
          id: s.id,
          note: s.note,
          summary: s.summary,
          baseVersion: s.baseVersion,
          status: s.status,
          author: people.get(s.authorId) ?? null,
          mine: s.authorId === uid,
          decidedBy: s.decidedById ? people.get(s.decidedById) ?? null : null,
          createdAt: s.createdAt.toISOString(),
        })),
      });
    }
    if (method === "POST" && !sub) {
      if (!canComment(perm)) return fail("Viewers can't suggest changes.", 403);
      if (!open) return fail("This project has been posted.", 409);
      const parsed = suggestSchema.safeParse(body);
      if (!parsed.success) return fail("Send the suggested edit and the version it started from.", 422);
      const base = await versionDoc(id, parsed.data.baseVersion);
      if (!base) return fail("That version doesn't exist. Reload the project.", 409);
      const doc = checkDoc(parsed.data.doc, activeMembers(p).map((m) => m.userId));
      if (typeof doc === "string") return fail(doc, 422);
      const summary = summarize(base, doc);
      if (summary === "No changes") return fail("Change something first.", 422);
      const s = await prisma.coProjectSuggestion.create({
        data: { projectId: id, authorId: uid, note: parsed.data.note, baseVersion: parsed.data.baseVersion, doc: json(doc), summary },
      });
      for (const m of activeMembers(p)) if (canEdit(m.permission)) await notify(m.userId, uid, id, `suggested a change to "${p.title}": ${summary}`);
      return ok({ suggestion: { id: s.id, summary } }, 201);
    }
    const s = sub ? await prisma.coProjectSuggestion.findFirst({ where: { id: sub, projectId: id } }) : null;
    if (!s) return fail("Suggestion not found", 404);
    if (method === "GET" && !action) return ok({ suggestion: { id: s.id, doc: asDoc(s.doc), baseVersion: s.baseVersion, status: s.status } });
    if (s.status !== "pending") return fail("This suggestion has already been answered.", 409);
    if (method === "POST" && action === "accept") {
      if (!canEdit(perm)) return fail("Only editors can take a suggestion.", 403);
      if (!open) return fail("This project has been posted.", 409);
      const parsed = acceptSchema.safeParse(body ?? {});
      const prefer = parsed.success && parsed.data.prefer ? (parsed.data.prefer === "suggestion" ? "mine" : "theirs") : null;
      const author = p.members.find((m) => m.userId === s.authorId);
      const r = await saveChange(id, s.baseVersion, asDoc(s.doc), uid, prefer, `Took ${author ? `@${author.user.username}'s` : "a"} suggestion: ${s.summary[0].toLowerCase()}${s.summary.slice(1)}`);
      if ("error" in r && r.error) return r.error;
      if ("conflict" in r && r.conflict) {
        return { status: 409, body: { ...r.conflict.body, error: "This suggestion clashes with newer changes. Pick which side wins." } };
      }
      await prisma.coProjectSuggestion.update({ where: { id: s.id }, data: { status: "accepted", decidedById: uid, decidedAt: new Date() } });
      await notify(s.authorId, uid, id, `took your suggestion on "${p.title}"`);
      return ok({ version: r.version, doc: r.doc });
    }
    if (method === "POST" && action === "decline") {
      if (!canEdit(perm)) return fail("Only editors can answer suggestions.", 403);
      await prisma.coProjectSuggestion.update({ where: { id: s.id }, data: { status: "declined", decidedById: uid, decidedAt: new Date() } });
      await notify(s.authorId, uid, id, `passed on your suggestion for "${p.title}"`);
      return ok({ declined: true });
    }
    if (method === "POST" && action === "withdraw") {
      if (s.authorId !== uid) return fail("Only the person who suggested it can take it back.", 403);
      await prisma.coProjectSuggestion.update({ where: { id: s.id }, data: { status: "withdrawn", decidedAt: new Date() } });
      return ok({ withdrawn: true });
    }
    return fail("Not found", 404);
  }

  // ---- Posting the finished video, with everyone credited ----
  if (section === "publish" && method === "POST") {
    if (!isOwner) return fail("Only the project's owner posts it.", 403);
    if (!open) return fail("This project has already been posted.", 409);
    const parsed = publishSchema.safeParse(body);
    if (!parsed.success) return fail("Say which video you posted.", 422);
    const video = await prisma.video.findUnique({ where: { id: parsed.data.videoId }, select: { id: true, userId: true, status: true } });
    if (!video || video.userId !== uid || !["published", "processing"].includes(video.status)) return fail("Post the video first.", 404);
    const taken = await prisma.coProject.findFirst({ where: { videoId: video.id }, select: { id: true } });
    if (taken) return fail("That video already belongs to a project.", 409);
    const people = activeMembers(p).filter((m) => m.permission !== "owner");
    const shares = people.reduce((a, m) => a + (m.shareStatus === "accepted" ? m.sharePct : 0), 0);
    if (shares + (await promisedShare(video.id)) > 100 - OWNER_MIN_SHARE) {
      return fail(`The shares come to more than ${100 - OWNER_MIN_SHARE}% of this video's gifts.`, 422);
    }
    const now = new Date();
    await prisma.$transaction(async (tx: Tx) => {
      for (const m of people) {
        const share = m.shareStatus === "accepted" ? m.sharePct : 0;
        await tx.videoContributor.upsert({
          where: { videoId_userId: { videoId: video.id, userId: m.userId } },
          create: { videoId: video.id, userId: m.userId, role: m.creditRole, sharePct: share, status: "accepted", invitedById: uid, respondedAt: now },
          update: { role: m.creditRole, sharePct: share, status: "accepted", respondedAt: now },
        });
      }
      await tx.coProject.update({ where: { id }, data: { status: "published", videoId: video.id } });
    });
    await logLineage(video.id, "cocreated", uid, {
      projectId: id,
      people: people.length + 1,
      members: people.map((m) => ({ userId: m.userId, role: m.creditRole, sharePct: m.shareStatus === "accepted" ? m.sharePct : 0 })),
    });
    await notifyAll(p, uid, `posted "${p.title}", with you credited`, video.id);
    return ok({ project: await serializeProject((await loadProject(id))!, uid, false), videoId: video.id });
  }

  return fail("Not found", 404);
}

/** Write limits per person (the servers apply them). */
export function cocreateRateLimit(method: string, path: string[], userId: string): { bucket: string; limit: number; windowMs: number } | null {
  if (method === "GET") return null;
  if (path.length === 0) return { bucket: `cocreate-new:${userId}`, limit: 20, windowMs: 24 * 60 * 60 * 1000 };
  if (path[1] === "doc") return { bucket: `cocreate-doc:${userId}`, limit: 900, windowMs: 60 * 60 * 1000 };
  if (path[1] === "members" && path.length === 2) return { bucket: `cocreate-invite:${userId}`, limit: 60, windowMs: 60 * 60 * 1000 };
  return { bucket: `cocreate-write:${userId}`, limit: 300, windowMs: 60 * 60 * 1000 };
}
