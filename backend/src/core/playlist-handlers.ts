import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { blockedMessage, moderateText } from "./moderation.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief, serializeVideo, videoInclude } from "./serialize.js";
import { getFollowingIdSet } from "./social.js";

// Creators' playlists (/api/playlists/...), like TikTok's: a creator groups
// their own videos in order, the playlists show on their profile, and a video
// in one links to it. Shared by the website and the AWS API.
//   GET    /playlists/u/:username     the playlists on a profile
//   POST   /playlists                 { name, videoIds? } makes one
//   GET    /playlists/:id             a playlist and its videos, in order
//   PATCH  /playlists/:id             { name?, videoIds? } renames it / sets its videos and their order
//   DELETE /playlists/:id             the videos themselves stay
//   POST   /playlists/video/:videoId  { playlistId | null } moves a video in or out

export const MAX_PLAYLISTS = 100;
export const MAX_PLAYLIST_VIDEOS = 200;

const name = z.string().trim().min(1).max(30);
const videoIds = z.array(z.string().max(40)).max(MAX_PLAYLIST_VIDEOS);
const createSchema = z.object({ name, videoIds: videoIds.optional() });
const updateSchema = z.object({ name: name.optional(), videoIds: videoIds.optional() });
const moveSchema = z.object({ playlistId: z.string().nullable() });

export function playlistRateLimit(method: string, userId: string) {
  return method === "GET" ? null : { bucket: `playlists:${userId}`, limit: 60, windowMs: 60_000 };
}

/** Which of a creator's videos this viewer may see. */
function visible(isOwner: boolean, follows: boolean) {
  return { status: "published", ...(isOwner ? {} : { privacy: follows ? { in: ["everyone", "followers"] } : "everyone" }) };
}

/** Whether [me] may see [owner]'s playlists at all, and as what. */
async function access(me: string | null, owner: { id: string; isPrivate: boolean; status: string }) {
  if (owner.id === me) return { isOwner: true, follows: true };
  if (owner.status !== "active") return null;
  const [block, follow] = me
    ? await Promise.all([
        prisma.blockedUser.findFirst({
          where: { OR: [{ blockerId: me, blockedId: owner.id }, { blockerId: owner.id, blockedId: me }] },
          select: { id: true },
        }),
        prisma.follow.findUnique({
          where: { followerId_followingId: { followerId: me, followingId: owner.id } },
          select: { status: true },
        }),
      ])
    : [null, null];
  const follows = follow?.status === "accepted";
  if (block || (owner.isPrivate && !follows)) return null;
  return { isOwner: false, follows };
}

/** Puts exactly these videos in a playlist, in this order (taking them out of any other). */
async function setVideos(playlistId: string, ownerId: string, wanted: string[]): Promise<string | null> {
  const ids = [...new Set(wanted)];
  const mine = await prisma.video.count({ where: { id: { in: ids }, userId: ownerId, status: "published" } });
  if (mine !== ids.length) return "You can only add your own posted videos";
  await prisma.$transaction([
    prisma.playlistItem.deleteMany({ where: { OR: [{ playlistId }, { videoId: { in: ids } }] } }),
    prisma.playlistItem.createMany({ data: ids.map((videoId, position) => ({ playlistId, videoId, position })) }),
    prisma.playlist.update({ where: { id: playlistId }, data: { updatedAt: new Date() } }),
  ]);
  return null;
}

async function nameProblem(text: string) {
  const verdict = await moderateText(text);
  return verdict.verdict === "block" ? blockedMessage(verdict) : null;
}

async function briefs(where: { id: string } | { userId: string }, isOwner: boolean, follows: boolean) {
  const inside = { video: visible(isOwner, follows) };
  const rows = await prisma.playlist.findMany({
    where,
    orderBy: { createdAt: "desc" },
    take: MAX_PLAYLISTS,
    select: {
      id: true,
      name: true,
      _count: { select: { items: { where: inside } } },
      items: { where: inside, orderBy: { position: "asc" }, take: 1, select: { video: { select: { thumbnailUrl: true } } } },
    },
  });
  return rows.map((p) => ({ id: p.id, name: p.name, videoCount: p._count.items, coverUrl: p.items[0]?.video.thumbnailUrl || null }));
}

