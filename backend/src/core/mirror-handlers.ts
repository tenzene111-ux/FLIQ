import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { ITEM_KINDS, type Item, MAX_ITEMS, DEFAULT_ITEMS, TEMPLATES, THEMES, parseItems, today } from "./mirror.js";
import { moderateText } from "./moderation.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";

// FLIQ MIRROR (/api/mirror/...). Shared by the website and the AWS API.
//   GET  /mirror/me                       your space's settings, what you can put in it, its numbers
//   PUT  /mirror/me                       save { enabled, template, theme, title, welcome, items }
//   GET  /mirror/u/:username              a creator's space, with only what you may see
//   POST /mirror/u/:username/visit        counted once a day per visitor
//   POST /mirror/u/:username/tap          someone opened something in the space
//   GET  /mirror/u/:username/collections/:id   the public videos in a collection shown in the space

export type Viewer = { id: string; isAdmin?: boolean } | null;

export function mirrorRateLimit(method: string, path: string[], userId: string) {
  if (method === "PUT") return { bucket: `mirror:save:${userId}`, limit: 20, windowMs: 60_000 };
  if (method === "POST") return { bucket: `mirror:count:${userId}`, limit: 60, windowMs: 60_000 };
  return { bucket: `mirror:read:${userId}`, limit: 120, windowMs: 60_000 };
}

const userSelect = { ...publicUserSelect, status: true } as const;

/** Can [me] see [owner]'s things: not blocked either way, and following them if their account is private. */
async function access(me: string, owner: { id: string; isPrivate: boolean; status: string }) {
  if (owner.id === me) return { ok: true as const, follows: true };
  if (owner.status !== "active") return { ok: false as const, status: 404, error: "This creator's space isn't available." };
  const [block, follow] = await Promise.all([
    prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: me, blockedId: owner.id }, { blockerId: owner.id, blockedId: me }] },
      select: { id: true },
    }),
    prisma.follow.findUnique({
      where: { followerId_followingId: { followerId: me, followingId: owner.id } },
      select: { status: true },
    }),
  ]);
  if (block) return { ok: false as const, status: 404, error: "This creator's space isn't available." };
  const follows = follow?.status === "accepted";
  if (owner.isPrivate && !follows) return { ok: false as const, status: 403, error: "This account is private. Follow them to visit their space." };
  return { ok: true as const, follows };
}

/** Which of a creator's videos a visitor may see. */
function videoWhere(ownerId: string, isOwner: boolean, follows: boolean) {
  return {
    userId: ownerId,
    status: "published",
    privacy: isOwner ? { in: ["everyone", "followers", "onlyMe"] } : follows ? { in: ["everyone", "followers"] } : "everyone",
  };
}

const videoSelect = { id: true, caption: true, thumbnailUrl: true, analytics: { select: { views: true } } } as const;

type Obj = {
  kind: Item["kind"];
  id: string;
  title: string;
  subtitle: string;
  imageUrl: string | null;
  open: Record<string, unknown>;
};

const clip = (s: string, n: number) => (s.length > n ? `${s.slice(0, n - 1)}…` : s);

