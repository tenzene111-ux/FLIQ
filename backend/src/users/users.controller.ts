import { Body, Controller, Delete, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { apiError, currentUser, requireUser, PUBLIC_USER_SELECT } from '../auth/session.js';
import { queryParam } from '../common/http.js';
import { videoInclude, serializeVideo } from '../core/serialize.js';
import { getFollowingIdSet, getProfileStats, getFollowStatus } from '../core/social.js';
import { logLiveEvent } from '../core/live-events.js';

// Ports of the website's /api/users/[username], /videos and /follow routes.
// The website's fixed routes /api/users/me, /blocked and /suggested are not
// handled here (see src/proxy/owned-routes.ts) and keep going to the website.

const followSchema = z.object({ liveStreamId: z.string().optional() });

@Controller('users/:username')
export class UsersController {
  @Get()
  async profile(@Req() req: Request, @Param('username') username: string) {
    const target = await prisma.user.findUnique({
      where: { username: username.toLowerCase() },
      select: { ...PUBLIC_USER_SELECT, website: true },
    });
    if (!target) apiError('User not found', 404);

    const viewer = await currentUser(req);
    const [stats, followStatus, liveStream, scheduledLive] = await Promise.all([
      getProfileStats(target.id),
      getFollowStatus(viewer?.id, target.id),
      prisma.liveStream.findFirst({ where: { userId: target.id, status: 'live' }, select: { id: true } }),
      prisma.liveStream.findFirst({
        where: { userId: target.id, status: 'scheduled', scheduledFor: { gte: new Date() } },
        orderBy: { scheduledFor: 'asc' },
        select: { id: true, title: true, scheduledFor: true },
      }),
    ]);
    return {
      user: { ...target, isOwn: viewer?.id === target.id },
      stats,
      followStatus,
      liveId: liveStream?.id ?? null,
      scheduledLive,
    };
  }

  @Get('videos')
  async videos(@Req() req: Request, @Param('username') username: string) {
    const target = await prisma.user.findUnique({ where: { username: username.toLowerCase() } });
    if (!target) apiError('User not found', 404);

    const viewer = await currentUser(req);
    const isOwn = viewer?.id === target.id;
    const tab = queryParam(req, 'tab') || 'videos';
    if ((tab === 'liked' || tab === 'saved' || tab === 'drafts') && !isOwn) apiError('This list is private', 403);

    const followingIds = await getFollowingIdSet(viewer?.id);
    const isFollower = followingIds.has(target.id);
    const privacyFilter = isOwn ? {} : isFollower ? { privacy: { in: ['everyone', 'followers'] } } : { privacy: 'everyone' };

    if (tab === 'reposts') {
      const reposts = await prisma.repost.findMany({
        where: { userId: target.id, video: { status: 'published', ...privacyFilter } },
        include: { video: { include: videoInclude(viewer?.id) } },
        orderBy: { createdAt: 'desc' },
        take: 60,
      });
      return { videos: reposts.map((r) => serializeVideo(r.video, followingIds)) };
    }
    if (tab === 'liked') {
      const likes = await prisma.like.findMany({
        where: { userId: target.id, video: { status: 'published' } },
        include: { video: { include: videoInclude(viewer?.id) } },
        orderBy: { createdAt: 'desc' },
        take: 60,
      });
      return { videos: likes.map((l) => serializeVideo(l.video, followingIds)) };
    }
    if (tab === 'drafts') {
      const drafts = await prisma.video.findMany({
        where: { userId: target.id, status: 'draft' },
        include: videoInclude(viewer?.id),
        orderBy: { updatedAt: 'desc' },
        take: 60,
      });
      return { videos: drafts.map((v) => serializeVideo(v, followingIds)) };
    }
    if (tab === 'saved') {
      const saves = await prisma.save.findMany({
        where: { userId: target.id, video: { status: 'published' } },
        include: { video: { include: videoInclude(viewer?.id) } },
        orderBy: { createdAt: 'desc' },
        take: 60,
      });
      return { videos: saves.map((s) => serializeVideo(s.video, followingIds)) };
    }
    const videos = await prisma.video.findMany({
      where: { userId: target.id, status: 'published', ...privacyFilter },
      include: videoInclude(viewer?.id),
      orderBy: [{ isPinned: 'desc' }, { pinnedAt: 'desc' }, { createdAt: 'desc' }],
      take: 60,
    });
    return { videos: videos.map((v) => serializeVideo(v, followingIds)) };
  }

  @Post('follow')
  @HttpCode(200)
  async follow(@Req() req: Request, @Param('username') username: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const { liveStreamId } = followSchema.safeParse(body ?? {}).data ?? {};

    const target = await prisma.user.findUnique({ where: { username: username.toLowerCase() } });
    if (!target) apiError('User not found', 404);
    if (target.id === user.id) apiError("You can't follow yourself", 400);

    const blocked = await prisma.blockedUser.findFirst({
      where: {
        OR: [
          { blockerId: user.id, blockedId: target.id },
          { blockerId: target.id, blockedId: user.id },
        ],
      },
    });
    if (blocked) apiError("You can't follow this account", 403);

    const existing = await prisma.follow.findUnique({
      where: { followerId_followingId: { followerId: user.id, followingId: target.id } },
    });
    if (existing?.status === 'accepted') {
      return { status: 'accepted', stats: await getProfileStats(target.id) };
    }

    const status = target.isPrivate ? 'pending' : 'accepted';
    await prisma.follow.upsert({
      where: { followerId_followingId: { followerId: user.id, followingId: target.id } },
      create: { followerId: user.id, followingId: target.id, status },
      update: { status },
    });
    await prisma.notification.create({
      data: { recipientId: target.id, actorId: user.id, type: status === 'pending' ? 'follow_request' : 'follow' },
    });
    if (liveStreamId) logLiveEvent(liveStreamId, 'LIVE_FOLLOW', user.id);

    return { status, stats: await getProfileStats(target.id) };
  }

  @Delete('follow')
  async unfollow(@Req() req: Request, @Param('username') username: string) {
    const user = await requireUser(req);
    const target = await prisma.user.findUnique({ where: { username: username.toLowerCase() } });
    if (!target) apiError('User not found', 404);
    await prisma.follow
      .delete({ where: { followerId_followingId: { followerId: user.id, followingId: target.id } } })
      .catch(() => {});
    return { status: 'none', stats: await getProfileStats(target.id) };
  }
}
