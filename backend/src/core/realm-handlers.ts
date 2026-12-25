import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { InsufficientFundsError, moveAll } from "./ledger.js";
import {
  AI_COIN_PRICE,
  COLLECT,
  DECOR,
  FREE_AI_PER_DAY,
  LIMITS,
  LIVE_MS,
  MAX_PLAYERS,
  MAX_SPEED,
  OBJECT_TYPES,
  POINTS,
  RADIUS,
  REACH,
  type RealmObject,
  TEMPLATES,
  THEMES,
  VISIBILITY,
  aiReady,
  aiWorld,
  cleanObjects,
  newCode,
  publicObjects,
  safeWords,
  simpleWorld,
  today,
  wordsIn,
} from "./realm.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";

// FLIQ REALM (/api/realm/...). Shared by the website and the AWS API.
//   GET    /realm/options                      templates, themes, objects, limits, free AI setups left today
//   GET    /realm/discover?sort=popular|new&q= published public worlds, with how many are in them now
//   GET    /realm/mine                         worlds you made or help edit
//   GET    /realm/user/:username               a creator's published worlds you may visit
//   POST   /realm/generate                     { prompt, template?, useCoin? } a new draft world from a sentence
//   POST   /realm                              { title, template } a new empty draft
//   GET    /realm/w/:code                      one world (only if you may enter it)
//   PUT    /realm/w/:code                      edit (owner or editor; visibility and players: owner)
//   POST   /realm/w/:code/publish              { publish } owner
//   DELETE /realm/w/:code                      owner
//   POST   /realm/w/:code/members              { username, role: editor|banned } owner
//   DELETE /realm/w/:code/members/:username    owner
//   POST   /realm/w/:code/join                 step in
//   POST   /realm/w/:code/state                { x, z, yaw, since } where you are; who else is here and what happened
//   POST   /realm/w/:code/act                  { objectId, answer? } collect, answer a quiz, pass a checkpoint
//   POST   /realm/w/:code/chat                 { text }
//   POST   /realm/w/:code/leave
//   POST   /realm/w/:code/report               { reason }

export type Viewer = { id: string; isAdmin?: boolean } | null;
export type RealmQuery = { sort?: string | null; q?: string | null };

export function realmRateLimit(method: string, path: string[], userId: string) {
  if (path[0] === "generate") return { bucket: `realm:gen:${userId}`, limit: 10, windowMs: 60_000 };
  if (path[2] === "state") return { bucket: `realm:state:${userId}`, limit: 150, windowMs: 60_000 };
  if (path[2] === "chat") return { bucket: `realm:chat:${userId}`, limit: 20, windowMs: 60_000 };
  if (method !== "GET") return { bucket: `realm:write:${userId}`, limit: 60, windowMs: 60_000 };
  return { bucket: `realm:read:${userId}`, limit: 120, windowMs: 60_000 };
}

const REPORTS_TO_HIDE = 3;
const userSelect = { ...publicUserSelect } as const;
type RealmRow = NonNullable<Awaited<ReturnType<typeof loadRealm>>>;
type Role = "owner" | "editor" | "player";

const loadRealm = (code: string) =>
  prisma.realm.findUnique({
    where: { code },
    include: { owner: { select: { ...userSelect, isPrivate: true, status: true } }, members: true },
  });

const objectsOf = (r: { objects: unknown }) => (Array.isArray(r.objects) ? (r.objects as RealmObject[]) : []);

async function blockedBetween(a: string, b: string) {
  if (a === b) return false;
  const row = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: a, blockedId: b }, { blockerId: b, blockedId: a }] },
    select: { id: true },
  });
  return Boolean(row);
}

/** May [me] enter this world, and as what. */
async function access(r: RealmRow, me: string): Promise<{ ok: true; role: Role } | { ok: false; status: number; error: string }> {
  const gone = { ok: false as const, status: 404, error: "This world isn't available." };
  if (r.ownerId === me) return { ok: true, role: "owner" };
  const member = r.members.find((m) => m.userId === me);
  if (member?.role === "editor") return { ok: true, role: "editor" };
  if (member?.role === "banned") return { ok: false, status: 403, error: "The creator has removed you from this world." };
  if (r.owner.status !== "active" || r.status !== "published") return gone;
  if (await blockedBetween(me, r.ownerId)) return gone;
  if (r.visibility === "private") return gone;
  if (r.visibility === "followers") {
    const f = await prisma.follow.findUnique({
      where: { followerId_followingId: { followerId: me, followingId: r.ownerId } },
      select: { status: true },
    });
    if (f?.status !== "accepted") return { ok: false, status: 403, error: "Only the creator's followers can enter this world." };
  }
  return { ok: true, role: "player" };
}

