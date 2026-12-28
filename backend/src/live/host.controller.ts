import { Body, Controller, Delete, HttpCode, Param, Post, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { apiError, requireUser } from '../auth/session.js';
import { isAgoraConfigured } from '../core/agora.js';
import { clearLiveEvents, flushReactionCount, pushLiveEvent } from '../core/live-chat.js';
import { logLiveEvent } from '../core/live-events.js';
import { deleteLiveInput } from '../core/live-video.js';
import { notifyFollowersLive, notifyReminders } from '../core/notify-live.js';
import { endBattlesFor } from '../core/pk.js';

// Phase 6 part 2: ports of the website's routes for starting, ending and
// running a LIVE (guests on stage), with the same rules and answers.

const createSchema = z.object({
  title: z.string().min(1).max(100),
  category: z.string().min(1).max(40),
  description: z.string().max(300).optional(),
  commentsOn: z.boolean().default(true),
  giftsEnabled: z.boolean().default(false),
  guestsEnabled: z.boolean().default(false),
  maxGuests: z.number().int().min(1).max(8).default(3),
  scheduledFor: z.string().datetime().optional(),
  videoProvider: z.enum(['cloudflare', 'agora']).default('cloudflare'),
  roomType: z.enum(['video', 'audio']).default('video'),
});
const usernameSchema = z.object({ username: z.string().min(1) });
const acceptSchema = z.object({ accept: z.boolean() });

async function findStream(id: string) {
  const stream = await prisma.liveStream.findUnique({ where: { id } });
  if (!stream) apiError('Live stream not found', 404);
  return stream;
}

async function findUser(username: string) {
  const target = await prisma.user.findUnique({ where: { username: username.toLowerCase() } });
  if (!target) apiError('User not found', 404);
  return target;
}

@Controller('live')
export class LiveHostController {
  @Post()
  async create(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Body() body: unknown) {
    const user = await requireUser(req);
    const parsed = createSchema.safeParse(body);
    if (!parsed.success) apiError('Give your live stream a title and category', 422);
    const data = parsed.data;
    if (data.videoProvider === 'agora' && !isAgoraConfigured()) apiError("Live rooms aren't set up yet", 503);
    if (data.roomType === 'audio' && data.videoProvider !== 'agora') apiError('Audio rooms are started from the phone app', 422);

    const fields = {
      userId: user.id,
      title: data.title,
      description: data.description,
      category: data.category,
      commentsOn: data.commentsOn,
      giftsEnabled: data.giftsEnabled,
      guestsEnabled: data.guestsEnabled,
      maxGuests: data.maxGuests,
      videoProvider: data.videoProvider,
      roomType: data.roomType,
    };

    if (data.scheduledFor) {
      const when = new Date(data.scheduledFor);
      if (when.getTime() <= Date.now()) apiError('Pick a time in the future', 422);
      const scheduled = await prisma.liveStream.create({ data: { ...fields, status: 'scheduled', scheduledFor: when } });
      await logLiveEvent(scheduled.id, 'LIVE_SCHEDULED', user.id);
      res.status(201);
      return { stream: scheduled };
    }

    const existing = await prisma.liveStream.findFirst({ where: { userId: user.id, status: 'live' } });
    if (existing) {
      res.status(200);
      return { stream: existing };
    }

    const stream = await prisma.liveStream.create({ data: { ...fields, status: 'live', viewerCount: 0 } });
    await logLiveEvent(stream.id, 'LIVE_STARTED', user.id);
    notifyFollowersLive(user.id, stream.id).catch(() => {});
    res.status(201);
    return { stream };
  }

  @Post(':id/go-live')
  @HttpCode(200)
  async goLive(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can start this live', 403);
    if (stream.status !== 'scheduled') apiError('This live has already started or ended', 400);

    const updated = await prisma.liveStream.update({ where: { id: stream.id }, data: { status: 'live', startedAt: new Date(), viewerCount: 0 } });
    await logLiveEvent(stream.id, 'LIVE_STARTED', user.id);
    notifyFollowersLive(user.id, stream.id).catch(() => {});
    notifyReminders(stream.id, user.id)
      .then((count) => (count > 0 ? prisma.liveStream.update({ where: { id: stream.id }, data: { reminderCount: count } }).catch(() => {}) : undefined))
      .catch(() => {});
    return { stream: updated };
  }

  @Post(':id/end')
  @HttpCode(200)
  async end(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can end this live', 403);

    await endBattlesFor(stream.id).catch(() => {});
    await flushReactionCount(
      stream.id,
      (count: number) => prisma.liveStream.update({ where: { id: stream.id }, data: { reactionCount: { increment: count } } }),
      true,
    ).catch(() => {});

    const endedAt = new Date();
    const [updated] = await prisma.$transaction([
      prisma.liveStream.update({ where: { id: stream.id }, data: { status: 'ended', endedAt, whepUrl: null } }),
      prisma.liveParticipant.updateMany({ where: { liveStreamId: stream.id, status: 'accepted', leftAt: null }, data: { leftAt: endedAt, status: 'left' } }),
    ]);

    const [uniqueViewerRows, newFollowers] = await Promise.all([
      prisma.liveEvent.findMany({ where: { liveStreamId: stream.id, eventType: 'LIVE_VIEWER_JOINED' }, distinct: ['userId'], select: { userId: true } }),
      prisma.follow.count({ where: { followingId: user.id, status: 'accepted', createdAt: { gte: stream.startedAt, lte: endedAt } } }),
    ]);

    await logLiveEvent(stream.id, 'LIVE_ENDED', user.id);
    await clearLiveEvents(stream.id).catch(() => {}); // kept a day at most anyway
    if (stream.liveInputUid) void deleteLiveInput(stream.liveInputUid);

    const durationSec = Math.max(0, Math.round((endedAt.getTime() - stream.startedAt.getTime()) / 1000));
    return {
      ok: true,
      summary: {
        durationSec,
        peakViewerCount: updated.peakViewerCount,
        totalViewers: updated.totalViewers,
        uniqueViewers: uniqueViewerRows.filter((r) => r.userId).length,
        chatCount: updated.chatCount,
        reactionCount: updated.reactionCount,
        newFollowers,
        coinsEarned: updated.coinsEarned,
      },
    };
  }

  @Post(':id/guests/invite')
  @HttpCode(201)
  async invite(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can invite guests', 403);
    if (stream.status !== 'live') apiError("This live isn't active", 400);
    if (!stream.guestsEnabled) apiError('Guests are turned off for this live', 403);

    const parsed = usernameSchema.safeParse(body);
    if (!parsed.success) apiError('Missing username', 422);
    const target = await findUser(parsed.data.username);
    if (target.id === user.id) apiError("You're already hosting", 400);

    const blocked = await prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: user.id, blockedId: target.id }, { blockerId: target.id, blockedId: user.id }] },
    });
    if (blocked) apiError("You can't invite this user", 403);

    const activeCount = await prisma.liveParticipant.count({ where: { liveStreamId: stream.id, status: 'accepted', leftAt: null } });
    if (activeCount >= stream.maxGuests) apiError(`This live already has the maximum of ${stream.maxGuests} guests`, 422);

    const existing = await prisma.liveParticipant.findUnique({ where: { liveStreamId_userId: { liveStreamId: stream.id, userId: target.id } } });
    if (existing && (existing.status === 'invited' || existing.status === 'accepted')) {
      apiError('This user already has a pending or active invite', 409);
    }

    if (existing?.status === 'requested') {
      const participant = await prisma.liveParticipant.update({
        where: { id: existing.id },
        data: { status: 'accepted', joinedAt: new Date(), leftAt: null, mutedByHost: false },
      });
      await pushLiveEvent(stream.id, { type: 'join', userId: target.id, username: target.username, avatarUrl: target.avatarUrl, text: 'joined the stage' });
      await logLiveEvent(stream.id, 'LIVE_GUEST_JOINED', target.id);
      return { participant };
    }

    const participant = await prisma.liveParticipant.upsert({
      where: { liveStreamId_userId: { liveStreamId: stream.id, userId: target.id } },
      create: { liveStreamId: stream.id, userId: target.id, status: 'invited' },
      update: { status: 'invited', joinedAt: null, leftAt: null },
    });
    await prisma.notification.create({
      data: { recipientId: target.id, actorId: user.id, type: 'live_guest_invite', liveStreamId: stream.id },
    });
    await logLiveEvent(stream.id, 'LIVE_GUEST_INVITED', target.id);
    return { participant };
  }

  @Post(':id/guests/request')
  async request(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.status !== 'live') apiError("This live isn't active", 400);
    if (stream.userId === user.id) apiError("You're already hosting", 400);
    if (!stream.guestsEnabled) apiError("The host isn't taking guests right now", 403);

    const blocked = await prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: stream.userId, blockedId: user.id }, { blockerId: user.id, blockedId: stream.userId }] },
    });
    if (blocked) apiError("You can't join this live", 403);

    const existing = await prisma.liveParticipant.findUnique({ where: { liveStreamId_userId: { liveStreamId: stream.id, userId: user.id } } });
    if (existing?.status === 'accepted') apiError("You're already on stage", 409);
    if (existing?.status === 'requested' || existing?.status === 'invited') {
      res.status(200);
      return { participant: existing };
    }

    const participant = await prisma.liveParticipant.upsert({
      where: { liveStreamId_userId: { liveStreamId: stream.id, userId: user.id } },
      create: { liveStreamId: stream.id, userId: user.id, status: 'requested' },
      update: { status: 'requested', joinedAt: null, leftAt: null, invitedAt: new Date(), mutedByHost: false },
    });
    await pushLiveEvent(stream.id, { type: 'join', userId: user.id, username: user.username, avatarUrl: user.avatarUrl, text: 'asked to join the stage' });
    res.status(201);
    return { participant };
  }

  @Delete(':id/guests/request')
  async cancelRequest(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    await prisma.liveParticipant.updateMany({ where: { liveStreamId: id, userId: user.id, status: 'requested' }, data: { status: 'declined' } });
    return { ok: true };
  }

  @Post(':id/guests/respond')
  @HttpCode(200)
  async respond(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const invite = await prisma.liveParticipant.findUnique({ where: { liveStreamId_userId: { liveStreamId: id, userId: user.id } } });
    if (!invite || invite.status !== 'invited') apiError('No pending invite for this live', 404);

    const parsed = acceptSchema.safeParse(body);
    if (!parsed.success) apiError('Invalid response', 422);

    if (!parsed.data.accept) {
      return { participant: await prisma.liveParticipant.update({ where: { id: invite.id }, data: { status: 'declined' } }) };
    }

    const stream = await prisma.liveStream.findUnique({ where: { id } });
    if (!stream || stream.status !== 'live') apiError('This live has ended', 400);

    const activeCount = await prisma.liveParticipant.count({ where: { liveStreamId: id, status: 'accepted', leftAt: null } });
    if (activeCount >= stream.maxGuests) apiError(`This live already has the maximum of ${stream.maxGuests} guests`, 422);

    const updated = await prisma.liveParticipant.update({ where: { id: invite.id }, data: { status: 'accepted', joinedAt: new Date() } });
    await pushLiveEvent(id, { type: 'join', userId: user.id, username: user.username, avatarUrl: user.avatarUrl, text: 'joined as a guest' });
    await logLiveEvent(id, 'LIVE_GUEST_JOINED', user.id);
    return { participant: updated };
  }

  @Delete(':id/guests/:username')
  async removeGuest(@Req() req: Request, @Param('id') id: string, @Param('username') username: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    const target = await findUser(username);
    if (stream.userId !== user.id && user.id !== target.id) apiError("You can't remove this guest", 403);

    const declined = await prisma.liveParticipant.updateMany({
      where: { liveStreamId: stream.id, userId: target.id, status: { in: ['requested', 'invited'] } },
      data: { status: 'declined' },
    });
    if (declined.count > 0) return { ok: true };

    const updated = await prisma.liveParticipant.updateMany({
      where: { liveStreamId: stream.id, userId: target.id, status: 'accepted' },
      data: { status: 'left', leftAt: new Date() },
    });
    if (updated.count === 0) apiError("This user isn't an active guest", 404);
    await logLiveEvent(stream.id, 'LIVE_GUEST_LEFT', target.id);
    return { ok: true };
  }

  @Post(':id/guests/:username/mute')
  @HttpCode(200)
  async mute(@Req() req: Request, @Param('id') id: string, @Param('username') username: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can mute a guest', 403);
    const target = await findUser(username);
    const updated = await prisma.liveParticipant.updateMany({
      where: { liveStreamId: stream.id, userId: target.id, status: 'accepted' },
      data: { mutedByHost: true },
    });
    if (updated.count === 0) apiError("This user isn't an active guest", 404);
    return { mutedByHost: true };
  }

  @Delete(':id/guests/:username/mute')
  async unmute(@Req() req: Request, @Param('id') id: string, @Param('username') username: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can unmute a guest', 403);
    const target = await findUser(username);
    await prisma.liveParticipant.updateMany({
      where: { liveStreamId: stream.id, userId: target.id, status: 'accepted' },
      data: { mutedByHost: false },
    });
    return { mutedByHost: false };
  }
}
