import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import { MAX_CHATS, SOURCES, TOGGLE_SOURCES, type MemoryHit, type Source, type Understood, aiOn, allowedSources, indexUser, searchMemory, settingsOf, understand } from "./memory.js";

// FLIQ MEMORY request handlers (/api/memory/...), shared by the website's route
// and the AWS API's controller. Everything here is about the signed-in
// person's own memory: nobody can search, list or change anyone else's.
//
//   GET    /memory              settings, counts, whether AI search is on
//   PATCH  /memory/settings     { enabled?, paused?, sources?, chatIds? }
//   GET    /memory/chats        your chats, and which ones you allowed
//   GET    /memory/export       everything in your memory, as data
//   POST   /memory/refresh      index new history now
//   POST   /memory/search       { q }
//   DELETE /memory/items/:id    forget one thing
//   DELETE /memory/items        forget everything (keeps the settings)

export type Viewer = { id: string; isAdmin: boolean } | null;
const SIGN_IN = () => fail("Sign in to use FLIQ MEMORY.", 401);

const settingsSchema = z.object({
  enabled: z.boolean().optional(),
  paused: z.boolean().optional(),
  sources: z.array(z.enum(SOURCES)).max(SOURCES.length).optional(),
  chatIds: z.array(z.string().min(1).max(40)).max(MAX_CHATS).optional(),
});
const searchSchema = z.object({ q: z.string().trim().max(200).default("") });

export function memoryRateLimit(method: string, path: string[], userId: string) {
  const [a] = path;
  if (method === "POST" && a === "search") return { bucket: `memory-search:${userId}`, limit: 120, windowMs: 60 * 60 * 1000 };
  if (method === "POST" && a === "refresh") return { bucket: `memory-refresh:${userId}`, limit: 12, windowMs: 60 * 60 * 1000 };
  if (method !== "GET") return { bucket: `memory-write:${userId}`, limit: 60, windowMs: 60 * 60 * 1000 };
  return null;
}

async function overview(userId: string) {
  const s = await settingsOf(userId);
  const [bySource, embedded, total] = await Promise.all([
    prisma.memoryItem.groupBy({ by: ["source"], where: { userId, forgotten: false }, _count: { _all: true } }),
    prisma.memoryItem.count({ where: { userId, forgotten: false, embedding: { not: null } } }),
    prisma.memoryItem.count({ where: { userId, forgotten: false } }),
  ]);
  return {
    enabled: s.enabled,
    paused: s.paused,
    sources: allowedSources(s.sources),
    chatIds: s.chatIds,
    lastIndexedAt: s.lastIndexedAt,
    aiSearch: aiOn(),
    counts: Object.fromEntries(SOURCES.map((src) => [src, bySource.find((b) => b.source === src)?._count._all ?? 0])),
    total,
    embedded,
  };
}

type ChatRow = {
  id: string;
  isGroup: boolean;
  isSaved: boolean;
  name: string | null;
  participants: { user: { id: string; username: string; displayName: string } }[];
};
function chatTitle(c: ChatRow, me: string) {
  if (c.isSaved) return "Saved Messages";
  if (c.isGroup) return c.name ?? "Group";
  const others = c.participants.map((p) => p.user).filter((u) => u.id !== me);
  return others.map((u) => u.displayName || u.username).join(", ") || "Chat";
}
const chatSelect = {
  id: true,
  isGroup: true,
  isSaved: true,
  name: true,
  participants: { select: { user: { select: { id: true, username: true, displayName: true } } } },
} as const;

const SOURCE_WHY: Record<string, string> = {
  liked: "You liked this",
  saved: "You saved this",
  watched: "You watched this",
  posted: "You posted this",
  comment: "You wrote this comment",
  collection: "It's in one of your collections",
};
const day = (d: Date) => d.toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric", timeZone: "UTC" });

/** Plain reasons a result came up: what you did, when, who, and what matched. */
function explain(h: MemoryHit, u: Understood, chat: string | null, personName: string | null): string[] {
  const why: string[] = [];
  if (h.source === "message") why.push(chat ? `From your chat "${chat}", which you allowed` : "From a chat you allowed");
  else why.push(...h.sources.map((s) => SOURCE_WHY[s] ?? s));
  why[0] = `${why[0]} on ${day(h.happenedAt)}`;
  if (u.when) why.push(`It's from ${u.when}`);
  if (personName && u.people.some((p) => p.id === h.personId)) {
    why.push(h.source === "message" ? `${personName} is in this chat` : `${personName} made it`);
  }
  if (h.matched.length) why.push(`It mentions ${h.matched.map((w) => `“${w}”`).join(", ")}`);
  else if (h.similarity !== null && u.text) why.push(`It's close in meaning to “${u.text}”`);
  return why;
}