export async function playlists(method: string, path: string[], me: string | null, body: unknown): Promise<Reply> {
  if (method === "GET" && path.length === 2 && path[0] === "u") {
    const owner = await prisma.user.findUnique({
      where: { username: path[1].toLowerCase() },
      select: { id: true, isPrivate: true, status: true },
    });
    if (!owner) return fail("User not found", 404);
    const can = await access(me, owner);
    if (!can) return ok({ playlists: [] });
    const list = await briefs({ userId: owner.id }, can.isOwner, can.follows);
    // Visitors don't see a playlist with nothing in it for them.
    return ok({ playlists: can.isOwner ? list : list.filter((p) => p.videoCount > 0) });
  }

  if (method === "GET" && path.length === 1) {
    const p = await prisma.playlist.findUnique({
      where: { id: path[0] },
      select: { id: true, userId: true, user: { select: { ...publicUserSelect, status: true } } },
    });
    const can = p ? await access(me, p.user) : null;
    if (!p || !can) return fail("This playlist isn't available", 404);
    const [[brief], items, followingIds] = await Promise.all([
      briefs({ id: p.id }, can.isOwner, can.follows),
      prisma.playlistItem.findMany({
        where: { playlistId: p.id, video: visible(can.isOwner, can.follows) },
        orderBy: { position: "asc" },
        include: { video: { include: videoInclude(me) } },
      }),
      getFollowingIdSet(me),
    ]);
    if (!brief) return fail("This playlist isn't available", 404);
    return ok({
      playlist: { ...brief, user: serializeUserBrief(p.user), isOwn: can.isOwner },
      videos: items.map((i) => serializeVideo(i.video, followingIds)),
    });
  }

  if (!me) return fail("You need to sign in to do that", 401);

  if (method === "POST" && path.length === 0) {
    const parsed = createSchema.safeParse(body);
    if (!parsed.success) return fail("Give the playlist a name (up to 30 letters)", 422);
    if ((await prisma.playlist.count({ where: { userId: me } })) >= MAX_PLAYLISTS) {
      return fail(`You can have up to ${MAX_PLAYLISTS} playlists`, 422);
    }
    const bad = await nameProblem(parsed.data.name);
    if (bad) return fail(bad, 422);
    const made = await prisma.playlist.create({ data: { userId: me, name: parsed.data.name }, select: { id: true } });
    if (parsed.data.videoIds?.length) {
      const problem = await setVideos(made.id, me, parsed.data.videoIds);
      if (problem) {
        await prisma.playlist.delete({ where: { id: made.id } });
        return fail(problem, 422);
      }
    }
    const [brief] = await briefs({ id: made.id }, true, true);
    return ok({ playlist: brief }, 201);
  }

  if (method === "POST" && path.length === 2 && path[0] === "video") {
    const parsed = moveSchema.safeParse(body);
    if (!parsed.success) return fail("Pick a playlist", 422);
    const video = await prisma.video.findFirst({ where: { id: path[1], userId: me, status: "published" }, select: { id: true } });
    if (!video) return fail("Video not found", 404);
    const { playlistId } = parsed.data;
    if (playlistId === null) {
      await prisma.playlistItem.deleteMany({ where: { videoId: video.id } });
      return ok({ playlist: null });
    }
    const target = await prisma.playlist.findFirst({
      where: { id: playlistId, userId: me },
      select: { id: true, name: true, items: { orderBy: { position: "desc" }, select: { videoId: true, position: true } } },
    });
    if (!target) return fail("Playlist not found", 404);
    if (!target.items.some((i) => i.videoId === video.id)) {
      if (target.items.length >= MAX_PLAYLIST_VIDEOS) return fail(`A playlist can hold ${MAX_PLAYLIST_VIDEOS} videos`, 422);
      const position = (target.items[0]?.position ?? -1) + 1;
      await prisma.playlistItem.upsert({
        where: { videoId: video.id },
        create: { videoId: video.id, playlistId, position },
        update: { playlistId, position },
      });
    }
    return ok({ playlist: { id: target.id, name: target.name } });
  }

  if (path.length === 1 && (method === "PATCH" || method === "DELETE")) {
    const mine = await prisma.playlist.findFirst({ where: { id: path[0], userId: me }, select: { id: true } });
    if (!mine) return fail("Playlist not found", 404);
    if (method === "DELETE") {
      await prisma.playlist.delete({ where: { id: mine.id } });
      return ok({ ok: true });
    }
    const parsed = updateSchema.safeParse(body);
    if (!parsed.success) return fail("Give the playlist a name (up to 30 letters)", 422);
    if (parsed.data.name) {
      const bad = await nameProblem(parsed.data.name);
      if (bad) return fail(bad, 422);
    }
    if (parsed.data.videoIds) {
      const problem = await setVideos(mine.id, me, parsed.data.videoIds);
      if (problem) return fail(problem, 422);
    }
    if (parsed.data.name) await prisma.playlist.update({ where: { id: mine.id }, data: { name: parsed.data.name } });
    const [brief] = await briefs({ id: mine.id }, true, true);
    return ok({ playlist: brief });
  }

  return fail("Not found", 404);
}
