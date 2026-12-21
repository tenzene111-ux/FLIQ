import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import {
  ACCESS,
  COMING,
  KINDS,
  MAX_INVITED,
  MAX_JOURNEYS,
  MAX_ON_PROFILE,
  MAX_ON_VIDEO,
  MAX_PORTALS,
  MAX_STEPS,
  gate,
  linkFor,
  mayShare,
  newCode,
  newKey,
  resolveTarget,
} from "./portals.js";

// FLIQ PORTALS request handlers (/api/portals/...), shared by the website's
// route and the AWS API's controller.
//
//   GET    /portals                       kinds, my portals and journeys
//   POST   /portals                       { kind, targetId, title?, note?, access?, invited?, onVideoId?, onProfile? }
//   PATCH  /portals/:id                   same fields (not kind/target), enabled, newLink
//   DELETE /portals/:id
//   GET    /portals/p/:code               ?k=&j=  the portal card as I may see it (+ journey step)
//   POST   /portals/p/:code/open          { k?, j?, from?: {kind,id}, join? } go through: history, join a group
//   GET    /portals/on/video/:videoId     portal cards the creator put on this video
//   GET    /portals/on/user/:username     portals and journeys on this profile
//   GET    /portals/history               where I went through portals (last 90 days)
//   DELETE /portals/history               forget it
//   POST   /portals/journeys              { title, description?, access?, invited?, steps: [{portalId,label?}], onProfile? }
//   PATCH  /portals/journeys/:id          same fields, enabled, newLink
//   DELETE /portals/journeys/:id
//   GET    /portals/j/:code               ?k=  the journey, each step's card, my progress
//   POST   /portals/j/:code/progress      { step, done? }

export type Viewer = { id: string; isAdmin: boolean } | null;
type Query = { k?: string | null; j?: string | null };

const SIGN_IN = () => fail("Sign in to use FLIQ PORTALS.", 401);
const NOT_FOUND = () => fail("This portal doesn't exist or isn't shared with you.", 404);

const access = z.enum(ACCESS);
const invited = z.array(z.string().trim().min(1).max(40)).max(MAX_INVITED);
const portalSchema = z.object({
  kind: z.string().max(20),
  targetId: z.string().min(1).max(64),
  title: z.string().trim().max(80).optional(),
  note: z.string().trim().max(160).nullable().optional(),
  access: access.optional(),
  invited: invited.optional(),
  onVideoId: z.string().max(64).nullable().optional(),
  onProfile: z.boolean().optional(),
});
const portalPatch = portalSchema
  .omit({ kind: true, targetId: true })
  .extend({ enabled: z.boolean().optional(), newLink: z.boolean().optional() });
const stepSchema = z.object({ portalId: z.string().min(1).max(64), label: z.string().trim().max(60).nullable().optional() });
const journeySchema = z.object({
  title: z.string().trim().min(1).max(80),
  description: z.string().trim().max(300).nullable().optional(),
  access: access.optional(),
  invited: invited.optional(),
  steps: z.array(stepSchema).min(1).max(MAX_STEPS),
  onProfile: z.boolean().optional(),
});
const journeyPatch = journeySchema.partial().extend({ enabled: z.boolean().optional(), newLink: z.boolean().optional() });
const openSchema = z.object({
  k: z.string().max(64).nullable().optional(),
  j: z.string().max(20).nullable().optional(),
  from: z.object({ kind: z.string().max(20), id: z.string().max(64) }).nullable().optional(),
  join: z.boolean().optional(),
});
const progressSchema = z.object({ step: z.number().int().min(0).max(MAX_STEPS), done: z.boolean().optional(), k: z.string().max(64).nullable().optional() });

export function portalsRateLimit(method: string, path: string[], userId: string) {
  const hour = 60 * 60 * 1000;
  if (method === "POST" && (path[2] === "open" || path[2] === "progress")) return { bucket: `portal-open:${userId}`, limit: 600, windowMs: hour };
  if (method !== "GET") return { bucket: `portal-write:${userId}`, limit: 120, windowMs: hour };
  return null;
}