/** Drops hits the person can no longer see: removed or hidden videos, blocked people, chats they left, deleted messages. */
async function visible(userId: string, hits: MemoryHit[], u: Understood, allowedChats: string[]) {
  const videoIds = [...new Set(hits.map((h) => h.videoId).filter((v): v is string => Boolean(v)))];
  const messageIds = hits.filter((h) => h.source === "message").map((h) => h.refId);
  const commentIds = hits.filter((h) => h.source === "comment").map((h) => h.refId);
  const [videos, messages, comments, blocks, follows, chats] = await Promise.all([
    prisma.video.findMany({
      where: { id: { in: videoIds } },
      select: {
        id: true,
        userId: true,
        caption: true,
        thumbnailUrl: true,
        postType: true,
        status: true,
        privacy: true,
        user: { select: publicUserSelect },
      },
    }),
    prisma.message.findMany({ where: { id: { in: messageIds } }, select: { id: true, isDeleted: true, expiresAt: true, conversationId: true } }),
    prisma.comment.findMany({ where: { id: { in: commentIds } }, select: { id: true, isDeleted: true } }),
    prisma.blockedUser.findMany({ where: { OR: [{ blockerId: userId }, { blockedId: userId }] }, select: { blockerId: true, blockedId: true } }),
    prisma.follow.findMany({ where: { followerId: userId, status: "accepted" }, select: { followingId: true } }),
    prisma.conversationParticipant.findMany({ where: { userId, conversationId: { in: allowedChats } }, select: { conversationId: true } }),
  ]);
  const chatRows = await prisma.conversation.findMany({
    where: { id: { in: [...new Set(hits.map((h) => h.conversationId).filter((c): c is string => Boolean(c)))] } },
    select: chatSelect,
  });
  const chatName = new Map(chatRows.map((c) => [c.id, chatTitle(c, userId)]));
  const blocked = new Set(blocks.map((b) => (b.blockerId === userId ? b.blockedId : b.blockerId)));
  const following = new Set(follows.map((f) => f.followingId));
  const inChats = new Set(chats.map((c) => c.conversationId));
  const videoById = new Map(videos.map((v) => [v.id, v]));
  const canSee = (id: string) => {
    const v = videoById.get(id);
    if (!v) return false;
    if (v.userId === userId) return v.status !== "removed";
    if (blocked.has(v.userId) || v.status !== "published") return false;
    return v.privacy === "everyone" || (v.privacy === "followers" && following.has(v.userId));
  };
  const msgOk = new Map(messages.map((m) => [m.id, !m.isDeleted && (!m.expiresAt || m.expiresAt > new Date()) && inChats.has(m.conversationId)]));
  const commentOk = new Map(comments.map((c) => [c.id, !c.isDeleted]));
  const people = await prisma.user.findMany({
    where: { id: { in: [...new Set(hits.map((h) => h.personId).filter((p): p is string => Boolean(p)))] } },
    select: publicUserSelect,
  });
  const personById = new Map(people.map((p) => [p.id, p]));
  const out = [];
  for (const h of hits) {
    if (h.personId && blocked.has(h.personId)) continue;
    if (h.source === "message" && !msgOk.get(h.refId)) continue;
    if (h.source === "comment" && !commentOk.get(h.refId)) continue;
    if (h.source !== "message" && h.videoId && !canSee(h.videoId)) continue;
    const v = h.videoId && canSee(h.videoId) ? videoById.get(h.videoId)! : null;
    const person = h.personId ? personById.get(h.personId) : null;
    out.push({
      id: h.id,
      source: h.source,
      sources: h.sources,
      text: h.text,
      happenedAt: h.happenedAt,
      conversationId: h.source === "message" ? h.conversationId : null,
      messageId: h.source === "message" ? h.refId : null,
      commentId: h.source === "comment" ? h.refId : null,
      video: v ? { id: v.id, caption: v.caption, thumbnailUrl: v.thumbnailUrl, postType: v.postType, user: serializeUserBrief(v.user) } : null,
      person: person ? serializeUserBrief(person) : null,
      why: explain(h, u, h.conversationId ? (chatName.get(h.conversationId) ?? null) : null, person ? person.displayName || person.username : null),
    });
  }
  return out;
}

