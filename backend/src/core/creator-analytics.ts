import { prisma } from "../prisma/client.js";
import { getProfileStats } from "./social.js";

// The creator Analytics page (website and phone app). Every chart is built
// from real rows: video views, likes, comments, shares and follows, counted
// per day (UTC). Shared with the API as backend/src/core/creator-analytics.ts.

type Point = { date: string; value: number };
type DayRow = { day: Date; n: bigint | number };

export function daysForRange(range: string, from?: string | null, to?: string | null): number {
  if (range === "custom" && from && to) {
    const d = Math.round((new Date(to).getTime() - new Date(from).getTime()) / 86400000);
    return Math.max(1, Math.min(365, d));
  }
  return range === "90" ? 90 : range === "28" ? 28 : 7;
}

function dayKey(d: Date) {
  return d.toISOString().slice(0, 10);
}

/** The last `days` days, oldest first, ending today (UTC). */
function dayList(days: number) {
  const today = new Date();
  today.setUTCHours(0, 0, 0, 0);
  return Array.from({ length: days }, (_, i) => new Date(today.getTime() - (days - 1 - i) * 86_400_000));
}

function toSeries(days: Date[], rows: DayRow[][]): Point[] {
  const counts = new Map<string, number>();
  for (const list of rows) for (const r of list) counts.set(dayKey(new Date(r.day)), (counts.get(dayKey(new Date(r.day))) ?? 0) + Number(r.n));
  return days.map((d) => ({ date: dayKey(d), value: counts.get(dayKey(d)) ?? 0 }));
}

/** Per-day counts of rows on this creator's videos since `since`. */
function perDayOnVideos(table: "VideoView" | "Like" | "Comment" | "Share", userId: string, since: Date) {
  // Table names are fixed above, never user input.
  return prisma.$queryRawUnsafe<DayRow[]>(
    `SELECT date_trunc('day', t."createdAt") AS day, count(*) AS n
       FROM "${table}" t JOIN "Video" v ON v.id = t."videoId"
      WHERE v."userId" = $1 AND t."createdAt" >= $2
      GROUP BY 1`,
    userId,
    since,
  );
}

export async function creatorOverview(userId: string, range: string, from?: string | null, to?: string | null) {
  const days = dayList(daysForRange(range, from, to));
  const since = days[0];

  const [analytics, stats, videos, views, likes, comments, shares, follows, watched] = await Promise.all([
    prisma.creatorAnalytics.findUnique({ where: { userId } }),
    getProfileStats(userId),
    prisma.video.findMany({
      where: { userId, status: "published" },
      include: { analytics: true, _count: { select: { likes: true, comments: true, shares: true, saves: true } } },
      orderBy: { createdAt: "desc" },
    }),
    perDayOnVideos("VideoView", userId, since),
    perDayOnVideos("Like", userId, since),
    perDayOnVideos("Comment", userId, since),
    perDayOnVideos("Share", userId, since),
    prisma.follow.findMany({ where: { followingId: userId, status: "accepted", createdAt: { gte: since } }, select: { createdAt: true } }),
    prisma.videoView.findMany({
      where: { createdAt: { gte: since }, video: { userId } },
      select: { watchSeconds: true, completed: true, video: { select: { duration: true } } },
      take: 20_000,
      orderBy: { createdAt: "desc" },
    }),
  ]);

  const totals = {
    views: (analytics?.totalViews ?? 0) + videos.reduce((s, v) => s + (v.analytics?.views ?? 0), 0),
    watchTime: analytics?.totalWatchTime ?? 0,
    followers: stats.followers,
    likes: stats.likes,
    comments: (analytics?.totalComments ?? 0) + videos.reduce((s, v) => s + v._count.comments, 0),
    shares: (analytics?.totalShares ?? 0) + videos.reduce((s, v) => s + v._count.shares, 0),
    saves: (analytics?.totalSaves ?? 0) + videos.reduce((s, v) => s + v._count.saves, 0),
  };

  // Followers at the end of each day: today's total, minus follows that came later.
  const followTimes = follows.map((f) => f.createdAt.getTime()).sort((a, b) => a - b);
  const followers = days.map((d) => {
    const endOfDay = d.getTime() + 86_400_000;
    const later = followTimes.filter((t) => t >= endOfDay).length;
    return { date: dayKey(d), value: Math.max(0, stats.followers - later) };
  });

  // Share of views still watching at each 10% of the video.
  const retention = Array.from({ length: 10 }, (_, i) => {
    const mark = i / 10;
    const still = watched.filter((w) => w.completed || w.watchSeconds >= mark * Math.max(1, w.video.duration)).length;
    return { point: `${i * 10}%`, pct: watched.length ? Math.round((still / watched.length) * 100) : 0 };
  });

  const videoRows = videos.slice(0, 20).map((v) => ({
    id: v.id,
    caption: v.caption,
    thumbnailUrl: v.thumbnailUrl,
    createdAt: v.createdAt.toISOString(),
    views: v.analytics?.views ?? 0,
    avgWatchSeconds: v.analytics?.avgWatchSeconds ?? 0,
    completionRate: v.analytics?.completionRate ?? 0,
    likes: (v.analytics?.likes ?? 0) + v._count.likes,
    comments: (v.analytics?.comments ?? 0) + v._count.comments,
    shares: (v.analytics?.shares ?? 0) + v._count.shares,
    saves: (v.analytics?.saves ?? 0) + v._count.saves,
  }));

  return {
    totals,
    series: {
      views: toSeries(days, [views]),
      followers,
      engagement: toSeries(days, [likes, comments, shares]),
      retention,
    },
    videos: videoRows,
  };
}