async function liveCounts(ids: string[]) {
  if (!ids.length) return new Map<string, number>();
  const rows = await prisma.realmPlayer.groupBy({
    by: ["realmId"],
    where: { realmId: { in: ids }, lastSeen: { gte: new Date(Date.now() - LIVE_MS) } },
    _count: { _all: true },
  });
  return new Map(rows.map((r) => [r.realmId, r._count._all]));
}

function card(r: { id: string; code: string; title: string; description: string; template: string; theme: string; status: string; visibility: string; plays: number; aiMade: boolean; objects: unknown; owner: Parameters<typeof serializeUserBrief>[0] }, live: number) {
  const objects = objectsOf(r);
  return {
    code: r.code,
    title: r.title,
    description: r.description,
    template: r.template,
    theme: r.theme,
    status: r.status,
    visibility: r.visibility,
    plays: r.plays,
    playersNow: live,
    aiMade: r.aiMade,
    activities: activitiesOf(objects),
    owner: serializeUserBrief(r.owner),
  };
}

function activitiesOf(objects: RealmObject[]) {
  const out: string[] = [];
  if (objects.some((o) => o.type in COLLECT)) out.push("collect");
  if (objects.some((o) => o.type === "quiz")) out.push("quiz");
  if (objects.some((o) => o.type === "checkpoint")) out.push("race");
  return out;
}

async function leaderboard(realmId: string) {
  const rows = await prisma.realmScore.groupBy({
    by: ["userId"],
    where: { realmId },
    _sum: { points: true },
    orderBy: { _sum: { points: "desc" } },
    take: 10,
  });
  const users = await prisma.user.findMany({ where: { id: { in: rows.map((r) => r.userId) } }, select: userSelect });
  const byId = new Map(users.map((u) => [u.id, u]));
  return rows.flatMap((r) => {
    const u = byId.get(r.userId);
    return u ? [{ user: serializeUserBrief(u), points: r._sum.points ?? 0 }] : [];
  });
}

async function detail(r: RealmRow, me: string, role: Role) {
  const objects = objectsOf(r);
  const canEdit = role !== "player";
  const [live, board, mine, editors] = await Promise.all([
    liveCounts([r.id]),
    leaderboard(r.id),
    prisma.realmScore.findMany({ where: { realmId: r.id, userId: me }, select: { objectId: true, points: true } }),
    canEdit
      ? prisma.user.findMany({ where: { id: { in: r.members.map((m) => m.userId) } }, select: userSelect })
      : Promise.resolve([]),
  ]);
  return {
    realm: {
      ...card(r, live.get(r.id) ?? 0),
      role,
      version: r.version,
      maxPlayers: r.maxPlayers,
      prompt: canEdit ? r.prompt : undefined,
      objects: canEdit ? objects : publicObjects(objects),
      done: mine.map((s) => s.objectId),
      myPoints: mine.reduce((a, s) => a + s.points, 0),
      leaderboard: board,
      members: canEdit
        ? r.members.flatMap((m) => {
            const u = editors.find((e) => e.id === m.userId);
            return u ? [{ user: serializeUserBrief(u), role: m.role }] : [];
          })
        : undefined,
    },
  };
}

async function freeLeft(me: string) {
  const row = await prisma.realmGen.findUnique({ where: { userId_day: { userId: me, day: today() } } });
  return Math.max(0, FREE_AI_PER_DAY - (row?.count ?? 0));
}

async function createRealm(me: string, d: { title: string; description: string; template: string; theme: string; objects: RealmObject[]; prompt: string; aiMade: boolean }) {
  for (let i = 0; i < 5; i++) {
    try {
      return await prisma.realm.create({
        data: { code: newCode(), ownerId: me, title: d.title, description: d.description, template: d.template, theme: d.theme, objects: d.objects, prompt: d.prompt, aiMade: d.aiMade },
      });
    } catch (e) {
      if ((e as { code?: string }).code !== "P2002") throw e;
    }
  }
  throw new Error("Could not pick a world code");
}