/** Turns a space's items into what this visitor may see, in order, dropping anything gone or hidden. */
async function resolve(items: Item[], ownerId: string, me: string, follows: boolean): Promise<Obj[]> {
  const isOwner = ownerId === me;
  const ids = (k: Item["kind"]) => items.filter((i) => i.kind === k).map((i) => i.id);
  const vw = videoWhere(ownerId, isOwner, follows);
  const [videos, collections, projects, communities] = await Promise.all([
    prisma.video.findMany({ where: { ...vw, id: { in: ids("video") } }, select: videoSelect }),
    prisma.collection.findMany({
      where: { userId: ownerId, id: { in: ids("collection") } },
      select: {
        id: true,
        name: true,
        items: {
          where: { video: { status: "published", privacy: isOwner ? undefined : follows ? { in: ["everyone", "followers"] } : "everyone" } },
          orderBy: { createdAt: "desc" },
          select: { video: { select: { thumbnailUrl: true } } },
        },
      },
    }),
    prisma.coProject.findMany({
      where: {
        id: { in: ids("project") },
        status: "published",
        videoId: { not: null },
        OR: [{ ownerId }, { members: { some: { userId: ownerId, status: "active" } } }],
      },
      select: { id: true, title: true, videoId: true, _count: { select: { members: { where: { status: "active" } } } } },
    }),
    prisma.conversation.findMany({
      where: { id: { in: ids("community") }, isChannel: true, participants: { some: { userId: ownerId, role: { in: ["owner", "admin"] } } } },
      select: {
        id: true,
        name: true,
        avatarUrl: true,
        description: true,
        _count: { select: { participants: true } },
        participants: { where: { userId: me }, select: { id: true } },
      },
    }),
  ]);
  // A project's video is shown only if this visitor may see it.
  const projectVideos = await prisma.video.findMany({
    where: {
      id: { in: projects.map((p) => p.videoId!).filter(Boolean) },
      status: "published",
      privacy: isOwner ? undefined : follows ? { in: ["everyone", "followers"] } : "everyone",
    },
    select: videoSelect,
  });
  const byId = <T extends { id: string }>(rows: T[]) => new Map(rows.map((r) => [r.id, r]));
  const v = byId(videos);
  const c = byId(collections);
  const p = byId(projects);
  const pv = byId(projectVideos);
  const g = byId(communities);
  const out: Obj[] = [];
  for (const it of items) {
    if (it.kind === "video") {
      const x = v.get(it.id);
      if (x) out.push({ kind: "video", id: x.id, title: clip(x.caption || "Video", 80), subtitle: `${x.analytics?.views ?? 0} views`, imageUrl: x.thumbnailUrl || null, open: { videoId: x.id } });
    } else if (it.kind === "collection") {
      const x = c.get(it.id);
      if (!x || (!isOwner && x.items.length === 0)) continue;
      const n = x.items.length;
      out.push({ kind: "collection", id: x.id, title: clip(x.name, 60), subtitle: `${n} ${n === 1 ? "video" : "videos"}`, imageUrl: x.items[0]?.video.thumbnailUrl || null, open: { collectionId: x.id } });
    } else if (it.kind === "project") {
      const x = p.get(it.id);
      const pvid = x?.videoId ? pv.get(x.videoId) : undefined;
      if (!x || !pvid) continue;
      const n = Math.max(1, x._count.members);
      out.push({ kind: "project", id: x.id, title: clip(x.title, 60), subtitle: `Made together by ${n} creators`, imageUrl: pvid.thumbnailUrl || null, open: { videoId: pvid.id } });
    } else {
      const x = g.get(it.id);
      if (!x) continue;
      const n = x._count.participants;
      out.push({
        kind: "community",
        id: x.id,
        title: clip(x.name || "Community", 60),
        subtitle: `${n} ${n === 1 ? "member" : "members"}${x.description ? ` · ${clip(x.description, 50)}` : ""}`,
        imageUrl: x.avatarUrl,
        open: { conversationId: x.id, name: x.name ?? "", joined: x.participants.length > 0 },
      });
    }
  }
  return out;
}

async function defaultItems(ownerId: string, me: string, follows: boolean): Promise<Item[]> {
  const rows = await prisma.video.findMany({
    where: videoWhere(ownerId, ownerId === me, follows),
    orderBy: { createdAt: "desc" },
    take: DEFAULT_ITEMS,
    select: { id: true },
  });
  return rows.map((r) => ({ kind: "video" as const, id: r.id }));
}

async function space(me: string, username: string): Promise<Reply> {
  const owner = await prisma.user.findUnique({ where: { username: username.toLowerCase() }, select: userSelect });
  if (!owner) return fail("This creator's space isn't available.", 404);
  const a = await access(me, owner);
  if (!a.ok) return fail(a.error, a.status);
  const isOwner = owner.id === me;
  const m = await prisma.mirror.findUnique({ where: { userId: owner.id } });
  if (m && !m.enabled && !isOwner) return fail(`@${owner.username} has turned off their space.`, 404);
  const picked = parseItems(m?.items);
  const items = picked.length ? picked : await defaultItems(owner.id, me, a.follows);
  const objects = await resolve(items, owner.id, me, a.follows);
  return ok({
    mirror: {
      owner: serializeUserBrief(owner),
      mine: isOwner,
      enabled: m?.enabled ?? true,
      customised: picked.length > 0,
      template: m?.template ?? "gallery",
      theme: m?.theme ?? "violet",
      title: m?.title ?? `${owner.displayName}'s space`,
      welcome: m?.welcome ?? null,
      objects,
      ...(isOwner ? { visits: m?.visits ?? 0, taps: m?.taps ?? 0 } : {}),
    },
  });
}

