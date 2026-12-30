import { prisma } from "../prisma/client.js";

/**
 * For You recommendations.
 *
 * Learns from what each viewer actually does, the way TikTok's feed does:
 * how much of each video they watched (rewatches count most, quick swipes
 * count against), likes, saves, shares, comments and follows. Those signals
 * build a per-viewer taste profile over hashtags, creators and sounds that
 * fades over ~2 weeks, so the feed follows changing tastes. Candidates are
 * then scored on taste match + video quality + freshness, already-seen
 * videos sink, and the page is diversified so one creator or topic doesn't
 * take over. Every 4th slot explores new, little-seen videos so new creators
 * get a chance and the viewer discovers new interests.
 */

const HALF_LIFE_DAYS = 14;
const DAY_MS = 86_400_000;

export type TasteProfile = {
  tags: Map<string, number>;
  creators: Map<string, number>;
  sounds: Map<string, number>;
  /** videoId → how strongly it was already consumed (1 = seen, more = watched fully / rewatched) */
  seen: Map<string, number>;
  hasHistory: boolean;
};

const videoFacets = { userId: true, soundId: true, duration: true, hashtags: { select: { hashtag: { select: { tag: true } } } } } as const;

function decay(at: Date) {
  return Math.pow(0.5, (Date.now() - at.getTime()) / DAY_MS / HALF_LIFE_DAYS);
}

/** How a single watch should count: rewatched > finished > half > skipped. */
export function watchSignal(watchSeconds: number, duration: number, completed: boolean) {
  const ratio = duration > 0 ? watchSeconds / duration : 0;
  if (ratio >= 1.5) return 2.5; // watched it again
  if (completed || ratio >= 0.9) return 1.5;
  if (ratio >= 0.5) return 0.6;
  if (watchSeconds < 2 || ratio < 0.15) return -1; // swiped away
  return 0.1;
}

export async function getTasteProfile(userId: string): Promise<TasteProfile> {
  const since = new Date(Date.now() - 60 * DAY_MS);
  const recent = { where: { userId, createdAt: { gte: since } }, orderBy: { createdAt: "desc" as const }, take: 150 };
  const [views, likes, saves, shares, comments, follows] = await Promise.all([
    prisma.videoView.findMany({ ...recent, take: 400, select: { videoId: true, watchSeconds: true, completed: true, createdAt: true, video: { select: videoFacets } } }),
    prisma.like.findMany({ ...recent, select: { createdAt: true, video: { select: videoFacets } } }),
    prisma.save.findMany({ ...recent, select: { createdAt: true, video: { select: videoFacets } } }),
    prisma.share.findMany({ ...recent, select: { createdAt: true, video: { select: videoFacets } } }),
    prisma.comment.findMany({ ...recent, select: { createdAt: true, video: { select: videoFacets } } }),
    prisma.follow.findMany({ where: { followerId: userId, status: "accepted" }, select: { followingId: true, createdAt: true }, take: 500 }),
  ]);

  const tags = new Map<string, number>();
  const creators = new Map<string, number>();
  const sounds = new Map<string, number>();
  const seen = new Map<string, number>();
  const bump = (m: Map<string, number>, k: string | null | undefined, w: number) => {
    if (k) m.set(k, (m.get(k) ?? 0) + w);
  };
  type Facets = { userId: string; soundId: string | null; hashtags: { hashtag: { tag: string } }[] };
  const add = (v: Facets | null, w: number) => {
    if (!v) return;
    for (const h of v.hashtags) bump(tags, h.hashtag.tag, w);
    bump(creators, v.userId, w * 1.2);
    bump(sounds, v.soundId, w * 0.6);
  };

  for (const v of views) {
    add(v.video, watchSignal(v.watchSeconds, v.video.duration, v.completed) * decay(v.createdAt));
    const strength = v.completed ? 2 : 1;
    seen.set(v.videoId, Math.max(seen.get(v.videoId) ?? 0, strength));
  }
  for (const l of likes) add(l.video, 3 * decay(l.createdAt));
  for (const s of saves) add(s.video, 4 * decay(s.createdAt));
  for (const s of shares) add(s.video, 5 * decay(s.createdAt));
  for (const c of comments) add(c.video, 2 * decay(c.createdAt));
  for (const f of follows) bump(creators, f.followingId, 4 * Math.max(0.3, decay(f.createdAt)));

  return { tags, creators, sounds, seen, hasHistory: views.length + likes.length > 0 };
}

/** Squash so one hugely-watched tag can't drown everything else (keeps sign). */
function squash(x: number) {
  return Math.sign(x) * Math.log1p(Math.abs(x));
}

export type Candidate = {
  id: string;
  userId: string;
  soundId: string | null;
  createdAt: Date;
  tags: string[];
  views: number;
  likes: number;
  comments: number;
  shares: number;
  saves: number;
  completionRate: number | null;
};

