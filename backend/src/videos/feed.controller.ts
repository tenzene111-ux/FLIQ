import { Controller, Get, Req } from '@nestjs/common';
import type { Request } from 'express';
import { prisma } from '../prisma/client.js';
import { familyRules } from '../core/family.js';
import { currentUser } from '../auth/session.js';
import { queryParam } from '../common/http.js';
import { videoInclude, serializeVideo } from '../core/serialize.js';
import { getFollowingIdSet } from '../core/social.js';
import { getNegativeSignal, matchesKeywordFilter } from '../core/ranking.js';
import { getTasteProfile, scoreCandidate, pickPage, type Candidate } from '../core/recommend.js';

// Port of the website's GET /api/videos/feed (src/app/api/videos/feed/route.ts).
// Differences: none in the response. Re-checking videos still being encoded by
// Cloudflare stays on the website (its webhook and feed keep doing it).

const PAGE_SIZE = 6;
const CANDIDATE_POOL_SIZE = 300;

@Controller('videos')
export class FeedController {
  @Get('feed')
  async feed(@Req() req: Request) {
    const requestedTab = queryParam(req, 'tab');
    const tab = requestedTab === 'following' || requestedTab === 'friends' ? requestedTab : 'foryou';
    const offset = Math.max(0, parseInt(queryParam(req, 'offset') || '0', 10) || 0);

    const viewer = await currentUser(req);
    const [followingIds, blockedRows, mutedRows] = await Promise.all([
      getFollowingIdSet(viewer?.id),
      viewer ? prisma.blockedUser.findMany({ where: { blockerId: viewer.id }, select: { blockedId: true } }) : [],
      viewer ? prisma.mutedUser.findMany({ where: { userId: viewer.id }, select: { mutedId: true } }) : [],
    ]);
    const excludedAuthorIds = [...blockedRows.map((b) => b.blockedId), ...mutedRows.map((m) => m.mutedId)];

    if (tab === 'following' || tab === 'friends') {
      if (!viewer || followingIds.size === 0) {
        return { videos: [], nextOffset: null, empty: true };
      }
      let authorIds = [...followingIds].filter((id) => !excludedAuthorIds.includes(id));
      if (tab === 'friends') {
        // Friends = people you follow who follow you back.
        const back = await prisma.follow.findMany({
          where: { followingId: viewer.id, followerId: { in: authorIds } },
          select: { followerId: true },
        });
        authorIds = back.map((f) => f.followerId);
        if (authorIds.length === 0) return { videos: [], nextOffset: null, empty: true };
      }
      const videos = await prisma.video.findMany({
        where: { userId: { in: authorIds }, status: 'published' },
        include: videoInclude(viewer?.id),
        orderBy: { createdAt: 'desc' },
        skip: offset,
        take: PAGE_SIZE,
      });
      const serialized = videos.map((v) => serializeVideo(v, followingIds));
      return { videos: serialized, nextOffset: videos.length === PAGE_SIZE ? offset + PAGE_SIZE : null };
    }

    const exclude = new Set((queryParam(req, 'exclude') || '').split(',').filter(Boolean).slice(0, 300));

    const [negative, profile, settings, family] = await Promise.all([
      viewer
        ? getNegativeSignal(viewer.id)
        : { videoIds: new Set<string>(), hashtagPenalty: new Map<string, number>(), creatorPenalty: new Map<string, number>() },
      viewer ? getTasteProfile(viewer.id) : null,
      viewer ? prisma.userSettings.findUnique({ where: { userId: viewer.id }, select: { keywordFilters: true } }) : null,
      viewer ? familyRules(viewer.id) : null,
    ]);

    // Your own videos stay on your profile, like people you blocked or muted
    // stay out: For You is for finding others.
    const notFrom = viewer ? [...excludedAuthorIds, viewer.id] : [];
    const baseWhere = {
      status: 'published',
      privacy: 'everyone',
      ...(notFrom.length ? { userId: { notIn: notFrom } } : {}),
      id: { notIn: [...negative.videoIds, ...exclude] },
    };
    const candidateSelect = {
      id: true,
      userId: true,
      soundId: true,
      caption: true,
      createdAt: true,
      analytics: { select: { views: true, likes: true, comments: true, shares: true, saves: true, completionRate: true } },
      hashtags: { select: { hashtag: { select: { tag: true } } } },
      _count: { select: { likes: true, comments: true, shares: true, saves: true } },
    } as const;
    const [newest, popular, followed] = await Promise.all([
      prisma.video.findMany({ where: baseWhere, select: candidateSelect, orderBy: { createdAt: 'desc' }, take: CANDIDATE_POOL_SIZE }),
      prisma.video.findMany({
        where: { ...baseWhere, createdAt: { gte: new Date(Date.now() - 30 * 86_400_000) } },
        select: candidateSelect,
        orderBy: { analytics: { views: 'desc' } },
        take: 150,
      }),
      followingIds.size
        ? prisma.video.findMany({
            where: { ...baseWhere, userId: { in: [...followingIds].filter((id) => !excludedAuthorIds.includes(id)) } },
            select: candidateSelect,
            orderBy: { createdAt: 'desc' },
            take: 60,
          })
        : [],
    ]);
    const unique = new Map([...newest, ...popular, ...followed].map((v) => [v.id, v]));

    if (unique.size === 0) return { videos: [], nextOffset: null, empty: offset === 0 };

    let interests: string[] = [];
    try {
      interests = viewer ? JSON.parse(viewer.interests || '[]') : [];
    } catch {
      interests = [];
    }

    let keywordFilters: string[] = [];
    try {
      keywordFilters = JSON.parse(settings?.keywordFilters || '[]');
    } catch {
      keywordFilters = [];
    }
    if (family) keywordFilters = [...keywordFilters, ...family.words];

    const jitterSeed = `${viewer?.id ?? 'anon'}-${new Date().toISOString().slice(0, 13)}-${offset}`;
    function hashJitter(id: string) {
      let h = 0;
      const s = jitterSeed + id;
      for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) & 0xffffffff;
      return (Math.abs(h) % 1000) / 1000;
    }

