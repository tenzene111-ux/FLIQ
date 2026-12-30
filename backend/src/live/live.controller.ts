import { Body, Controller, Delete, Get, HttpCode, Param, Patch, Post, Put, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { apiError, currentUser, PUBLIC_USER_SELECT, requireUser } from '../auth/session.js';
import { checkRateLimit, queryParam } from '../common/http.js';
import { getFollowStatus } from '../core/social.js';
import { getLiveRole } from '../core/live-access.js';
import { eventRoomBlock } from '../core/eventverse.js';
import {
  bumpPendingReactionCount,
  canPostMessage,
  flushReactionCount,
  getLiveEventsSince,
  getPinnedMessage,
  pushLiveEvent,
} from '../core/live-chat.js';
import { giftEventId, giftRanking, latestGiftEvents, liveGiftSummary } from '../core/live-gifts.js';
import { logLiveEvent } from '../core/live-events.js';
import { matchesKeywordFilter } from '../core/ranking.js';
import { checkPost, blockedMessage } from '../core/moderation.js';
import { agoraUid, buildRoomPass, isAgoraConfigured } from '../core/agora.js';
import { addGiftToBattle, battleView, currentBattle } from '../core/pk.js';
import { getOrCreateWallet } from '../core/wallet.js';
import { moveAll, InsufficientFundsError } from '../core/ledger.js';
import { coinsToDiamonds } from '../core/money-rules.js';
import { giftEventFields } from '../core/gift-tiers.js';
import { announceFan, commentToFanClub, fanBadge, giftToFanClub } from '../core/fan-club.js';
import { checkGoal, forgetRoom, liveGoal, roomExtras } from '../core/live-goals.js';
import { liveSettings } from '../core/live-settings.js';
import { send } from '../future/reply.js';

// Phase 6: ports of the website's LIVE routes that apps call most often (the
// room list, joining, chat and stage polling, room passes, gifts), with the
// same rules and responses. Starting, ending and guests are in
// host.controller.ts, PK battles in pk.controller.ts.

const BRIEF_USER = { id: true, username: true, displayName: true, avatarUrl: true, isVerified: true } as const;
const chatSchema = z.object({ type: z.enum(['chat', 'reaction']), text: z.string().max(300).optional(), emoji: z.string().max(8).optional() });
const giftSchema = z.object({
  giftId: z.string().min(1),
  quantity: z.number().int().min(1).max(99).default(1),
  requestId: z.string().min(8).max(64).optional(),
});

// What the phone app needs to show the host their own camera before the LIVE starts.
@Controller('live-setup')
export class LiveSetupController {
  @Get()
  async setup(@Req() req: Request) {
    await requireUser(req);
    if (!isAgoraConfigured()) apiError("Live rooms aren't set up yet", 503);
    return { appId: process.env.AGORA_APP_ID };
  }
}

@Controller('live')
export class LiveController {
  @Get()
  async list(@Req() req: Request) {
    const viewer = await currentUser(req);
    const statusParam = queryParam(req, 'status') || 'live';
    const mutedIds = viewer
      ? (await prisma.mutedUser.findMany({ where: { userId: viewer.id }, select: { mutedId: true } })).map((m) => m.mutedId)
      : [];

    if (statusParam === 'scheduled') {
      const streams = await prisma.liveStream.findMany({
        where: { status: 'scheduled', scheduledFor: { gte: new Date() }, ...(mutedIds.length ? { userId: { notIn: mutedIds } } : {}) },
        include: { user: { select: PUBLIC_USER_SELECT } },
        orderBy: { scheduledFor: 'asc' },
        take: 50,
      });
      return { streams };
    }

    const streams = await prisma.liveStream.findMany({
      where: {
        status: 'live',
        ...(mutedIds.length ? { userId: { notIn: mutedIds } } : {}),
        // Event rooms only show here when anyone may walk in (FLIQ EVENTVERSE).
        OR: [{ eventRoom: null }, { eventRoom: { event: { visibility: 'public', registration: 'none', ticketCoins: 0 } } }],
      },
      include: { user: { select: PUBLIC_USER_SELECT } },
      orderBy: { startedAt: 'desc' },
    });
    return { streams };
  }

  @Get(':id')
  async one(@Req() req: Request, @Param('id') id: string) {
    const stream = await prisma.liveStream.findUnique({
      where: { id },
      include: {
        user: { select: PUBLIC_USER_SELECT },
        participants: {
          where: { status: 'accepted', leftAt: null },
          include: { user: { select: PUBLIC_USER_SELECT } },
        },
      },
    });
    if (!stream) apiError('Live stream not found', 404);

    const viewer = await currentUser(req);
    const [followStatus, role] = await Promise.all([
      getFollowStatus(viewer?.id, stream.userId),
      getLiveRole(stream.id, viewer?.id, stream.userId),
    ]);
    return {
      stream: {
        ...stream,
        isHost: viewer?.id === stream.userId,
        role,
        followStatus,
        pinnedMessage: await getPinnedMessage(stream.id).catch(() => null),
      },
    };
  }

  @Get(':id/chat')
  async chat(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const block = await eventRoomBlock(id, user.id);
    if (block) apiError(block, 403);
    const since = queryParam(req, 'since');
    // Viewers poll this every couple of seconds, so it's also where batched
    // reaction counts get saved (at most every 3s, across all instances).
    void flushReactionCount(id, (count: number) =>
      prisma.liveStream.update({ where: { id }, data: { reactionCount: { increment: count } } }).catch(() => {}),
    ).catch(() => {});
    return { events: await getLiveEventsSince(id, since, await latestGiftEvents(id)) };
  }

  @Post(':id/chat')
  @HttpCode(201)
  async postChat(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const eventBlock = await eventRoomBlock(id, user.id);
    if (eventBlock) apiError(eventBlock, 403);
    const stream = await prisma.liveStream.findUnique({ where: { id } });
    if (!stream) apiError('Live stream not found', 404);
    if (stream.status !== 'live') apiError('This live has ended', 400);

    const parsed = chatSchema.safeParse(body);
    if (!parsed.success) apiError('Invalid message', 422);

    if (parsed.data.type === 'reaction') {
      await bumpPendingReactionCount(id);
      const event = await pushLiveEvent(id, {
        type: 'reaction',
        userId: user.id,
        username: user.username,
        avatarUrl: user.avatarUrl,
        emoji: parsed.data.emoji,
      });
      return { event };
    }

    if (stream.userId !== user.id && !stream.commentsOn) apiError('Comments are off for this live', 403);

    const blocked = await prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: stream.userId, blockedId: user.id }, { blockerId: user.id, blockedId: stream.userId }] },
    });
    if (blocked && stream.userId !== user.id) apiError("You can't comment on this live", 403);

    if (stream.userId !== user.id && !(await canPostMessage(id, user.id, stream.slowModeSeconds))) {
      apiError(`Slow mode is on — wait a few seconds between messages`, 429);
    }

    const blockedKeywords: string[] = JSON.parse(stream.blockedKeywords || '[]');
    if (stream.userId !== user.id && matchesKeywordFilter(parsed.data.text ?? '', [], blockedKeywords)) {
      apiError('Your message contains a blocked word for this live', 422);
    }

    const verdict = await checkPost(parsed.data.text ?? '', user);
    if (verdict.verdict === 'block') apiError(blockedMessage(verdict), 422);

    const fan = await commentToFanClub(stream.userId, user.id).catch(() => null);
    const event = await pushLiveEvent(id, {
      type: 'chat',
      userId: user.id,
      username: user.username,
      avatarUrl: user.avatarUrl,
      text: parsed.data.text,
      fanLevel: fan?.level,
      fanClub: fan?.club,
    });
    await announceFan(id, user, fan).catch(() => {});
    await prisma.liveStream.update({ where: { id }, data: { chatCount: { increment: 1 } } }).catch(() => {});
    logLiveEvent(id, 'LIVE_COMMENT', user.id);
    return { event };
  }

  @Post(':id/join')
  @HttpCode(200)
  async join(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const block = await eventRoomBlock(id, user.id);
    if (block) apiError(block, 403);
    const stream = await prisma.liveStream
      .update({ where: { id }, data: { viewerCount: { increment: 1 }, totalViewers: { increment: 1 } } })
      .catch(() => null);
    if (!stream) apiError('Live stream not found', 404);

    if (stream.viewerCount > stream.peakViewerCount) {
      await prisma.liveStream.update({ where: { id: stream.id }, data: { peakViewerCount: stream.viewerCount } }).catch(() => {});
    }
    if (stream.userId !== user.id) {
      await pushLiveEvent(stream.id, { type: 'join', userId: user.id, username: user.username, avatarUrl: user.avatarUrl, ...(await fanBadge(stream.userId, user.id)) });
      logLiveEvent(stream.id, 'LIVE_VIEWER_JOINED', user.id);
    }
    return { viewerCount: stream.viewerCount };
  }

  @Delete(':id/join')
  async leave(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await prisma.liveStream.update({ where: { id }, data: { viewerCount: { decrement: 1 } } }).catch(() => null);
    if (!stream) apiError('Live stream not found', 404);
    if (stream.userId !== user.id) logLiveEvent(stream.id, 'LIVE_VIEWER_LEFT', user.id);
    return { viewerCount: Math.max(0, stream.viewerCount) };
  }

  // A short-lived Agora room pass: host and accepted co-hosts can send video,
  // everyone else can only watch.
  @Get(':id/rtc')
  async rtc(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const block = await eventRoomBlock(id, user.id);
    if (block) apiError(block, 403);
    if (!isAgoraConfigured()) apiError("Live rooms aren't set up yet", 503);

    const stream = await prisma.liveStream.findUnique({
      where: { id },
      select: {
        id: true,
        userId: true,
        status: true,
        videoProvider: true,
        roomType: true,
        participants: { where: { status: 'accepted' }, select: { userId: true } },
      },
    });
    if (!stream) apiError('Live stream not found', 404);
    if (stream.videoProvider !== 'agora') apiError("This live isn't a phone-app live room", 400);
    if (stream.status !== 'live') apiError('This live has ended', 400);

    const isHost = stream.userId === user.id;
    if (!isHost) {
      const blocked = await prisma.blockedUser.findFirst({
        where: { OR: [{ blockerId: stream.userId, blockedId: user.id }, { blockerId: user.id, blockedId: stream.userId }] },
        select: { id: true },
      });
      if (blocked) apiError("You can't join this live", 403);
    }
    const onStage = isHost || stream.participants.some((p) => p.userId === user.id);
    return {
      ...buildRoomPass(stream.id, user.id, onStage ? 'publisher' : 'subscriber'),
      roomType: stream.roomType,
      hostUid: agoraUid(stream.userId),
      stageUids: stream.participants.map((p) => agoraUid(p.userId)),
    };
  }

  // Who is on stage, polled by the phone app every few seconds, with any PK battle.
  @Get(':id/stage')
  async stage(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const block = await eventRoomBlock(id, user.id);
    if (block) apiError(block, 403);
    const stream = await prisma.liveStream.findUnique({
      where: { id },
      select: { id: true, userId: true, status: true, roomType: true, commentsOn: true, giftsEnabled: true, guestsEnabled: true, maxGuests: true, viewerCount: true },
    });
    if (!stream) apiError('Live stream not found', 404);
    const isHost = stream.userId === user.id;

    const participants = await prisma.liveParticipant.findMany({
      where: { liveStreamId: stream.id, status: { in: ['accepted', 'requested', 'invited'] } },
      include: { user: { select: BRIEF_USER } },
      orderBy: [{ joinedAt: 'asc' }, { invitedAt: 'asc' }],
    });
    const mine = participants.find((p) => p.userId === user.id);
    const [battle, extras] = await Promise.all([currentBattle(stream.id), roomExtras(stream, user)]);

    return {
      status: stream.status,
      roomType: stream.roomType,
      commentsOn: stream.commentsOn,
      giftsEnabled: stream.giftsEnabled,
      guestsEnabled: stream.guestsEnabled,
      maxGuests: stream.maxGuests,
      viewerCount: stream.viewerCount,
      hostUid: agoraUid(stream.userId),
      seats: participants
        .filter((p) => p.status === 'accepted')
        .map((p) => ({ user: p.user, uid: agoraUid(p.userId), mutedByHost: p.mutedByHost })),
      requests: isHost ? participants.filter((p) => p.status === 'requested').map((p) => ({ user: p.user })) : [],
      myStatus: isHost ? 'host' : (mine?.status ?? 'none'),
      myMutedByHost: mine?.status === 'accepted' ? mine.mutedByHost : false,
      pk: battle ? await battleView(battle, stream.id, user.id) : null,
      ...extras,
    };
  }

  // The gift ranking everyone in the room can open: ?period=live (default) or week.
  @Get(':id/ranking')
  async ranking(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const block = await eventRoomBlock(id, user.id);
    if (block) apiError(block, 403);
    const stream = await prisma.liveStream.findUnique({ where: { id }, select: { id: true, userId: true } });
    if (!stream) apiError('Live stream not found', 404);
    return giftRanking(stream, user.id, queryParam(req, 'period') === 'week' ? 'week' : 'live');
  }

  // The host's gift goal.
  @Put(':id/goal')
  async setGoal(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    return send(res, await liveGoal('PUT', id, user.id, body));
  }

  @Delete(':id/goal')
  async clearGoal(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await liveGoal('DELETE', id, user.id, null));
  }

  // The host's LIVE settings: comments, slow mode, blocked words, gifts, guests.
  @Get(':id/settings')
  async settings(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await liveSettings('GET', id, user.id, null));
  }

  @Patch(':id/settings')
  async changeSettings(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    return send(res, await liveSettings('PATCH', id, user.id, body));
  }

  // The host's own view of what this LIVE has earned: totals, top gifters and
  // the latest gifts with who sent them.
  @Get(':id/gifts')
  async giftSummary(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await prisma.liveStream.findUnique({ where: { id }, select: { userId: true } });
    if (!stream) apiError('Live stream not found', 404);
    if (stream.userId !== user.id) apiError('Only the host can see this', 403);
    return liveGiftSummary(id);
  }

  // requestId: made once per tap, so a retried request never charges twice.
  @Post(':id/gifts')
  async gift(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    if (!(await checkRateLimit(req, 'live-gift', 30, 60_000))) apiError('Too many gifts sent — slow down a moment', 429);

    const stream = await prisma.liveStream.findUnique({
      where: { id },
      include: { user: { select: { id: true, username: true, avatarUrl: true } } },
    });
    if (!stream) apiError('Live stream not found', 404);
    if (stream.status !== 'live') apiError('This live has ended', 400);
    if (!stream.giftsEnabled) apiError('Gifts are turned off for this live', 403);
    if (stream.userId === user.id) apiError("You can't gift your own live", 400);

    const parsed = giftSchema.safeParse(body);
    if (!parsed.success) apiError('Invalid gift', 422);

    const requestId = parsed.data.requestId ? `${user.id}:${parsed.data.requestId}` : undefined;
    if (requestId) {
      const already = await prisma.giftTransaction.findUnique({ where: { requestId } });
      if (already) {
        res.status(200);
        return { transaction: already, duplicate: true };
      }
    }

    const gift = await prisma.gift.findUnique({ where: { id: parsed.data.giftId } });
    if (!gift || !gift.active) apiError("This gift isn't available", 404);

    const totalCost = gift.coinCost * parsed.data.quantity;
    const diamonds = coinsToDiamonds(totalCost);
    await getOrCreateWallet(user.id);
    await getOrCreateWallet(stream.userId);

    try {
      const { transaction, fan } = await prisma.$transaction(async (tx) => {
        const created = await tx.giftTransaction.create({
          data: {
            senderId: user.id,
            recipientId: stream.userId,
            liveStreamId: stream.id,
            giftId: gift.id,
            quantity: parsed.data.quantity,
            coinAmount: totalCost,
            diamondAmount: diamonds,
            requestId,
          },
        });
        // The ledger only debits if the server's own balance covers it, atomically.
        await moveAll(tx, [
          { userId: user.id, currency: 'coins', amount: -totalCost, kind: 'gift_sent', refId: created.id },
          ...(diamonds > 0
            ? [{ userId: stream.userId, currency: 'diamonds' as const, amount: diamonds, kind: 'gift_received' as const, refId: created.id }]
            : []),
        ]);
        await tx.liveStream.update({ where: { id: stream.id }, data: { coinsEarned: { increment: totalCost } } });
        await addGiftToBattle(tx, stream.id, totalCost);
        const fan = await giftToFanClub(tx, stream.userId, user.id, gift.id, totalCost);
        return { transaction: created, fan };
      });

      // Paid from here on. If the shared store is down, the room still gets
      // the gift from the database (latestGiftEvents).
      await pushLiveEvent(stream.id, {
        id: giftEventId(transaction.id),
        type: 'gift',
        userId: user.id,
        username: user.username,
        avatarUrl: user.avatarUrl,
        ...giftEventFields(gift),
        quantity: parsed.data.quantity,
        giftCoins: totalCost,
        fanLevel: fan?.level,
        fanClub: fan?.club,
      }).catch((err) => console.error('LIVE gift not announced', err));
      forgetRoom(stream.id);
      // The gift is paid and shown; these only tell the room more about it.
      await announceFan(stream.id, user, fan).catch(() => {});
      await checkGoal(stream.id, stream.user).catch(() => {});
      logLiveEvent(stream.id, 'LIVE_GIFT', user.id, { giftId: gift.id, quantity: parsed.data.quantity, coinAmount: totalCost });
      res.status(201);
      return { transaction, fanClub: fan };
    } catch (err) {
      if (err instanceof InsufficientFundsError) apiError('Not enough coins for this gift', 402);
      // The same requestId raced in twice; return the one that won.
      if (requestId && err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002') {
        const already = await prisma.giftTransaction.findUnique({ where: { requestId } });
        if (already) {
          res.status(200);
          return { transaction: already, duplicate: true };
        }
      }
      throw err;
    }
  }
}