const saveSchema = z.object({
  enabled: z.boolean().default(true),
  template: z.enum(TEMPLATES),
  theme: z.enum(THEMES),
  title: z.string().trim().max(60).optional().nullable(),
  welcome: z.string().trim().max(200).optional().nullable(),
  items: z.array(z.object({ kind: z.enum(ITEM_KINDS), id: z.string().min(1).max(40) })).max(MAX_ITEMS),
});

/** Only what the creator may show: their own published videos, collections, published projects they made or helped make, communities they run. */
async function allowedItems(me: string, items: Item[]) {
  const ids = (k: Item["kind"]) => items.filter((i) => i.kind === k).map((i) => i.id);
  const [v, c, p, g] = await Promise.all([
    prisma.video.findMany({ where: { id: { in: ids("video") }, userId: me, status: "published", privacy: { not: "onlyMe" } }, select: { id: true } }),
    prisma.collection.findMany({ where: { id: { in: ids("collection") }, userId: me }, select: { id: true } }),
    prisma.coProject.findMany({
      where: { id: { in: ids("project") }, status: "published", OR: [{ ownerId: me }, { members: { some: { userId: me, status: "active" } } }] },
      select: { id: true },
    }),
    prisma.conversation.findMany({ where: { id: { in: ids("community") }, isChannel: true, participants: { some: { userId: me, role: { in: ["owner", "admin"] } } } }, select: { id: true } }),
  ]);
  const ok = new Set([...v.map((x) => `video:${x.id}`), ...c.map((x) => `collection:${x.id}`), ...p.map((x) => `project:${x.id}`), ...g.map((x) => `community:${x.id}`)]);
  return items.filter((i) => !ok.has(`${i.kind}:${i.id}`));
}

async function options(me: string) {
  const [videos, collections, projects, communities] = await Promise.all([
    prisma.video.findMany({
      where: { userId: me, status: "published", privacy: { not: "onlyMe" } },
      orderBy: { createdAt: "desc" },
      take: 60,
      select: { id: true, caption: true, thumbnailUrl: true },
    }),
    prisma.collection.findMany({ where: { userId: me }, orderBy: { createdAt: "desc" }, select: { id: true, name: true, _count: { select: { items: true } } } }),
    prisma.coProject.findMany({
      where: { status: "published", OR: [{ ownerId: me }, { members: { some: { userId: me, status: "active" } } }] },
      orderBy: { updatedAt: "desc" },
      take: 30,
      select: { id: true, title: true },
    }),
    prisma.conversation.findMany({
      where: { isChannel: true, participants: { some: { userId: me, role: { in: ["owner", "admin"] } } } },
      select: { id: true, name: true, _count: { select: { participants: true } } },
    }),
  ]);
  return [
    ...videos.map((x) => ({ kind: "video", id: x.id, title: clip(x.caption || "Video", 60), imageUrl: x.thumbnailUrl || null })),
    ...collections.map((x) => ({ kind: "collection", id: x.id, title: x.name, subtitle: `${x._count.items} saved`, imageUrl: null })),
    ...projects.map((x) => ({ kind: "project", id: x.id, title: x.title, imageUrl: null })),
    ...communities.map((x) => ({ kind: "community", id: x.id, title: x.name || "Community", subtitle: `${x._count.participants} members`, imageUrl: null })),
  ];
}