/**
 * Quality independent of size: a smoothed engagement rate (so 50 likes on
 * 100 views beats 500 likes on 100k views) blended with completion rate.
 */
export function qualityScore(c: Candidate) {
  const PRIOR_VIEWS = 50;
  const PRIOR_RATE = 0.06;
  const weighted = c.likes + c.comments * 2 + c.shares * 3 + c.saves * 2;
  const rate = (weighted + PRIOR_RATE * PRIOR_VIEWS) / (c.views + PRIOR_VIEWS);
  const completion = c.completionRate ?? 0.4;
  const completionSmoothed = (completion * c.views + 0.4 * 20) / (c.views + 20);
  return Math.min(rate / 0.12, 2.5) + completionSmoothed * 1.5;
}

export type ScoreContext = {
  profile: TasteProfile | null;
  interests: string[];
  followingIds: Set<string>;
  negative: { hashtagPenalty: Map<string, number>; creatorPenalty: Map<string, number> };
  jitter: (id: string) => number;
};

export function scoreCandidate(c: Candidate, ctx: ScoreContext) {
  const ageHours = (Date.now() - c.createdAt.getTime()) / 3_600_000;
  const freshness = 1.5 * Math.exp(-ageHours / 48) + 0.4 * Math.exp(-ageHours / (24 * 14));
  const quality = qualityScore(c);

  let taste = 0;
  const p = ctx.profile;
  if (p) {
    const tagSum = c.tags.reduce((s, t) => s + (p.tags.get(t) ?? 0), 0);
    taste += squash(tagSum) * 0.9;
    taste += squash(p.creators.get(c.userId) ?? 0) * 1.1;
    if (c.soundId) taste += squash(p.sounds.get(c.soundId) ?? 0) * 0.4;
  }
  if (c.tags.some((t) => ctx.interests.includes(t))) taste += p?.hasHistory ? 0.4 : 1.2; // onboarding picks matter most before there's history
  if (ctx.followingIds.has(c.userId)) taste += 0.8;

  const negative =
    (ctx.negative.creatorPenalty.get(c.userId) ?? 0) * 2 +
    c.tags.reduce((s, t) => s + (ctx.negative.hashtagPenalty.get(t) ?? 0), 0) * 0.6;
  const seenPenalty = (p?.seen.get(c.id) ?? 0) * 3;

  return taste + quality + freshness + ctx.jitter(c.id) * 0.6 - negative - seenPenalty;
}

/** Fresh, little-seen videos that deserve a test audience. */
export function isExploration(c: Candidate) {
  const ageHours = (Date.now() - c.createdAt.getTime()) / 3_600_000;
  return c.views < 200 && ageHours < 24 * 7;
}

/**
 * Builds one page greedily: each pick lowers the score of remaining videos
 * by the same creator or on the same topics, so a page mixes things up
 * (TikTok-style), and every 4th slot goes to an exploration video when one
 * is available.
 */
export function pickPage(scored: { c: Candidate; score: number }[], size: number, seen: Map<string, number>) {
  const pool = scored.map((s) => ({ ...s }));
  const page: Candidate[] = [];
  const creatorCount = new Map<string, number>();
  const tagCount = new Map<string, number>();

  while (page.length < size && pool.length) {
    const wantExplore = page.length % 4 === 3;
    const adjusted = (s: { c: Candidate; score: number }) =>
      s.score -
      (creatorCount.get(s.c.userId) ?? 0) * 2.5 -
      s.c.tags.reduce((sum, t) => sum + (tagCount.get(t) ?? 0), 0) * 0.35;

    let bestIdx = -1;
    let best = -Infinity;
    for (let i = 0; i < pool.length; i++) {
      const s = pool[i];
      if (wantExplore && (!isExploration(s.c) || seen.has(s.c.id))) continue;
      const a = adjusted(s);
      if (a > best) {
        best = a;
        bestIdx = i;
      }
    }
    if (bestIdx === -1) {
      // No exploration candidate: fall back to the best overall.
      for (let i = 0; i < pool.length; i++) {
        const a = adjusted(pool[i]);
        if (a > best) {
          best = a;
          bestIdx = i;
        }
      }
    }
    const [chosen] = pool.splice(bestIdx, 1);
    page.push(chosen.c);
    creatorCount.set(chosen.c.userId, (creatorCount.get(chosen.c.userId) ?? 0) + 1);
    for (const t of chosen.c.tags) tagCount.set(t, (tagCount.get(t) ?? 0) + 1);
  }

  // Never the same creator twice in a row.
  for (let i = 1; i < page.length; i++) {
    if (page[i].userId !== page[i - 1].userId) continue;
    const j = page.findIndex((p, k) => k > i && p.userId !== page[i].userId);
    if (j > -1) [page[i], page[j]] = [page[j], page[i]];
  }
  return page;
}