const genSchema = z.object({
  prompt: z.string().trim().min(3).max(300),
  template: z.enum(TEMPLATES).optional(),
  useCoin: z.boolean().optional(),
});

async function generate(me: string, body: unknown): Promise<Reply> {
  const p = genSchema.safeParse(body);
  if (!p.success) return fail("Describe your world in a few words (up to 300 characters).", 400);
  const { prompt, template, useCoin } = p.data;
  if (!(await safeWords(prompt))) return fail("That idea goes against our Community Guidelines.", 422);
  let left = await freeLeft(me);
  let draft = null;
  let note: string | null = null;
  let paid = false;
  const refId = `realm-ai:${me}:${Date.now()}`;
  if (aiReady() && (left > 0 || useCoin)) {
    if (left <= 0) {
      try {
        await prisma.$transaction((tx) => moveAll(tx, [{ userId: me, currency: "coins", amount: -AI_COIN_PRICE, kind: "realm_ai", refId }]));
        paid = true;
      } catch (e) {
        if (!(e instanceof InsufficientFundsError)) throw e;
        return fail(`You need ${AI_COIN_PRICE} coin for another AI setup today.`, 402);
      }
    }
    const res = await aiWorld(prompt, template);
    if (res.ok) {
      if (!(await safeWords(wordsIn(res.draft.title, res.draft.description, res.draft.objects)))) {
        note = "The AI's world didn't pass our safety check, so it was made with the simple builder.";
      } else {
        draft = res.draft;
        if (!paid) {
          await prisma.realmGen.upsert({
            where: { userId_day: { userId: me, day: today() } },
            create: { userId: me, day: today(), count: 1 },
            update: { count: { increment: 1 } },
          });
          left -= 1;
        }
      }
    } else if (res.refused) {
      if (paid) await refund(me, refId);
      return fail(`The AI couldn't make that world: ${res.refused}`, 422);
    } else {
      note = "The AI wasn't available, so this was made with the simple builder.";
    }
    if (!draft && paid) await refund(me, refId);
  } else if (!aiReady()) {
    note = "AI setup isn't switched on, so this was made with the simple builder.";
  } else {
    note = `You've used today's ${FREE_AI_PER_DAY} free AI setups, so this was made with the simple builder.`;
  }
  const made = draft ?? simpleWorld(prompt, template);
  const r = await createRealm(me, { ...made, prompt, aiMade: Boolean(draft) });
  const full = await loadRealm(r.code);
  return ok({ ...(await detail(full!, me, "owner")), ai: Boolean(draft), note, freeLeft: Math.max(0, left) }, 201);
}

async function refund(me: string, refId: string) {
  await prisma.$transaction((tx) => moveAll(tx, [{ userId: me, currency: "coins", amount: AI_COIN_PRICE, kind: "realm_ai_refund", refId }]));
}

const editSchema = z.object({
  title: z.string().trim().min(1).max(60).optional(),
  description: z.string().trim().max(200).optional(),
  template: z.enum(TEMPLATES).optional(),
  theme: z.enum(THEMES).optional(),
  objects: z.unknown().optional(),
  visibility: z.enum(VISIBILITY).optional(),
  maxPlayers: z.number().int().min(1).max(MAX_PLAYERS).optional(),
});

async function edit(r: RealmRow, me: string, role: Role, body: unknown): Promise<Reply> {
  if (role === "player") return fail("Only the creator and their editors can change this world.", 403);
  const p = editSchema.safeParse(body);
  if (!p.success) return fail("Some of those settings aren't valid.", 400);
  const v = p.data;
  if (role !== "owner" && (v.visibility !== undefined || v.maxPlayers !== undefined)) {
    return fail("Only the creator can change who can enter.", 403);
  }
  let objects = objectsOf(r);
  if (v.objects !== undefined) {
    const c = cleanObjects(v.objects);
    if (!c.ok) return fail(c.error, 400);
    objects = c.objects;
  }
  const title = v.title ?? r.title;
  const description = v.description ?? r.description;
  if (!(await safeWords(wordsIn(title, description, objects)))) return fail("Some words in this world go against our Community Guidelines.", 422);
  await prisma.realm.update({
    where: { id: r.id },
    data: { ...v, objects, version: { increment: 1 } },
  });
  const full = await loadRealm(r.code);
  return ok(await detail(full!, me, role));
}