type PortalRow = NonNullable<Awaited<ReturnType<typeof prisma.portal.findUnique>>>;
type JourneyRow = NonNullable<Awaited<ReturnType<typeof prisma.journey.findUnique>>>;

async function idsFor(usernames: string[] | undefined, ownerId: string): Promise<string[] | Reply> {
  if (!usernames) return [];
  const names = [...new Set(usernames.map((n) => n.replace(/^@/, "").toLowerCase()))];
  if (names.length === 0) return [];
  const users = await prisma.user.findMany({
    where: { username: { in: names, mode: "insensitive" }, status: "active" },
    select: { id: true, username: true },
  });
  const missing = names.filter((n) => !users.some((u) => u.username.toLowerCase() === n));
  if (missing.length) return fail(`No FLIQ account called @${missing[0]}.`, 400);
  return users.map((u) => u.id).filter((id) => id !== ownerId);
}

async function usernamesOf(ids: string[]) {
  if (ids.length === 0) return [];
  const users = await prisma.user.findMany({ where: { id: { in: ids } }, select: { username: true } });
  return users.map((u) => u.username);
}

/** Tells people newly invited to a private portal or journey. */
async function tellInvited(ownerId: string, ids: string[], title: string, path: "p" | "j", code: string) {
  if (ids.length === 0) return;
  const what = path === "p" ? "portal" : "journey";
  await prisma.notification.createMany({
    data: ids.map((recipientId) => ({
      recipientId,
      actorId: ownerId,
      type: "portal",
      commentText: `shared a private ${what} with you: ${title} [${path}:${code}]`.slice(0, 300),
    })),
  });
}

async function mineView(p: PortalRow) {
  const target = await resolveTarget(p.kind, p.targetId, p.ownerId, p.ownerId);
  return {
    id: p.id,
    code: p.code,
    kind: p.kind,
    targetId: p.targetId,
    title: p.title,
    note: p.note,
    access: p.access,
    invited: await usernamesOf(p.invitedIds),
    link: linkFor("p", p.code, p.access, p.linkKey),
    enabled: p.enabled,
    onVideoId: p.onVideoId,
    onProfile: p.onProfile,
    opens: p.opens,
    createdAt: p.createdAt.toISOString(),
    target: target.ok ? target.target : null,
    problem: target.ok ? null : target.reason,
  };
}

const ownerSelect = { ...publicUserSelect } as const;

/** One portal as [viewerId] sees it: a card they can open, or why not. */
async function cardFor(p: PortalRow, viewerId: string | null, key: string | null | undefined, viaJourney = false) {
  const owner = await prisma.user.findUnique({ where: { id: p.ownerId }, select: ownerSelect });
  if (!viaJourney) {
    const g = await gate(p, viewerId, key);
    if (!g.ok) {
      if (g.status === 404) return null;
      return {
        code: p.code,
        kind: p.kind,
        title: p.title,
        note: null,
        owner: owner ? serializeUserBrief(owner) : null,
        url: linkFor("p", p.code, p.access, p.linkKey),
        can: { ok: false, action: null, reason: g.reason, need: g.need ?? null },
        target: null,
        fallback: null,
      };
    }
  }
  const r = await resolveTarget(p.kind, p.targetId, viewerId, p.ownerId);
  return {
    code: p.code,
    kind: p.kind,
    title: p.title,
    note: p.note,
    owner: owner ? serializeUserBrief(owner) : null,
    url: linkFor("p", p.code, p.access, viewerId === p.ownerId || p.access !== "link" ? p.linkKey : key ?? null),
    can: r.ok ? { ok: true, action: r.action, reason: null, need: null } : { ok: false, action: null, reason: r.reason, need: null },
    target: r.ok ? r.target : null,
    fallback: r.ok ? null : r.fallback ?? null,
  };
}