async function mine(me: string, method: string, body: unknown): Promise<Reply> {
  if (method === "GET") {
    const m = await prisma.mirror.findUnique({ where: { userId: me } });
    return ok({
      settings: {
        enabled: m?.enabled ?? true,
        template: m?.template ?? "gallery",
        theme: m?.theme ?? "violet",
        title: m?.title ?? null,
        welcome: m?.welcome ?? null,
        items: parseItems(m?.items),
      },
      options: await options(me),
      stats: { visits: m?.visits ?? 0, taps: m?.taps ?? 0 },
      templates: TEMPLATES,
      themes: THEMES,
    });
  }
  if (method !== "PUT") return fail("Not found", 404);
  const p = saveSchema.safeParse(body);
  if (!p.success) return fail(p.error.issues[0]?.message ?? "Check your space's settings.", 400);
  const b = p.data;
  const items = parseItems(b.items);
  const bad = await allowedItems(me, items);
  if (bad.length) return fail("Some of those can't go in your space: only your own published videos, your collections, published Create together projects you're in, and communities you run.", 400);
  for (const t of [b.title, b.welcome]) {
    if (t && (await moderateText(t)).verdict !== "allow") return fail("That goes against our Community Guidelines.", 422);
  }
  const data = { enabled: b.enabled, template: b.template, theme: b.theme, title: b.title || null, welcome: b.welcome || null, items };
  await prisma.mirror.upsert({ where: { userId: me }, create: { userId: me, ...data }, update: data });
  return mine(me, "GET", null);
}

async function collection(me: string, username: string, id: string): Promise<Reply> {
  const owner = await prisma.user.findUnique({ where: { username: username.toLowerCase() }, select: userSelect });
  if (!owner) return fail("Not found", 404);
  const a = await access(me, owner);
  if (!a.ok) return fail(a.error, a.status);
  const m = await prisma.mirror.findUnique({ where: { userId: owner.id } });
  const isOwner = owner.id === me;
  // A collection is private unless its creator put it in their space.
  const shown = parseItems(m?.items).some((i) => i.kind === "collection" && i.id === id);
  if (!isOwner && (!m?.enabled || !shown)) return fail("Not found", 404);
  const c = await prisma.collection.findFirst({ where: { id, userId: owner.id }, select: { name: true } });
  if (!c) return fail("Not found", 404);
  const rows = await prisma.collectionItem.findMany({
    where: { collectionId: id, video: { status: "published", privacy: isOwner ? undefined : a.follows ? { in: ["everyone", "followers"] } : "everyone" } },
    orderBy: { createdAt: "desc" },
    take: 60,
    select: { video: { select: videoSelect } },
  });
  return ok({ collection: { id, name: c.name, videos: rows.map((r) => ({ id: r.video.id, caption: r.video.caption, thumbnailUrl: r.video.thumbnailUrl })) } });
}

async function count(me: string, username: string, what: "visit" | "tap", body: unknown): Promise<Reply> {
  const owner = await prisma.user.findUnique({ where: { username: username.toLowerCase() }, select: userSelect });
  if (!owner) return fail("Not found", 404);
  const a = await access(me, owner);
  if (!a.ok) return fail(a.error, a.status);
  if (owner.id === me) return ok({ counted: false });
  if (what === "visit") {
    const first = await prisma.mirrorVisit
      .create({ data: { ownerId: owner.id, viewerId: me, day: today() } })
      .then(() => true)
      .catch(() => false);
    if (first) await prisma.mirror.upsert({ where: { userId: owner.id }, create: { userId: owner.id, visits: 1 }, update: { visits: { increment: 1 } } });
    return ok({ counted: first });
  }
  const p = z.object({ kind: z.enum(ITEM_KINDS), id: z.string().min(1).max(40) }).safeParse(body);
  if (!p.success) return fail("Say what was opened.", 400);
  await prisma.mirror.upsert({ where: { userId: owner.id }, create: { userId: owner.id, taps: 1 }, update: { taps: { increment: 1 } } });
  return ok({ counted: true });
}

export async function mirror(method: string, path: string[], viewer: Viewer, body: unknown): Promise<Reply> {
  if (!viewer) return fail("Sign in to visit FLIQ MIRROR spaces.", 401);
  const me = viewer.id;
  const [a, b, c, d] = path;
  if (a === "me" && !b) return mine(me, method, body);
  if (a === "u" && b) {
    if (!c && method === "GET") return space(me, b);
    if ((c === "visit" || c === "tap") && !d && method === "POST") return count(me, b, c, body);
    if (c === "collections" && d && method === "GET") return collection(me, b, d);
  }
  return fail("Not found", 404);
}
