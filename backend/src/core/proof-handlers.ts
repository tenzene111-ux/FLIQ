import { z } from "zod";
import { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import {
  DAY,
  MAX_ASKS,
  MAX_PENDING_SKILLS,
  MAX_SKILLS,
  MIN_VOUCHER_AGE_DAYS,
  RECIPROCAL_DAYS,
  REPORTS_TO_HOLD,
  STATUS_TEXT,
  VISIBILITY,
  VOUCHES_NEEDED,
  VOUCH_BURST,
  activateIfReady,
  ageDays,
  blockedEitherWay,
  collaboratorsOf,
  newCode,
  newShareToken,
  notifyProof,
  signCredential,
  statusOf,
  syncSystemCredentials,
  workedTogether,
} from "./proof.js";

// FLIQ PROOF request handlers (/api/proof/...), shared by the website's
// route and the AWS API's controller so both answer alike. Rate limits stay
// with each server.
//
// Privacy: other people only ever see a credential that is active and that
// its holder chose to show (public, followers, or picked for a share link),
// with the public parts of the holder's profile. Nothing here ranks or
// scores anyone.

export type Viewer = { id: string; isAdmin: boolean } | null;
const brief = serializeUserBrief;
const SIGN_IN = () => fail("Sign in to use FLIQ PROOF.", 401);
const NOT_FOUND = () => fail("Credential not found", 404);

const skillSchema = z.object({
  title: z.string().trim().min(2).max(60),
  detail: z.string().trim().max(500).optional(),
  videoIds: z.array(z.string().min(1).max(40)).max(5).default([]),
  ask: z.array(z.string().trim().min(1).max(40)).min(1).max(MAX_ASKS),
});
const visibilitySchema = z.object({ visibility: z.enum(VISIBILITY) });
const vouchSchema = z.object({ note: z.string().trim().max(300).optional() });
const reportSchema = z.object({ reason: z.string().trim().min(10).max(1000) });
const shareSchema = z.object({
  label: z.string().trim().max(60).optional(),
  credentialIds: z.array(z.string().min(1).max(40)).max(30).default([]),
  includeCollabs: z.boolean().default(false),
  expiresInDays: z.number().int().min(1).max(365).nullable().default(30),
});
const settingsSchema = z.object({
  showOnProfile: z.boolean().optional(),
  collabVisibility: z.enum(VISIBILITY).optional(),
});
const decideSchema = z.object({ decision: z.enum(["cleared", "upheld"]), note: z.string().trim().max(500).optional() });
const revokeSchema = z.object({ reason: z.string().trim().min(3).max(300) });
const awardSchema = z.object({
  username: z.string().trim().min(1).max(40),
  title: z.string().trim().min(2).max(60),
  detail: z.string().trim().max(300).optional(),
  expiresInDays: z.number().int().min(1).max(3650).nullable().default(null),
});

const credentialInclude = {
  vouches: { include: { voucher: { select: publicUserSelect } }, orderBy: { createdAt: "asc" } },
  asks: { select: { userId: true, status: true } },
} satisfies Prisma.CredentialInclude;
type FullCredential = Prisma.CredentialGetPayload<{ include: typeof credentialInclude }>;
type PlainCredential = Prisma.CredentialGetPayload<object>;

function publicCredential(c: PlainCredential & { vouches?: FullCredential["vouches"] }) {
  const shown = statusOf(c);
  return {
    id: c.id,
    kind: c.kind,
    title: c.title,
    detail: c.detail,
    claims: c.claims,
    issuer: c.issuer,
    code: c.code,
    status: shown,
    statusText: STATUS_TEXT[shown],
    issuedAt: c.issuedAt?.toISOString() ?? null,
    expiresAt: c.expiresAt?.toISOString() ?? null,
    vouchedBy: (c.vouches ?? []).map((v) => ({ user: brief(v.voucher), relation: v.relation, note: v.note })),
  };
}

function ownCredential(c: FullCredential, people: Map<string, ReturnType<typeof brief>>) {
  return {
    ...publicCredential(c),
    visibility: c.visibility,
    revokedReason: c.revokedReason,
    vouchesNeeded: c.kind === "skill" ? VOUCHES_NEEDED : 0,
    asked: c.asks.map((a) => ({ user: people.get(a.userId) ?? null, status: a.status })),
    createdAt: c.createdAt.toISOString(),
  };
}

const VALID_NOW = (now = new Date()) =>
  ({ status: "active", OR: [{ expiresAt: null }, { expiresAt: { gt: now } }] }) satisfies Prisma.CredentialWhereInput;

export async function proof(method: string, path: string[], viewer: Viewer, body: unknown): Promise<Reply> {
  const [a, b, c] = path;
  const key = `${method} ${path.length > 1 && a !== "admin" ? `${a}/:x${c ? `/${c}` : ""}` : path.join("/")}`;

  // Open to everyone, signed in or not.
  if (key === "GET verify/:x") return verify(b);
  if (key === "GET share/:x") return openShare(b, viewer);
  if (key === "GET users/:x") return profileProof(b, viewer);

  if (!viewer) return SIGN_IN();
  const me = viewer.id;
  switch (key) {
    case "GET me":
      return overview(me);
    case "GET collaborators":
      return collaborators(me);
    case "PATCH settings":
      return saveSettings(me, body);
    case "POST skills":
      return askForSkill(me, body);
    case "PATCH credentials/:x":
      return setVisibility(me, b, body);
    case "DELETE credentials/:x":
      return removeCredential(me, b);
    case "POST credentials/:x/vouch":
      return vouch(me, b, body);
    case "DELETE credentials/:x/vouch":
      return withdrawVouch(me, b);
    case "POST credentials/:x/decline":
      return decline(me, b);
    case "POST credentials/:x/report":
      return report(me, b, body);
    case "POST shares":
      return makeShare(me, body);
    case "DELETE shares/:x":
      return stopShare(me, b);
  }
  if (a === "admin") {
    if (!viewer.isAdmin) return fail("Only the FLIQ team can do that", 403);
    return admin(method, path.slice(1), me, body);
  }
  return fail("Not found", 404);
}

// ---- Your own credentials -----------------------------------------------------

async function people(ids: string[]) {
  const rows = ids.length ? await prisma.user.findMany({ where: { id: { in: ids } }, select: publicUserSelect }) : [];
  return new Map(rows.map((u) => [u.id, brief(u)]));
}

async function collabList(userId: string) {
  const list = await collaboratorsOf(userId);
  const map = await people(list.map((p) => p.userId));
  return list
    .filter((p) => map.has(p.userId))
    .map((p) => ({
      user: map.get(p.userId)!,
      relations: [...p.relations],
      projects: p.projects,
      credits: p.credits,
      lastAt: p.last.toISOString(),
    }));
}

async function overview(me: string): Promise<Reply> {
  await syncSystemCredentials(me);
  const [creds, settings, shares, asks] = await Promise.all([
    prisma.credential.findMany({ where: { holderId: me }, include: credentialInclude, orderBy: { createdAt: "desc" } }),
    prisma.proofSettings.findUnique({ where: { userId: me } }),
    prisma.proofShare.findMany({ where: { ownerId: me, revokedAt: null }, orderBy: { createdAt: "desc" } }),
    prisma.credentialAsk.findMany({
      where: { userId: me, status: "waiting", credential: { status: "pending" } },
      include: { credential: { include: { holder: { select: publicUserSelect } } } },
      orderBy: { createdAt: "desc" },
    }),
  ]);
  const map = await people([...new Set(creds.flatMap((c) => c.asks.map((x) => x.userId)))]);
  const now = new Date();
  return ok({
    credentials: creds.map((c) => ownCredential(c, map)),
    collaborators: await collabList(me),
    settings: { showOnProfile: settings?.showOnProfile ?? true, collabVisibility: settings?.collabVisibility ?? "private" },
    shares: shares.map((s) => ({
      id: s.id,
      token: s.token,
      label: s.label,
      credentialIds: s.credentialIds,
      includeCollabs: s.includeCollabs,
      expiresAt: s.expiresAt?.toISOString() ?? null,
      expired: !!s.expiresAt && s.expiresAt <= now,
      views: s.views,
      createdAt: s.createdAt.toISOString(),
    })),
    askedOfMe: asks.map((x) => ({
      credentialId: x.credentialId,
      title: x.credential.title,
      detail: x.credential.detail,
      claims: x.credential.claims,
      holder: brief(x.credential.holder),
      askedAt: x.createdAt.toISOString(),
    })),
    rules: { vouchesNeeded: VOUCHES_NEEDED, maxAsks: MAX_ASKS, minVoucherAgeDays: MIN_VOUCHER_AGE_DAYS },
  });
}

async function collaborators(me: string): Promise<Reply> {
  return ok({ collaborators: await collabList(me) });
}

async function saveSettings(me: string, body: unknown): Promise<Reply> {
  const p = settingsSchema.safeParse(body);
  if (!p.success) return fail("Check your settings", 400);
  const s = await prisma.proofSettings.upsert({ where: { userId: me }, create: { userId: me, ...p.data }, update: p.data });
  return ok({ settings: { showOnProfile: s.showOnProfile, collabVisibility: s.collabVisibility } });
}

async function askForSkill(me: string, body: unknown): Promise<Reply> {
  const p = skillSchema.safeParse(body);
  if (!p.success) return fail(p.error.issues[0]?.message === "Required" ? "Name the skill and who to ask" : "Check the skill and who you're asking", 400);
  const { title, detail, videoIds, ask } = p.data;
  const [total, pending] = await Promise.all([
    prisma.credential.count({ where: { holderId: me, kind: "skill", status: { not: "revoked" } } }),
    prisma.credential.count({ where: { holderId: me, kind: "skill", status: "pending" } }),
  ]);
  if (total >= MAX_SKILLS) return fail(`You can list up to ${MAX_SKILLS} skills.`, 400);
  if (pending >= MAX_PENDING_SKILLS) return fail(`You already have ${MAX_PENDING_SKILLS} skills waiting for vouches.`, 400);
  const same = await prisma.credential.findFirst({
    where: { holderId: me, kind: "skill", status: { in: ["pending", "active", "flagged"] }, title: { equals: title, mode: "insensitive" } },
    select: { id: true },
  });
  if (same) return fail("You already have this skill.", 409);

  const names = [...new Set(ask.map((u) => u.replace(/^@/, "").toLowerCase()))];
  const users = await prisma.user.findMany({ where: { username: { in: names, mode: "insensitive" }, status: "active" }, select: { id: true, username: true } });
  if (users.length !== names.length) return fail("Some of those people aren't on FLIQ.", 404);
  for (const u of users) {
    if (u.id === me) return fail("You can't vouch for yourself.", 400);
    if (await blockedEitherWay(me, u.id)) return fail(`You can't ask @${u.username}.`, 403);
    if (!(await workedTogether(me, u.id))) {
      return fail(`You can only ask people you've made something with on FLIQ. @${u.username} isn't one yet.`, 403);
    }
  }
  let evidence: string[] = [];
  if (videoIds.length) {
    const own = await prisma.video.findMany({ where: { id: { in: videoIds }, userId: me, status: "published" }, select: { id: true } });
    if (own.length !== videoIds.length) return fail("Pick videos you've posted.", 400);
    evidence = own.map((v) => v.id);
  }
  const cred = await prisma.credential.create({
    data: {
      holderId: me,
      kind: "skill",
      title,
      detail: detail || null,
      claims: { videos: evidence },
      issuer: "peer",
      status: "pending",
      visibility: "public",
      code: newCode(),
      asks: { create: users.map((u) => ({ userId: u.id })) },
    },
    include: credentialInclude,
  });
  for (const u of users) await notifyProof(u.id, me, `asked you to vouch for their skill: ${title}`);
  return ok({ credential: ownCredential(cred, await people(users.map((u) => u.id))) }, 201);
}

async function mine(me: string, id: string) {
  return prisma.credential.findFirst({ where: { id, holderId: me } });
}

async function setVisibility(me: string, id: string, body: unknown): Promise<Reply> {
  const p = visibilitySchema.safeParse(body);
  if (!p.success) return fail("Pick who can see it", 400);
  const c = await mine(me, id);
  if (!c) return NOT_FOUND();
  await prisma.credential.update({ where: { id }, data: { visibility: p.data.visibility } });
  return ok({ id, visibility: p.data.visibility });
}

async function removeCredential(me: string, id: string): Promise<Reply> {
  const c = await mine(me, id);
  if (!c) return NOT_FOUND();
  if (c.kind !== "skill") return fail("FLIQ gave you this one, so it can't be deleted. Make it private to hide it.", 400);
  await prisma.credential.delete({ where: { id } });
  return ok({ deleted: true });
}

// ---- Vouching (with the fraud rules) ------------------------------------------

async function vouch(me: string, id: string, body: unknown): Promise<Reply> {
  const p = vouchSchema.safeParse(body ?? {});
  if (!p.success) return fail("Keep your note under 300 characters", 400);
  const cred = await prisma.credential.findUnique({ where: { id }, include: { asks: { where: { userId: me } } } });
  if (!cred || cred.kind !== "skill") return NOT_FOUND();
  const ask = cred.asks[0];
  if (!ask) return fail("Only people asked to vouch can vouch.", 403);
  if (ask.status === "vouched") return fail("You already vouched for this.", 409);
  if (cred.status !== "pending") return fail("This skill isn't waiting for vouches any more.", 409);

  const voucher = await prisma.user.findUnique({ where: { id: me }, select: { createdAt: true } });
  if (!voucher || ageDays(voucher.createdAt) < MIN_VOUCHER_AGE_DAYS) {
    return fail(`New accounts can vouch once they're ${MIN_VOUCHER_AGE_DAYS} days old.`, 403);
  }
  if (await blockedEitherWay(me, cred.holderId)) return fail("You can't vouch for this person.", 403);
  const relation = await workedTogether(me, cred.holderId);
  if (!relation) return fail("You can only vouch for people you've made something with on FLIQ.", 403);
  const since = new Date(Date.now() - DAY);
  if ((await prisma.credentialVouch.count({ where: { voucherId: me, createdAt: { gte: since } } })) >= VOUCH_BURST) {
    return fail("You've vouched a lot today. Try again tomorrow.", 429);
  }

  await prisma.$transaction([
    prisma.credentialVouch.create({ data: { credentialId: id, voucherId: me, relation, note: p.data.note || null } }),
    prisma.credentialAsk.update({ where: { id: ask.id }, data: { status: "vouched" } }),
  ]);

  // Fraud rule: vouching back for someone who vouched for you recently.
  const back = await prisma.credentialVouch.findFirst({
    where: {
      voucherId: cred.holderId,
      credential: { holderId: me },
      createdAt: { gte: new Date(Date.now() - RECIPROCAL_DAYS * DAY) },
    },
    select: { id: true },
  });
  if (back) {
    await prisma.$transaction([
      prisma.proofFlag.create({
        data: { credentialId: id, reason: "reciprocal", detail: "Two people vouched for each other within 30 days" },
      }),
      prisma.credential.update({ where: { id }, data: { status: "flagged" } }),
    ]);
    await notifyProof(cred.holderId, null, `Your skill "${cred.title}" is on hold while the FLIQ team checks it.`);
    return ok({ vouched: true, status: "flagged" });
  }
  await notifyProof(cred.holderId, me, `vouched for your skill: ${cred.title}`);
  if (await activateIfReady(id)) {
    await notifyProof(cred.holderId, null, `Your skill "${cred.title}" is now verified on FLIQ PROOF.`);
    return ok({ vouched: true, status: "active" });
  }
  return ok({ vouched: true, status: "pending" });
}

/** The person who vouched takes it back; a verified skill can drop back to waiting. */
async function withdrawVouch(me: string, id: string): Promise<Reply> {
  const v = await prisma.credentialVouch.findUnique({ where: { credentialId_voucherId: { credentialId: id, voucherId: me } } });
  if (!v) return fail("You haven't vouched for this.", 404);
  await prisma.$transaction([
    prisma.credentialVouch.delete({ where: { id: v.id } }),
    prisma.credentialAsk.updateMany({ where: { credentialId: id, userId: me }, data: { status: "declined" } }),
  ]);
  const c = await prisma.credential.findUnique({ where: { id }, include: { _count: { select: { vouches: true } } } });
  if (c && c.status === "active" && c._count.vouches < VOUCHES_NEEDED) {
    await prisma.credential.update({ where: { id }, data: { status: "pending", signature: null, issuedAt: null, expiresAt: null } });
    await notifyProof(c.holderId, null, `Someone took back their vouch, so "${c.title}" is waiting for vouches again.`);
  }
  return ok({ withdrawn: true });
}

async function decline(me: string, id: string): Promise<Reply> {
  const done = await prisma.credentialAsk.updateMany({ where: { credentialId: id, userId: me, status: "waiting" }, data: { status: "declined" } });
  if (!done.count) return fail("Nothing to decline.", 404);
  return ok({ declined: true });
}

async function canSee(viewerId: string | null, c: { holderId: string; visibility: string }) {
  if (viewerId === c.holderId) return true;
  if (c.visibility === "public") return true;
  if (c.visibility === "followers" && viewerId) {
    return (await prisma.follow.count({ where: { followerId: viewerId, followingId: c.holderId, status: "accepted" } })) > 0;
  }
  return false;
}

async function report(me: string, id: string, body: unknown): Promise<Reply> {
  const p = reportSchema.safeParse(body);
  if (!p.success) return fail("Tell us what's wrong (at least 10 characters)", 400);
  const c = await prisma.credential.findUnique({ where: { id } });
  if (!c || c.status === "revoked") return NOT_FOUND();
  if (c.holderId === me) return fail("You can't report your own credential.", 400);
  const shared = await prisma.proofShare.count({ where: { credentialIds: { has: id }, revokedAt: null } });
  if (!(await canSee(me, c)) && !shared) return NOT_FOUND();
  const again = await prisma.proofFlag.count({ where: { credentialId: id, reporterId: me, status: "open" } });
  if (again) return fail("You've already reported this. The FLIQ team will look at it.", 409);
  await prisma.proofFlag.create({ data: { credentialId: id, reason: "report", detail: p.data.reason, reporterId: me } });
  const reporters = await prisma.proofFlag.findMany({ where: { credentialId: id, reason: "report", status: "open" }, distinct: ["reporterId"], select: { reporterId: true } });
  if (reporters.length >= REPORTS_TO_HOLD && c.status === "active") {
    await prisma.credential.update({ where: { id }, data: { status: "flagged" } });
    await notifyProof(c.holderId, null, `Your credential "${c.title}" is on hold while the FLIQ team checks some reports.`);
  }
  return ok({ reported: true }, 201);
}

// ---- Share links ----------------------------------------------------------------

async function makeShare(me: string, body: unknown): Promise<Reply> {
  const p = shareSchema.safeParse(body);
  if (!p.success) return fail("Pick what to share", 400);
  const { credentialIds, includeCollabs, expiresInDays, label } = p.data;
  if (!credentialIds.length && !includeCollabs) return fail("Pick at least one credential, or your collaborations.", 400);
  const ids = [...new Set(credentialIds)];
  const own = await prisma.credential.count({ where: { id: { in: ids }, holderId: me, status: "active" } });
  if (own !== ids.length) return fail("You can only share your own verified credentials.", 400);
  const share = await prisma.proofShare.create({
    data: {
      ownerId: me,
      token: newShareToken(),
      label: label || null,
      credentialIds: ids,
      includeCollabs,
      expiresAt: expiresInDays ? new Date(Date.now() + expiresInDays * DAY) : null,
    },
  });
  return ok(
    {
      share: {
        id: share.id,
        token: share.token,
        label: share.label,
        credentialIds: share.credentialIds,
        includeCollabs: share.includeCollabs,
        expiresAt: share.expiresAt?.toISOString() ?? null,
        expired: false,
        views: 0,
        createdAt: share.createdAt.toISOString(),
      },
    },
    201,
  );
}

async function stopShare(me: string, id: string): Promise<Reply> {
  const done = await prisma.proofShare.updateMany({ where: { id, ownerId: me, revokedAt: null }, data: { revokedAt: new Date() } });
  if (!done.count) return fail("Link not found", 404);
  return ok({ stopped: true });
}

async function openShare(token: string, viewer: Viewer): Promise<Reply> {
  const s = await prisma.proofShare.findUnique({ where: { token }, include: { owner: { select: { ...publicUserSelect, status: true } } } });
  if (!s || s.owner.status !== "active") return fail("This link doesn't exist.", 404);
  if (s.revokedAt) return fail("The owner turned this link off.", 410);
  if (s.expiresAt && s.expiresAt <= new Date()) return fail("This link has expired.", 410);
  if (viewer && (await blockedEitherWay(viewer.id, s.ownerId))) return fail("This link doesn't exist.", 404);
  const creds = s.credentialIds.length
    ? await prisma.credential.findMany({
        where: { id: { in: s.credentialIds }, holderId: s.ownerId },
        include: { vouches: credentialInclude.vouches },
      })
    : [];
  const shown = creds.map(publicCredential);
  if (!viewer || viewer.id !== s.ownerId) await prisma.proofShare.update({ where: { id: s.id }, data: { views: { increment: 1 } } });
  return ok({
    holder: brief(s.owner),
    label: s.label,
    expiresAt: s.expiresAt?.toISOString() ?? null,
    // Only ones that still check out; the rest are just counted.
    credentials: shown.filter((c) => c.status === "active"),
    noLongerValid: shown.filter((c) => c.status !== "active").length,
    collaborators: s.includeCollabs ? await collabList(s.ownerId) : null,
  });
}

// ---- Public check and profiles -------------------------------------------------------

async function verify(code: string): Promise<Reply> {
  const c = await prisma.credential.findUnique({
    where: { code: (code ?? "").toUpperCase() },
    include: { holder: { select: { ...publicUserSelect, status: true } }, vouches: credentialInclude.vouches },
  });
  if (!c || c.holder.status !== "active") return fail("No credential has this code.", 404);
  const shown = statusOf(c);
  // A credential that isn't verified yet says only that.
  if (shown === "pending") return ok({ valid: false, status: shown, statusText: STATUS_TEXT[shown] });
  return ok({
    valid: shown === "active",
    status: shown,
    statusText: STATUS_TEXT[shown],
    revokedReason: shown === "revoked" ? c.revokedReason : null,
    holder: brief(c.holder),
    credential: publicCredential(c),
  });
}

async function profileProof(username: string, viewer: Viewer): Promise<Reply> {
  const u = await prisma.user.findFirst({
    where: { username: { equals: username ?? "", mode: "insensitive" }, status: "active" },
    select: { ...publicUserSelect, proofSettings: true },
  });
  if (!u) return fail("User not found", 404);
  const self = viewer?.id === u.id;
  if (viewer && !self && (await blockedEitherWay(viewer.id, u.id))) return fail("User not found", 404);
  const settings = { showOnProfile: u.proofSettings?.showOnProfile ?? true, collabVisibility: u.proofSettings?.collabVisibility ?? "private" };
  if (self) await syncSystemCredentials(u.id);
  const follows =
    !!viewer && !self && (await prisma.follow.count({ where: { followerId: viewer.id, followingId: u.id, status: "accepted" } })) > 0;
  const levels = self ? ["private", "followers", "public"] : follows ? ["followers", "public"] : ["public"];
  const creds =
    self || settings.showOnProfile
      ? await prisma.credential.findMany({
          where: { holderId: u.id, visibility: { in: self ? ["followers", "public"] : levels }, ...VALID_NOW() },
          include: { vouches: credentialInclude.vouches },
          orderBy: [{ kind: "asc" }, { issuedAt: "desc" }],
          take: 100,
        })
      : [];
  const showCollabs = self ? settings.collabVisibility !== "private" : levels.includes(settings.collabVisibility);
  return ok({
    user: brief(u),
    credentials: creds.map(publicCredential).filter((c) => c.status === "active"),
    collaborators: showCollabs ? await collabList(u.id) : null,
  });
}

// ---- The FLIQ team ------------------------------------------------------------------

async function admin(method: string, path: string[], me: string, body: unknown): Promise<Reply> {
  const [a, id, action] = path;
  if (method === "GET" && a === "flags") {
    const flags = await prisma.proofFlag.findMany({
      where: { status: id === "closed" ? { in: ["cleared", "upheld"] } : "open" },
      include: { credential: { include: { holder: { select: publicUserSelect }, vouches: credentialInclude.vouches } } },
      orderBy: { createdAt: "desc" },
      take: 100,
    });
    const reporters = await people([...new Set(flags.map((f) => f.reporterId).filter((x): x is string => !!x))]);
    return ok({
      flags: flags.map((f) => ({
        id: f.id,
        reason: f.reason,
        detail: f.detail,
        status: f.status,
        reporter: f.reporterId ? (reporters.get(f.reporterId) ?? null) : null,
        createdAt: f.createdAt.toISOString(),
        holder: brief(f.credential.holder),
        credential: publicCredential(f.credential),
      })),
    });
  }
  if (method === "POST" && a === "flags" && id) {
    const p = decideSchema.safeParse(body);
    if (!p.success) return fail("Clear or uphold it", 400);
    const f = await prisma.proofFlag.findUnique({ where: { id }, include: { credential: true } });
    if (!f || f.status !== "open") return fail("Flag not found", 404);
    const now = new Date();
    if (p.data.decision === "upheld") {
      await prisma.$transaction([
        prisma.proofFlag.updateMany({ where: { credentialId: f.credentialId, status: "open" }, data: { status: "upheld", decidedById: me, decidedAt: now } }),
        prisma.credential.update({
          where: { id: f.credentialId },
          data: { status: "revoked", revokedAt: now, revokedReason: p.data.note || "Revoked by the FLIQ team after a check" },
        }),
      ]);
      await notifyProof(f.credential.holderId, null, `The FLIQ team revoked your credential "${f.credential.title}".`);
      return ok({ decided: "upheld" });
    }
    await prisma.proofFlag.update({ where: { id }, data: { status: "cleared", decidedById: me, decidedAt: now } });
    const open = await prisma.proofFlag.count({ where: { credentialId: f.credentialId, status: "open" } });
    if (!open && f.credential.status === "flagged") {
      if (f.credential.kind === "skill" && !f.credential.issuedAt) {
        await prisma.credential.update({ where: { id: f.credentialId }, data: { status: "pending" } });
        await activateIfReady(f.credentialId);
      } else {
        await prisma.credential.update({ where: { id: f.credentialId }, data: { status: "active" } });
      }
      await notifyProof(f.credential.holderId, null, `The FLIQ team checked "${f.credential.title}" and it's fine.`);
    }
    return ok({ decided: "cleared" });
  }
  if (method === "POST" && a === "credentials" && id && action === "revoke") {
    const p = revokeSchema.safeParse(body);
    if (!p.success) return fail("Say why", 400);
    const c = await prisma.credential.findUnique({ where: { id } });
    if (!c) return NOT_FOUND();
    await prisma.credential.update({ where: { id }, data: { status: "revoked", revokedAt: new Date(), revokedReason: p.data.reason } });
    await notifyProof(c.holderId, null, `The FLIQ team revoked your credential "${c.title}": ${p.data.reason}`);
    return ok({ revoked: true });
  }
  if (method === "POST" && a === "achievements") {
    const p = awardSchema.safeParse(body);
    if (!p.success) return fail("Check the person and the title", 400);
    const u = await prisma.user.findFirst({ where: { username: { equals: p.data.username.replace(/^@/, ""), mode: "insensitive" } }, select: { id: true } });
    if (!u) return fail("User not found", 404);
    const now = new Date();
    const created = await prisma.credential.create({
      data: {
        holderId: u.id,
        kind: "achievement",
        title: p.data.title,
        detail: p.data.detail || null,
        claims: { awardedBy: "FLIQ team" },
        issuer: "team",
        issuedById: me,
        status: "active",
        visibility: "private",
        code: newCode(),
        issuedAt: now,
        expiresAt: p.data.expiresInDays ? new Date(now.getTime() + p.data.expiresInDays * DAY) : null,
      },
    });
    const signed = await prisma.credential.update({ where: { id: created.id }, data: { signature: signCredential(created) } });
    await notifyProof(u.id, null, `The FLIQ team gave you an achievement: ${p.data.title}`);
    return ok({ credential: publicCredential(signed) }, 201);
  }
  return fail("Not found", 404);
}

export function proofRateLimit(method: string, path: string[], userId: string): { bucket: string; limit: number; windowMs: number } | null {
  if (method === "GET") return null;
  const [a, , c] = path;
  if (a === "skills") return { bucket: `proof-skill:${userId}`, limit: 10, windowMs: DAY };
  if (c === "vouch" && method === "POST") return { bucket: `proof-vouch:${userId}`, limit: 30, windowMs: DAY };
  if (c === "report") return { bucket: `proof-report:${userId}`, limit: 20, windowMs: DAY };
  if (a === "shares" && method === "POST") return { bucket: `proof-share:${userId}`, limit: 30, windowMs: DAY };
  return { bucket: `proof:${userId}`, limit: 300, windowMs: 60 * 60 * 1000 };
}
