import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { serializeSound, serializeVideo, videoInclude } from "./serialize.js";
import { getFollowingIdSet } from "./social.js";

// The sound library request handlers, shared by the website's /api/sounds
// routes and the AWS API's sounds controller. Uploading a sound (POST
// /api/sounds) stays with the website, which stores the file.

/** How far back "Trending" looks when counting the videos made with a sound. */
export const TRENDING_DAYS = 14;

export type SoundListOptions = {
  /** Searches titles and artists. */
  q?: string;
  /** "discover" (trending first), "mine" (uploaded by the viewer), "saved" (the viewer's Favorites). */
  tab?: "discover" | "mine" | "saved";
};

/** Reads the list options from a request's query string. */
export function soundListOptions(params: URLSearchParams): SoundListOptions {
  const q = params.get("q")?.trim().slice(0, 60) || "";
  const tab = params.get("mine") === "1" ? "mine" : params.get("saved") === "1" ? "saved" : "discover";
  return { q, tab };
}

/**
 * GET /api/sounds: the sound library. Discover lists sounds used most in the
 * last [TRENDING_DAYS] days first, then the most used of all time. Each sound
 * says how many videos use it and whether the viewer saved it.
 */
export async function listSounds(viewerId: string | null, opts: SoundListOptions): Promise<Reply> {
  const q = opts.q ?? "";
  const tab = opts.tab ?? "discover";
  if (tab !== "discover" && !viewerId) return ok({ sounds: [] });

  const search = q
    ? { OR: [{ title: { contains: q, mode: "insensitive" as const } }, { artist: { contains: q, mode: "insensitive" as const } }] }
    : {};
  const include = {
    _count: { select: { videos: true } },
    ...(viewerId ? { saves: { where: { userId: viewerId }, select: { userId: true } } } : {}),
  };

  let sounds;
  if (tab === "saved") {
    const saved = await prisma.soundSave.findMany({
      where: { userId: viewerId!, sound: search },
      include: { sound: { include } },
      orderBy: { createdAt: "desc" },
      take: 100,
    });
    sounds = saved.map((s) => s.sound);
  } else if (tab === "mine") {
    sounds = await prisma.sound.findMany({
      where: { ownerId: viewerId!, isOriginal: false, ...search },
      include,
      orderBy: { createdAt: "desc" },
      take: 100,
    });
  } else {
    const since = new Date(Date.now() - TRENDING_DAYS * 24 * 60 * 60 * 1000);
    const recent = await prisma.video.groupBy({
      by: ["soundId"],
      where: { soundId: { not: null }, status: "published", createdAt: { gte: since }, ...(q ? { sound: search } : {}) },
      _count: { _all: true },
      orderBy: { _count: { soundId: "desc" } },
      take: 30,
    });
    const trendingIds = recent.map((r) => r.soundId!).filter(Boolean);
    const [trending, rest] = await Promise.all([
      trendingIds.length ? prisma.sound.findMany({ where: { id: { in: trendingIds } }, include }) : Promise.resolve([]),
      prisma.sound.findMany({
        where: { id: { notIn: trendingIds }, ...search },
        include,
        orderBy: { videos: { _count: "desc" } },
        take: 100 - trendingIds.length,
      }),
    ]);
    const order = new Map(trendingIds.map((id, i) => [id, i]));
    trending.sort((a, b) => order.get(a.id)! - order.get(b.id)!);
    sounds = [...trending, ...rest];
    const recentIds = new Set(trendingIds);
    return ok({ sounds: sounds.map((s) => shape(s, recentIds.has(s.id))) });
  }

  return ok({ sounds: sounds.map((s) => shape(s, false)) });
}

type ListedSound = Parameters<typeof serializeSound>[0] & {
  _count: { videos: number };
  saves?: { userId: string }[];
};

function shape(s: ListedSound, trending: boolean) {
  return { ...serializeSound(s), videoCount: s._count.videos, isSaved: (s.saves?.length ?? 0) > 0, trending };
}

/** GET /api/sounds/:id: a sound's page, with the newest videos made with it. */
export async function getSound(viewerId: string | null, soundId: string): Promise<Reply> {
  const sound = await prisma.sound.findUnique({
    where: { id: soundId },
    include: {
      owner: { select: { username: true, displayName: true } },
      _count: { select: { videos: true } },
      ...(viewerId ? { saves: { where: { userId: viewerId }, select: { userId: true } } } : {}),
    },
  });
  if (!sound) return fail("Sound not found", 404);

  const followingIds = await getFollowingIdSet(viewerId ?? undefined);
  const videos = await prisma.video.findMany({
    where: { soundId: sound.id, status: "published" },
    include: videoInclude(viewerId ?? undefined),
    orderBy: { createdAt: "desc" },
    take: 60,
  });

  return ok({
    sound: {
      ...serializeSound(sound),
      videoCount: sound._count.videos,
      owner: sound.owner,
      isSaved: ((sound as { saves?: unknown[] }).saves?.length ?? 0) > 0,
    },
    videos: videos.map((v) => serializeVideo(v, followingIds)),
  });
}

/** POST /api/sounds/:id/save adds the sound to the viewer's Favorites; DELETE takes it off. */
export async function setSoundSaved(userId: string, soundId: string, saved: boolean): Promise<Reply> {
  const sound = await prisma.sound.findUnique({ where: { id: soundId }, select: { id: true } });
  if (!sound) return fail("Sound not found", 404);
  if (saved) {
    await prisma.soundSave.upsert({
      where: { userId_soundId: { userId, soundId } },
      create: { userId, soundId },
      update: {},
    });
  } else {
    await prisma.soundSave.deleteMany({ where: { userId, soundId } });
  }
  return ok({ isSaved: saved });
}