    const ctx = { profile, interests, followingIds, negative, jitter: hashJitter };
    const scored = [...unique.values()]
      .filter((v) => !matchesKeywordFilter(v.caption, v.hashtags.map((h) => h.hashtag.tag), keywordFilters))
      .map((v) => {
        const a = v.analytics;
        const c: Candidate = {
          id: v.id,
          userId: v.userId,
          soundId: v.soundId,
          createdAt: v.createdAt,
          tags: v.hashtags.map((h) => h.hashtag.tag),
          views: a?.views ?? 0,
          likes: (a?.likes ?? 0) + v._count.likes,
          comments: (a?.comments ?? 0) + v._count.comments,
          shares: (a?.shares ?? 0) + v._count.shares,
          saves: (a?.saves ?? 0) + v._count.saves,
          completionRate: a && a.views > 0 ? a.completionRate : null,
        };
        return { c, score: scoreCandidate(c, ctx) };
      });

    if (scored.length === 0) return { videos: [], nextOffset: null, empty: offset === 0 };

    const pageIds = pickPage(scored, PAGE_SIZE, profile?.seen ?? new Map()).map((c) => c.id);

    const promotion = await prisma.promotion.findFirst({
      where: {
        status: 'active',
        video: baseWhere,
        ...(profile?.seen.size ? { videoId: { notIn: [...profile.seen.keys()] } } : {}),
      },
      orderBy: { deliveredViews: 'asc' },
      select: { videoId: true },
    });
    if (promotion && !pageIds.includes(promotion.videoId)) pageIds.splice(Math.min(2, pageIds.length), 0, promotion.videoId);
    const full = await prisma.video.findMany({ where: { id: { in: pageIds } }, include: videoInclude(viewer?.id) });
    const byId = new Map(full.map((v) => [v.id, v]));
    const page = pageIds.flatMap((id) => {
      const v = byId.get(id);
      return v ? [{ ...serializeVideo(v, followingIds), promoted: id === promotion?.videoId }] : [];
    });

    return { videos: page, nextOffset: page.length ? offset + page.length : null };
  }
}