async function journeyMine(j: JourneyRow & { steps: { position: number; portalId: string; label: string | null }[] }) {
  return {
    id: j.id,
    code: j.code,
    title: j.title,
    description: j.description,
    access: j.access,
    invited: await usernamesOf(j.invitedIds),
    link: linkFor("j", j.code, j.access, j.linkKey),
    enabled: j.enabled,
    onProfile: j.onProfile,
    starts: j.starts,
    finishes: j.finishes,
    steps: j.steps
      .sort((a, b) => a.position - b.position)
      .map((s) => ({ position: s.position, portalId: s.portalId, label: s.label })),
    createdAt: j.createdAt.toISOString(),
  };
}

/** The journey [code] with its steps, if [viewerId] may follow it. */
async function journeyFor(code: string, viewerId: string | null, key: string | null | undefined) {
  const j = await prisma.journey.findUnique({
    where: { code },
    include: { steps: { orderBy: { position: "asc" }, include: { portal: true } } },
  });
  if (!j) return null;
  const g = await gate(j, viewerId, key);
  return { j, g };
}

async function journeyContext(code: string, portalId: string, viewerId: string | null, key: string | null | undefined) {
  const found = await journeyFor(code, viewerId, key);
  if (!found || !found.g.ok) return null;
  const { j } = found;
  const steps = j.steps.filter((s) => s.portal.enabled || s.portal.ownerId === viewerId);
  const at = steps.findIndex((s) => s.portalId === portalId);
  if (at < 0) return null;
  const pick = (i: number) => (i >= 0 && i < steps.length ? { code: steps[i].portal.code, title: steps[i].label || steps[i].portal.title } : null);
  return { code: j.code, title: j.title, step: at, total: steps.length, prev: pick(at - 1), next: pick(at + 1) };
}

/** A portal reached through a journey the viewer may follow counts as shared with them. */
async function openableVia(p: PortalRow, viewerId: string | null, q: Query) {
  if (!q.j) return false;
  const ctx = await journeyContext(q.j, p.id, viewerId, q.k);
  return Boolean(ctx);
}

async function portalSettings(
  ownerId: string,
  body: z.infer<typeof portalPatch>,
  current: { kind: string; access: string; invitedIds: string[]; linkKey: string | null; onVideoId: string | null; onProfile: boolean } | null,
): Promise<{ error: Reply } | { data: Record<string, unknown> }> {
  const out: Record<string, unknown> = {};
  if (body.title !== undefined && body.title) out.title = body.title;
  if (body.note !== undefined) out.note = body.note || null;
  if (body.access !== undefined) out.access = body.access;
  const nextAccess = body.access ?? current?.access ?? "everyone";
  if (body.invited !== undefined) {
    const ids = await idsFor(body.invited, ownerId);
    if (!Array.isArray(ids)) return { error: ids };
    out.invitedIds = ids;
  }
  if (nextAccess === "link" && (!current?.linkKey || body.newLink)) out.linkKey = newKey();
  if (body.onVideoId !== undefined) {
    if (body.onVideoId) {
      const v = await prisma.video.findUnique({ where: { id: body.onVideoId }, select: { userId: true } });
      if (!v || v.userId !== ownerId) return { error: fail("You can only put portal cards on your own videos.", 400) };
      const others = await prisma.portal.count({ where: { onVideoId: body.onVideoId } });
      if (others >= MAX_ON_VIDEO && current?.onVideoId !== body.onVideoId) {
        return { error: fail(`A video can show up to ${MAX_ON_VIDEO} portal cards.`, 400) };
      }
    }
    out.onVideoId = body.onVideoId || null;
  }
  if (body.onProfile !== undefined) {
    if (body.onProfile && !current?.onProfile) {
      const pinned = await prisma.portal.count({ where: { ownerId, onProfile: true } });
      if (pinned >= MAX_ON_PROFILE) return { error: fail(`Your profile can show up to ${MAX_ON_PROFILE} portals.`, 400) };
    }
    out.onProfile = body.onProfile;
  }
  if (body.enabled !== undefined) out.enabled = body.enabled;
  return { data: out };
}