async function members(r: RealmRow, me: string, role: Role, method: string, rest: string[], body: unknown): Promise<Reply> {
  if (role !== "owner") return fail("Only the creator can manage people.", 403);
  if (method === "POST" && rest.length === 0) {
    const p = z.object({ username: z.string().trim().min(1).max(40), role: z.enum(["editor", "banned"]) }).safeParse(body);
    if (!p.success) return fail("Give a username and a role.", 400);
    const u = await prisma.user.findFirst({ where: { username: p.data.username.replace(/^@/, ""), status: "active" }, select: { id: true } });
    if (!u || (await blockedBetween(me, u.id))) return fail("We couldn't find that person.", 404);
    if (u.id === me) return fail("You already own this world.", 400);
    if (p.data.role === "editor" && r.members.filter((m) => m.role === "editor").length >= 10) return fail("A world can have up to 10 editors.", 400);
    await prisma.realmMember.upsert({
      where: { realmId_userId: { realmId: r.id, userId: u.id } },
      create: { realmId: r.id, userId: u.id, role: p.data.role },
      update: { role: p.data.role },
    });
    if (p.data.role === "banned") await prisma.realmPlayer.deleteMany({ where: { realmId: r.id, userId: u.id } });
  } else if (method === "DELETE" && rest.length === 1) {
    const u = await prisma.user.findFirst({ where: { username: rest[0] }, select: { id: true } });
    if (u) await prisma.realmMember.deleteMany({ where: { realmId: r.id, userId: u.id } });
  } else return fail("Not found", 404);
  const full = await loadRealm(r.code);
  return ok(await detail(full!, me, role));
}

function playerCard(p: { userId: string; x: number; z: number; yaw: number; user: Parameters<typeof serializeUserBrief>[0] }) {
  return { user: serializeUserBrief(p.user), x: p.x, z: p.z, yaw: p.yaw };
}

async function join(r: RealmRow, me: string, role: Role): Promise<Reply> {
  if (r.status === "hidden" && role !== "owner") return fail("This world isn't available.", 404);
  const since = new Date(Date.now() - LIVE_MS);
  const [here, existing] = await Promise.all([
    prisma.realmPlayer.count({ where: { realmId: r.id, lastSeen: { gte: since }, userId: { not: me } } }),
    prisma.realmPlayer.findUnique({ where: { realmId_userId: { realmId: r.id, userId: me } } }),
  ]);
  if (role === "player" && here >= r.maxPlayers) return fail("This world is full right now. Try again in a bit.", 409);
  const spawn = { x: Math.round((Math.random() - 0.5) * 200), z: -500, yaw: 0 };
  await prisma.realmPlayer.upsert({
    where: { realmId_userId: { realmId: r.id, userId: me } },
    create: { realmId: r.id, userId: me, ...spawn },
    update: { ...spawn, lastSeen: new Date(), raceAt: null, raceNext: 1 },
  });
  if (!existing && role === "player") await prisma.realm.update({ where: { id: r.id }, data: { plays: { increment: 1 } } });
  await prisma.realmEvent.create({ data: { realmId: r.id, userId: me, kind: "join" } });
  return ok({ spawn, ...(await detail(r, me, role)) });
}

const stateSchema = z.object({
  x: z.number().finite(),
  z: z.number().finite(),
  yaw: z.number().finite(),
  since: z.string().datetime().optional(),
});