export async function memory(method: string, path: string[], viewer: Viewer, body: unknown): Promise<Reply> {
  if (!viewer) return SIGN_IN();
  const me = viewer.id;
  const [a, b] = path;

  if (method === "GET" && (!a || a === "status")) return ok(await overview(me));

  if (method === "PATCH" && a === "settings") {
    const parsed = settingsSchema.safeParse(body);
    if (!parsed.success) return fail("Those settings don't look right.", 400);
    const before = await settingsOf(me);
    const next = parsed.data;
    const sources = allowedSources(next.sources ?? before.sources);
    let chatIds = before.chatIds;
    if (next.chatIds) {
      // Only chats you're in can be allowed.
      const mine = await prisma.conversationParticipant.findMany({
        where: { userId: me, conversationId: { in: next.chatIds } },
        select: { conversationId: true },
      });
      chatIds = [...new Set(mine.map((m) => m.conversationId))];
    }
    await prisma.memorySettings.upsert({
      where: { userId: me },
      create: { userId: me, enabled: next.enabled ?? false, paused: next.paused ?? false, sources, chatIds },
      update: { ...(next.enabled !== undefined ? { enabled: next.enabled } : {}), ...(next.paused !== undefined ? { paused: next.paused } : {}), sources, chatIds },
    });
    // Privacy: what you switch off is deleted, not just hidden.
    if (next.enabled === false) {
      await prisma.memoryItem.deleteMany({ where: { userId: me, forgotten: false } });
      await prisma.memorySettings.update({ where: { userId: me }, data: { lastIndexedAt: null, chatIds: [] } });
    } else {
      const removed = allowedSources(before.sources).filter((s) => !sources.includes(s));
      if (removed.length) await prisma.memoryItem.deleteMany({ where: { userId: me, forgotten: false, source: { in: removed } } });
      const droppedChats = before.chatIds.filter((c) => !chatIds.includes(c));
      if (droppedChats.length) {
        await prisma.memoryItem.deleteMany({ where: { userId: me, forgotten: false, source: "message", conversationId: { in: droppedChats } } });
      }
      const added = sources.filter((s) => !allowedSources(before.sources).includes(s));
      const addedChats = chatIds.filter((c) => !before.chatIds.includes(c));
      // A newly allowed source or chat is collected from the start of history on the next pass.
      if (added.length || addedChats.length) await prisma.memorySettings.update({ where: { userId: me }, data: { lastIndexedAt: null } });
    }
    return ok(await overview(me));
  }

  if (method === "POST" && a === "refresh") {
    const s = await settingsOf(me);
    if (!s.enabled) return fail("Turn on FLIQ MEMORY first.", 409);
    if (s.paused) return fail("FLIQ MEMORY is paused. Resume it first.", 409);
    const result = await indexUser(me);
    return ok({ ...result, ...(await overview(me)) });
  }

  if (method === "POST" && a === "search") {
    const parsed = searchSchema.safeParse(body ?? {});
    if (!parsed.success) return fail("Type up to 200 characters.", 400);
    const s = await settingsOf(me);
    if (!s.enabled) return fail("Turn on FLIQ MEMORY first.", 409);
    const u = await understand(me, parsed.data.q);
    if (!u.words.length && !u.sources.length && !u.people.length && !u.from && !u.to) {
      return fail("Type what you remember, like “the cooking video Pema sent me last month”.", 400);
    }
    const { mode, hits } = await searchMemory(me, u);
    const results = (await visible(me, hits, u, s.chatIds)).slice(0, 30);
    return ok({
      mode,
      understood: {
        words: u.words,
        when: u.when,
        from: u.from,
        to: u.to,
        sources: u.sources,
        people: u.people.map((p) => ({ id: p.id, username: p.username, displayName: p.displayName })),
      },
      results,
    });
  }

  if (method === "GET" && a === "chats") {
    const s = await settingsOf(me);
    const rows = await prisma.conversation.findMany({
      where: { participants: { some: { userId: me } } },
      orderBy: { updatedAt: "desc" },
      take: 100,
      select: chatSelect,
    });
    return ok({
      max: MAX_CHATS,
      chats: rows.map((c) => ({ id: c.id, title: chatTitle(c, me), isGroup: c.isGroup, allowed: s.chatIds.includes(c.id) })),
    });
  }

  if (method === "GET" && a === "export") {
    const s = await settingsOf(me);
    const items = await prisma.memoryItem.findMany({
      where: { userId: me, forgotten: false },
      orderBy: { happenedAt: "desc" },
      select: { source: true, text: true, happenedAt: true, videoId: true, conversationId: true, createdAt: true },
    });
    return ok({
      exportedAt: new Date(),
      about: "Everything in your FLIQ Memory. Only you can see this.",
      settings: { enabled: s.enabled, paused: s.paused, sources: allowedSources(s.sources), chatIds: s.chatIds },
      items: items.map((i) => ({ ...i, addedAt: i.createdAt, createdAt: undefined })),
    });
  }

  if (method === "DELETE" && a === "items" && b) {
    const item = await prisma.memoryItem.findUnique({ where: { id: b }, select: { userId: true } });
    if (!item || item.userId !== me) return fail("Not found", 404);
    await prisma.memoryItem.update({ where: { id: b }, data: { forgotten: true, text: "", embedding: null, personId: null } });
    return ok({ forgotten: true });
  }

  if (method === "DELETE" && a === "items" && !b) {
    // Forgotten markers hold no text, only which things not to add again.
    const r = await prisma.memoryItem.deleteMany({ where: { userId: me, forgotten: false } });
    await prisma.memorySettings.updateMany({ where: { userId: me }, data: { lastIndexedAt: null, paused: true } });
    return ok({ deleted: r.count, ...(await overview(me)) });
  }

  return fail("Not found", 404);
}

export type { Source };
export { TOGGLE_SOURCES };