async function stepsFor(ownerId: string, steps: z.infer<typeof stepSchema>[]): Promise<Reply | { portalId: string; label: string | null }[]> {
  const ids = steps.map((s) => s.portalId);
  if (new Set(ids).size !== ids.length) return fail("Each portal can be in a journey once.", 400);
  const owned = await prisma.portal.findMany({ where: { id: { in: ids }, ownerId }, select: { id: true } });
  if (owned.length !== ids.length) return fail("A journey can only use your own portals.", 400);
  return steps.map((s) => ({ portalId: s.portalId, label: s.label || null }));
}

// ---------- the router ----------

export async function portals(method: string, path: string[], viewer: Viewer, body: unknown, query: Query = {}): Promise<Reply> {
  const me = viewer?.id ?? null;
  const [a, b, c, d] = path;

  // Public reads (signed out works for portals shared with everyone).
  if (a === "p" && b && !c && method === "GET") {
    const p = await prisma.portal.findUnique({ where: { code: b.toUpperCase() } });
    if (!p) return NOT_FOUND();
    const via = await openableVia(p, me, query);
    const card = await cardFor(p, me, query.k, via);
    if (!card) return NOT_FOUND();
    const journey = query.j ? await journeyContext(query.j, p.id, me, query.k) : null;
    return ok({ portal: card, journey, mine: me === p.ownerId });
  }
  if (a === "j" && b && !c && method === "GET") {
    const found = await journeyFor(b.toUpperCase(), me, query.k);
    if (!found) return NOT_FOUND();
    const { j, g } = found;
    if (!g.ok) {
      if (g.status === 404) return NOT_FOUND();
      return fail(g.reason, g.status);
    }
    const owner = await prisma.user.findUnique({ where: { id: j.ownerId }, select: ownerSelect });
    const steps = [];
    for (const s of j.steps) {
      if (!s.portal.enabled && s.portal.ownerId !== me) continue;
      const card = await cardFor(s.portal, me, null, true);
      if (card) steps.push({ position: steps.length, label: s.label, portal: { ...card, url: linkFor("p", s.portal.code, "everyone", null) } });
    }
    const progress = me ? await prisma.journeyProgress.findUnique({ where: { userId_journeyId: { userId: me, journeyId: j.id } } }) : null;
    return ok({
      journey: {
        code: j.code,
        title: j.title,
        description: j.description,
        owner: owner ? serializeUserBrief(owner) : null,
        url: linkFor("j", j.code, j.access, me === j.ownerId || j.access !== "link" ? j.linkKey : query.k ?? null),
        steps,
        progress: progress ? { step: progress.step, done: progress.done } : null,
      },
      mine: me === j.ownerId,
    });
  }
  if (a === "on" && b === "video" && c && !d && method === "GET") {
    const list = await prisma.portal.findMany({ where: { onVideoId: c }, orderBy: { createdAt: "asc" }, take: MAX_ON_VIDEO });
    const cards = [];
    for (const p of list) {
      const card = await cardFor(p, me, null);
      if (card && card.can.ok) cards.push(card);
    }
    return ok({ portals: cards });
  }
  if (a === "on" && b === "user" && c && !d && method === "GET") {
    const u = await prisma.user.findFirst({ where: { username: { equals: c, mode: "insensitive" }, status: "active" }, select: { id: true } });
    if (!u) return fail("Account not found", 404);
    const [list, journeys] = await Promise.all([
      prisma.portal.findMany({ where: { ownerId: u.id, onProfile: true }, orderBy: { createdAt: "asc" }, take: MAX_ON_PROFILE }),
      prisma.journey.findMany({
        where: { ownerId: u.id, onProfile: true },
        orderBy: { createdAt: "asc" },
        take: MAX_ON_PROFILE,
        include: { _count: { select: { steps: true } } },
      }),
    ]);
    const cards = [];
    for (const p of list) {
      const card = await cardFor(p, me, null);
      if (card && card.can.ok) cards.push(card);
    }
    const js = [];
    for (const j of journeys) {
      const g = await gate(j, me, null);
      if (g.ok) js.push({ code: j.code, title: j.title, description: j.description, steps: j._count.steps, url: linkFor("j", j.code, "everyone", null) });
    }
    return ok({ portals: cards, journeys: js });
  }

  if (!viewer) return SIGN_IN();

  // Mine.
  if (!a && method === "GET") {
    const [list, journeys] = await Promise.all([
      prisma.portal.findMany({ where: { ownerId: me! }, orderBy: { createdAt: "desc" } }),
      prisma.journey.findMany({ where: { ownerId: me! }, orderBy: { createdAt: "desc" }, include: { steps: true } }),
    ]);
    return ok({
      kinds: KINDS,
      coming: COMING,
      access: ACCESS,
      portals: await Promise.all(list.map(mineView)),
      journeys: await Promise.all(journeys.map(journeyMine)),
    });
  }
  if (!a && method === "POST") {
    const parsed = portalSchema.safeParse(body);
    if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Check the portal details.", 400);
    const input = parsed.data;
    if ((await prisma.portal.count({ where: { ownerId: me! } })) >= MAX_PORTALS) {
      return fail(`You can have up to ${MAX_PORTALS} portals. Delete some first.`, 400);
    }
    const share = await mayShare(input.kind, input.targetId, me!);
    if (!share.ok) return fail(share.reason, 400);
    const settings = await portalSettings(me!, input, null);
    if ("error" in settings) return settings.error;
    let code = newCode();
    while (await prisma.portal.findUnique({ where: { code }, select: { id: true } })) code = newCode();
    const p = await prisma.portal.create({
      data: {
        code,
        ownerId: me!,
        kind: input.kind,
        targetId: input.targetId,
        ...settings.data,
        title: input.title || share.title,
      },
    });
    await tellInvited(me!, p.access === "invited" ? p.invitedIds : [], p.title, "p", p.code);
    return ok({ portal: await mineView(p) }, 201);
  }
  if (a === "history" && !b) {
    if (method === "DELETE") {
      const { count } = await prisma.portalVisit.deleteMany({ where: { userId: me! } });
      return ok({ deleted: count });
    }
    if (method !== "GET") return fail("Not found", 404);
    const visits = await prisma.portalVisit.findMany({ where: { userId: me! }, orderBy: { createdAt: "desc" }, take: 50 });
    const portalsById = new Map(
      (await prisma.portal.findMany({ where: { id: { in: [...new Set(visits.map((v) => v.portalId))] } } })).map((p) => [p.id, p]),
    );
    const items = [];
    for (const v of visits) {
      const p = portalsById.get(v.portalId);
      if (!p) continue;
      // Still checked: a portal that's no longer shared with them drops out.
      const card = await cardFor(p, me, null);
      if (!card) continue;
      items.push({
        at: v.createdAt.toISOString(),
        journey: v.journeyId ? { step: v.step } : null,
        from: v.fromKind ? { kind: v.fromKind, id: v.fromId } : null,
        portal: { ...card, url: linkFor("p", p.code, "everyone", null) },
      });
    }
    return ok({ history: items });
  }
  if (a === "p" && b && c === "open" && !d && method === "POST") {
    const parsed = openSchema.safeParse(body ?? {});
    if (!parsed.success) return fail("Check the request.", 400);
    const p = await prisma.portal.findUnique({ where: { code: b.toUpperCase() } });
    if (!p) return NOT_FOUND();
    const q = { k: parsed.data.k ?? query.k, j: parsed.data.j ?? query.j };
    const via = await openableVia(p, me, q);
    if (!via) {
      const g = await gate(p, me, q.k);
      if (!g.ok) return g.status === 404 ? NOT_FOUND() : fail(g.reason, g.status);
    }
    const r = await resolveTarget(p.kind, p.targetId, me, p.ownerId);
    if (!r.ok) return fail(r.reason, 409);
    let action = r.action;
    if (action === "join") {
      if (!parsed.data.join) return ok({ action, target: r.target });
      await prisma.conversationParticipant.upsert({
        where: { conversationId_userId: { conversationId: r.target.id, userId: me! } },
        create: { conversationId: r.target.id, userId: me!, role: "member" },
        update: {},
      });
      action = "open";
    }
    const journey = q.j ? await journeyContext(q.j, p.id, me, q.k) : null;
    const from = parsed.data.from;
    const visitData = {
      userId: me!,
      portalId: p.id,
      journeyId: null as string | null,
      step: journey?.step ?? null,
      fromKind: from?.kind ?? null,
      fromId: from?.id ?? null,
    };
    if (journey) {
      const j = await prisma.journey.findUnique({ where: { code: journey.code }, select: { id: true, ownerId: true } });
      if (j) {
        visitData.journeyId = j.id;
        if (j.ownerId !== me) {
          const before = await prisma.journeyProgress.findUnique({ where: { userId_journeyId: { userId: me!, journeyId: j.id } } });
          const done = journey.step === journey.total - 1;
          await prisma.journeyProgress.upsert({
            where: { userId_journeyId: { userId: me!, journeyId: j.id } },
            create: { userId: me!, journeyId: j.id, step: journey.step, done },
            update: { step: Math.max(before?.step ?? 0, journey.step), done: before?.done || done },
          });
          await prisma.journey.update({
            where: { id: j.id },
            data: {
              ...(before ? {} : { starts: { increment: 1 } }),
              ...(done && !before?.done ? { finishes: { increment: 1 } } : {}),
            },
          });
        }
      }
    }
    await prisma.portalVisit.create({ data: visitData });
    if (p.ownerId !== me) await prisma.portal.update({ where: { id: p.id }, data: { opens: { increment: 1 } } });
    return ok({ action, target: r.target, journey });
  }
  if (a === "j" && b && c === "progress" && !d && method === "POST") {
    const parsed = progressSchema.safeParse(body ?? {});
    if (!parsed.success) return fail("Check the request.", 400);
    const found = await journeyFor(b.toUpperCase(), me, parsed.data.k ?? query.k);
    if (!found || !found.g.ok) return NOT_FOUND();
    const { j } = found;
    const step = Math.min(parsed.data.step, Math.max(0, j.steps.length - 1));
    const row = await prisma.journeyProgress.upsert({
      where: { userId_journeyId: { userId: me!, journeyId: j.id } },
      create: { userId: me!, journeyId: j.id, step, done: parsed.data.done ?? false },
      update: { step, ...(parsed.data.done !== undefined ? { done: parsed.data.done } : {}) },
    });
    return ok({ progress: { step: row.step, done: row.done } });
  }

  // My journeys.
  if (a === "journeys") {
    if (!b && method === "POST") {
      const parsed = journeySchema.safeParse(body);
      if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Check the journey details.", 400);
      const input = parsed.data;
      if ((await prisma.journey.count({ where: { ownerId: me! } })) >= MAX_JOURNEYS) {
        return fail(`You can have up to ${MAX_JOURNEYS} journeys.`, 400);
      }
      const steps = await stepsFor(me!, input.steps);
      if (!Array.isArray(steps)) return steps;
      const ids = await idsFor(input.invited, me!);
      if (!Array.isArray(ids)) return ids;
      if (input.onProfile && (await prisma.journey.count({ where: { ownerId: me!, onProfile: true } })) >= MAX_ON_PROFILE) {
        return fail(`Your profile can show up to ${MAX_ON_PROFILE} journeys.`, 400);
      }
      let code = newCode();
      while (await prisma.journey.findUnique({ where: { code }, select: { id: true } })) code = newCode();
      const acc = input.access ?? "everyone";
      const j = await prisma.journey.create({
        data: {
          code,
          ownerId: me!,
          title: input.title,
          description: input.description || null,
          access: acc,
          invitedIds: ids,
          linkKey: acc === "link" ? newKey() : null,
          onProfile: input.onProfile ?? false,
          steps: { create: steps.map((s, i) => ({ position: i, portalId: s.portalId, label: s.label })) },
        },
        include: { steps: true },
      });
      await tellInvited(me!, acc === "invited" ? ids : [], j.title, "j", j.code);
      return ok({ journey: await journeyMine(j) }, 201);
    }
    if (b && !c) {
      const j = await prisma.journey.findUnique({ where: { id: b }, include: { steps: true } });
      if (!j || j.ownerId !== me) return fail("Not found", 404);
      if (method === "DELETE") {
        await prisma.journey.delete({ where: { id: j.id } });
        return ok({ deleted: true });
      }
      if (method === "PATCH") {
        const parsed = journeyPatch.safeParse(body);
        if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Check the journey details.", 400);
        const input = parsed.data;
        const data: Record<string, unknown> = {};
        if (input.title) data.title = input.title;
        if (input.description !== undefined) data.description = input.description || null;
        if (input.access) data.access = input.access;
        if (input.enabled !== undefined) data.enabled = input.enabled;
        if (input.onProfile !== undefined) {
          if (input.onProfile && !j.onProfile && (await prisma.journey.count({ where: { ownerId: me!, onProfile: true } })) >= MAX_ON_PROFILE) {
            return fail(`Your profile can show up to ${MAX_ON_PROFILE} journeys.`, 400);
          }
          data.onProfile = input.onProfile;
        }
        const nextAccess = input.access ?? j.access;
        if (nextAccess === "link" && (!j.linkKey || input.newLink)) data.linkKey = newKey();
        let newlyInvited: string[] = [];
        if (input.invited !== undefined) {
          const ids = await idsFor(input.invited, me!);
          if (!Array.isArray(ids)) return ids;
          newlyInvited = ids.filter((id) => !j.invitedIds.includes(id));
          data.invitedIds = ids;
        }
        if (input.steps) {
          const steps = await stepsFor(me!, input.steps);
          if (!Array.isArray(steps)) return steps;
          await prisma.$transaction([
            prisma.journeyStep.deleteMany({ where: { journeyId: j.id } }),
            prisma.journeyStep.createMany({ data: steps.map((s, i) => ({ journeyId: j.id, position: i, portalId: s.portalId, label: s.label })) }),
          ]);
        }
        const saved = await prisma.journey.update({ where: { id: j.id }, data, include: { steps: true } });
        if (saved.access === "invited") await tellInvited(me!, newlyInvited, saved.title, "j", saved.code);
        return ok({ journey: await journeyMine(saved) });
      }
    }
    return fail("Not found", 404);
  }

  // One of my portals.
  if (a && !b && (method === "PATCH" || method === "DELETE")) {
    const p = await prisma.portal.findUnique({ where: { id: a } });
    if (!p || p.ownerId !== me) return fail("Not found", 404);
    if (method === "DELETE") {
      await prisma.portal.delete({ where: { id: p.id } });
      return ok({ deleted: true });
    }
    const parsed = portalPatch.safeParse(body);
    if (!parsed.success) return fail(parsed.error.issues[0]?.message ?? "Check the portal details.", 400);
    const settings = await portalSettings(me!, parsed.data, p);
    if ("error" in settings) return settings.error;
    const newlyInvited = ((settings.data.invitedIds as string[] | undefined) ?? []).filter((id) => !p.invitedIds.includes(id));
    const saved = await prisma.portal.update({ where: { id: p.id }, data: settings.data });
    if (saved.access === "invited") await tellInvited(me!, newlyInvited, saved.title, "p", saved.code);
    return ok({ portal: await mineView(saved) });
  }

  return fail("Not found", 404);
}