async function state(r: RealmRow, me: string, body: unknown): Promise<Reply> {
  const p = stateSchema.safeParse(body);
  if (!p.success) return fail("Send where you are.", 400);
  const player = await prisma.realmPlayer.findUnique({ where: { realmId_userId: { realmId: r.id, userId: me } } });
  if (!player || Date.now() - player.lastSeen.getTime() > LIVE_MS * 2) return fail("Step into the world first.", 409);
  let { x, z } = p.data;
  const rr = Math.hypot(x, z);
  if (rr > RADIUS) {
    x = (x * RADIUS) / rr;
    z = (z * RADIUS) / rr;
  }
  // Nobody moves faster than MAX_SPEED: a jump further than that is refused
  // and the server's last known place is kept.
  const secs = Math.max(0.25, (Date.now() - player.lastSeen.getTime()) / 1000);
  const moved = Math.hypot(x - player.x, z - player.z);
  const tooFast = moved > MAX_SPEED * secs + 50;
  if (tooFast) {
    x = player.x;
    z = player.z;
  }
  await prisma.realmPlayer.update({
    where: { realmId_userId: { realmId: r.id, userId: me } },
    data: { x, z, yaw: p.data.yaw, lastSeen: new Date() },
  });
  const sinceDate = p.data.since ? new Date(p.data.since) : new Date(Date.now() - 30_000);
  const [others, events, board] = await Promise.all([
    prisma.realmPlayer.findMany({
      where: { realmId: r.id, userId: { not: me }, lastSeen: { gte: new Date(Date.now() - LIVE_MS) } },
      include: { user: { select: userSelect } },
      take: MAX_PLAYERS,
    }),
    prisma.realmEvent.findMany({
      where: { realmId: r.id, createdAt: { gt: sinceDate } },
      include: { user: { select: userSelect } },
      orderBy: { createdAt: "asc" },
      take: 50,
    }),
    leaderboard(r.id),
  ]);
  return ok({
    you: { x, z, corrected: tooFast },
    players: others.map(playerCard),
    events: events.map((e) => ({ id: e.id, kind: e.kind, text: e.text, user: serializeUserBrief(e.user), at: e.createdAt.toISOString() })),
    leaderboard: board,
    version: r.version,
    now: new Date().toISOString(),
  });
}

async function act(r: RealmRow, me: string, body: unknown): Promise<Reply> {
  const p = z.object({ objectId: z.string().min(1).max(16), answer: z.number().int().min(0).max(3).optional() }).safeParse(body);
  if (!p.success) return fail("Pick something to use.", 400);
  const obj = objectsOf(r).find((o) => o.id === p.data.objectId);
  if (!obj) return fail("That isn't in this world any more.", 404);
  const player = await prisma.realmPlayer.findUnique({ where: { realmId_userId: { realmId: r.id, userId: me } } });
  if (!player || Date.now() - player.lastSeen.getTime() > LIVE_MS) return fail("Step into the world first.", 409);
  if (Math.hypot(obj.x - player.x, obj.z - player.z) > REACH) return fail("Walk closer to use that.", 409);
  const done = await prisma.realmScore.findUnique({ where: { realmId_userId_objectId: { realmId: r.id, userId: me, objectId: obj.id } } });

  const score = async (points: number, kind: string, text: string) => {
    try {
      await prisma.realmScore.create({ data: { realmId: r.id, userId: me, objectId: obj.id, points } });
    } catch (e) {
      if ((e as { code?: string }).code === "P2002") return false;
      throw e;
    }
    await prisma.realmEvent.create({ data: { realmId: r.id, userId: me, kind, text } });
    return true;
  };

  if (obj.type in COLLECT) {
    if (done) return ok({ result: "already", points: 0 });
    const pts = COLLECT[obj.type as keyof typeof COLLECT];
    const got = await score(pts, "collect", obj.type);
    return ok({ result: got ? "collected" : "already", points: got ? pts : 0 });
  }
  if (obj.type === "quiz") {
    if (done) return ok({ result: "already", points: 0 });
    if (p.data.answer === undefined) return fail("Pick an answer.", 400);
    if (p.data.answer !== obj.answer) return ok({ result: "wrong", points: 0 });
    const got = await score(POINTS.quiz, "quiz", obj.question ?? "");
    return ok({ result: got ? "correct" : "already", points: got ? POINTS.quiz : 0 });
  }
  if (obj.type === "checkpoint") {
    const total = objectsOf(r).filter((o) => o.type === "checkpoint").length;
    const n = obj.n ?? 1;
    if (n === 1) {
      await prisma.realmPlayer.update({ where: { realmId_userId: { realmId: r.id, userId: me } }, data: { raceAt: new Date(), raceNext: total > 1 ? 2 : 1 } });
      if (total > 1) return ok({ result: "race_started", next: 2, total });
    } else if (!player.raceAt || n !== player.raceNext) {
      return ok({ result: "wrong_order", next: player.raceAt ? player.raceNext : 1, total });
    } else if (n < total) {
      await prisma.realmPlayer.update({ where: { realmId_userId: { realmId: r.id, userId: me } }, data: { raceNext: n + 1 } });
      return ok({ result: "checkpoint", next: n + 1, total });
    }
    const started = n === 1 ? new Date() : player.raceAt!;
    const ms = Date.now() - started.getTime();
    const best = player.finishMs === null || ms < player.finishMs ? ms : player.finishMs;
    await prisma.realmPlayer.update({ where: { realmId_userId: { realmId: r.id, userId: me } }, data: { raceAt: null, raceNext: 1, finishMs: best } });
    const got = await score(POINTS.finish, "finish", String(ms));
    if (!got) await prisma.realmEvent.create({ data: { realmId: r.id, userId: me, kind: "finish", text: String(ms) } });
    return ok({ result: "finished", ms, best, points: got ? POINTS.finish : 0 });
  }
  if (obj.type === "sign") return ok({ result: "read", text: obj.label ?? "" });
  return ok({ result: "nothing" });
}

async function chat(r: RealmRow, me: string, body: unknown): Promise<Reply> {
  const p = z.object({ text: z.string().trim().min(1).max(200) }).safeParse(body);
  if (!p.success) return fail("Say something short (up to 200 characters).", 400);
  const here = await prisma.realmPlayer.findUnique({ where: { realmId_userId: { realmId: r.id, userId: me } } });
  if (!here || Date.now() - here.lastSeen.getTime() > LIVE_MS) return fail("Step into the world first.", 409);
  if (!(await safeWords(p.data.text))) return fail("That goes against our Community Guidelines, so it wasn't sent.", 422);
  const e = await prisma.realmEvent.create({ data: { realmId: r.id, userId: me, kind: "chat", text: p.data.text } });
  return ok({ id: e.id }, 201);
}

async function report(r: RealmRow, me: string, role: Role, body: unknown): Promise<Reply> {
  if (role !== "player") return fail("You can't report your own world.", 400);
  const p = z.object({ reason: z.string().trim().min(1).max(200) }).safeParse(body);
  if (!p.success) return fail("Tell us what's wrong.", 400);
  await prisma.realmReport.upsert({
    where: { realmId_reporterId: { realmId: r.id, reporterId: me } },
    create: { realmId: r.id, reporterId: me, reason: p.data.reason },
    update: { reason: p.data.reason },
  });
  const n = await prisma.realmReport.count({ where: { realmId: r.id } });
  if (n >= REPORTS_TO_HIDE && r.status === "published") {
    await prisma.realm.update({ where: { id: r.id }, data: { status: "hidden" } });
    await prisma.realmPlayer.deleteMany({ where: { realmId: r.id } });
  }
  return ok({ reported: true });
}

const listSelect = { include: { owner: { select: userSelect } } } as const;

export async function realm(method: string, path: string[], viewer: Viewer, body: unknown, query: RealmQuery = {}): Promise<Reply> {
  if (!viewer) return fail("Sign in to visit FLIQ REALM worlds.", 401);
  const me = viewer.id;
  const [head, code, sub, ...rest] = path;

  if (method === "GET" && head === "options" && !code) {
    return ok({
      templates: TEMPLATES,
      themes: THEMES,
      visibility: VISIBILITY,
      objectTypes: OBJECT_TYPES,
      decor: DECOR,
      limits: { ...LIMITS, radius: RADIUS, reach: REACH, maxPlayers: MAX_PLAYERS },
      points: { ...COLLECT, ...POINTS },
      ai: aiReady(),
      freeAiLeft: await freeLeft(me),
      aiCoinPrice: AI_COIN_PRICE,
    });
  }

  if (method === "GET" && head === "discover" && !code) {
    const blocks = await prisma.blockedUser.findMany({ where: { OR: [{ blockerId: me }, { blockedId: me }] }, select: { blockerId: true, blockedId: true } });
    const hide = blocks.map((b) => (b.blockerId === me ? b.blockedId : b.blockerId));
    const q = (query.q ?? "").trim().slice(0, 60);
    const rows = await prisma.realm.findMany({
      where: {
        status: "published",
        visibility: "public",
        ownerId: { notIn: hide },
        owner: { status: "active" },
        ...(q ? { OR: [{ title: { contains: q, mode: "insensitive" as const } }, { description: { contains: q, mode: "insensitive" as const } }] } : {}),
      },
      orderBy: query.sort === "new" ? { publishedAt: "desc" } : [{ plays: "desc" }, { publishedAt: "desc" }],
      take: 40,
      ...listSelect,
    });
    const live = await liveCounts(rows.map((r) => r.id));
    const cards = rows.map((r) => card(r, live.get(r.id) ?? 0));
    if (query.sort !== "new") cards.sort((a, b) => b.playersNow - a.playersNow || b.plays - a.plays);
    return ok({ realms: cards });
  }

  if (method === "GET" && head === "mine" && !code) {
    const rows = await prisma.realm.findMany({
      where: { OR: [{ ownerId: me }, { members: { some: { userId: me, role: "editor" } } }] },
      orderBy: { updatedAt: "desc" },
      take: 60,
      ...listSelect,
    });
    const live = await liveCounts(rows.map((r) => r.id));
    return ok({ realms: rows.map((r) => ({ ...card(r, live.get(r.id) ?? 0), role: r.ownerId === me ? "owner" : "editor" })) });
  }

  if (method === "GET" && head === "user" && code && !sub) {
    const owner = await prisma.user.findFirst({ where: { username: code, status: "active" }, select: { id: true, isPrivate: true } });
    if (!owner || (await blockedBetween(me, owner.id))) return fail("Not found", 404);
    let follows = owner.id === me;
    if (!follows) {
      const f = await prisma.follow.findUnique({ where: { followerId_followingId: { followerId: me, followingId: owner.id } }, select: { status: true } });
      follows = f?.status === "accepted";
    }
    if (owner.isPrivate && !follows) return ok({ realms: [] });
    const rows = await prisma.realm.findMany({
      where: { ownerId: owner.id, status: "published", visibility: { in: follows ? ["public", "followers"] : ["public"] } },
      orderBy: { publishedAt: "desc" },
      take: 30,
      ...listSelect,
    });
    const live = await liveCounts(rows.map((r) => r.id));
    return ok({ realms: rows.map((r) => card(r, live.get(r.id) ?? 0)) });
  }

  if (method === "POST" && head === "generate" && !code) return generate(me, body);

  if (method === "POST" && !head) {
    const p = z.object({ title: z.string().trim().min(1).max(60), template: z.enum(TEMPLATES), theme: z.enum(THEMES).optional() }).safeParse(body);
    if (!p.success) return fail("Give your world a name and pick a template.", 400);
    if (!(await safeWords(p.data.title))) return fail("That name goes against our Community Guidelines.", 422);
    const r = await createRealm(me, { title: p.data.title, description: "", template: p.data.template, theme: p.data.theme ?? "forest", objects: [], prompt: "", aiMade: false });
    return ok(await detail((await loadRealm(r.code))!, me, "owner"), 201);
  }

  if (head !== "w" || !code) return fail("Not found", 404);
  const r = await loadRealm(code);
  if (!r) return fail("This world isn't available.", 404);
  const a = await access(r, me);
  if (!a.ok) return fail(a.error, a.status);
  const role = a.role;

  if (!sub) {
    if (method === "GET") return ok(await detail(r, me, role));
    if (method === "PUT") return edit(r, me, role, body);
    if (method === "DELETE") {
      if (role !== "owner") return fail("Only the creator can delete this world.", 403);
      await prisma.realm.delete({ where: { id: r.id } });
      return ok({ deleted: true });
    }
    return fail("Not found", 404);
  }
  if (sub === "members") return members(r, me, role, method, rest, body);
  if (method !== "POST" || rest.length) return fail("Not found", 404);
  switch (sub) {
    case "publish": {
      if (role !== "owner") return fail("Only the creator can publish this world.", 403);
      const p = z.object({ publish: z.boolean() }).safeParse(body);
      if (!p.success) return fail("Say whether to publish.", 400);
      if (r.status === "hidden") return fail("This world was hidden after reports, so it can't be published.", 403);
      if (p.data.publish && objectsOf(r).length === 0) return fail("Add at least one thing before publishing.", 400);
      if (p.data.publish && !(await safeWords(wordsIn(r.title, r.description, objectsOf(r))))) {
        return fail("Some words in this world go against our Community Guidelines.", 422);
      }
      await prisma.realm.update({
        where: { id: r.id },
        data: p.data.publish ? { status: "published", publishedAt: r.publishedAt ?? new Date() } : { status: "draft" },
      });
      return ok(await detail((await loadRealm(r.code))!, me, role));
    }
    case "join":
      return join(r, me, role);
    case "state":
      return state(r, me, body);
    case "act":
      return act(r, me, body);
    case "chat":
      return chat(r, me, body);
    case "leave":
      await prisma.realmPlayer.updateMany({ where: { realmId: r.id, userId: me }, data: { lastSeen: new Date(0) } });
      return ok({ left: true });
    case "report":
      return report(r, me, role, body);
  }
  return fail("Not found", 404);
}
