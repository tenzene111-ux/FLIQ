import { Body, Controller, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { apiError, requireUser } from '../auth/session.js';
import { isAgoraConfigured } from '../core/agora.js';
import { pushLiveEvent } from '../core/live-chat.js';
import { isInBattle, PK_DURATIONS, settle } from '../core/pk.js';

// Phase 6 part 2: ports of the website's PK battle routes.

const challengeSchema = z.object({
  opponentRoomId: z.string().min(1),
  durationSec: z.number().int().refine((d) => (PK_DURATIONS as readonly number[]).includes(d)).default(300),
});

@Controller('pk')
export class PkController {
  @Post()
  @HttpCode(201)
  async challenge(@Req() req: Request, @Body() body: unknown) {
    const user = await requireUser(req);
    if (!isAgoraConfigured()) apiError("Live rooms aren't set up yet", 503);
    const parsed = challengeSchema.safeParse(body);
    if (!parsed.success) apiError('Pick a host and a length (3, 5 or 10 minutes)', 422);

    const mine = await prisma.liveStream.findFirst({ where: { userId: user.id, status: 'live', videoProvider: 'agora', roomType: 'video' } });
    if (!mine) apiError('Go LIVE in a video room from the app first', 400);
    const theirs = await prisma.liveStream.findUnique({ where: { id: parsed.data.opponentRoomId } });
    if (!theirs || theirs.status !== 'live' || theirs.videoProvider !== 'agora' || theirs.roomType !== 'video') {
      apiError("That host isn't LIVE in a video room anymore", 404);
    }
    if (theirs.userId === user.id) apiError("You can't battle yourself", 400);
    const blocked = await prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: user.id, blockedId: theirs.userId }, { blockerId: theirs.userId, blockedId: user.id }] },
    });
    if (blocked) apiError("You can't battle this host", 403);
    if (await isInBattle(mine.id)) apiError("You're already in a PK", 409);
    if (await isInBattle(theirs.id)) apiError('That host is already in a PK', 409);

    const battle = await prisma.pkBattle.create({
      data: { roomAId: mine.id, roomBId: theirs.id, hostAId: user.id, hostBId: theirs.userId, durationSec: parsed.data.durationSec },
    });
    return { battle };
  }

  @Get('candidates')
  async candidates(@Req() req: Request) {
    const user = await requireUser(req);
    const mine = await prisma.liveStream.findFirst({ where: { userId: user.id, status: 'live', videoProvider: 'agora', roomType: 'video' } });
    if (!mine) apiError('Go LIVE in a video room from the app first', 400);

    const blocks = await prisma.blockedUser.findMany({ where: { OR: [{ blockerId: user.id }, { blockedId: user.id }] }, select: { blockerId: true, blockedId: true } });
    const blockedIds = blocks.map((b) => (b.blockerId === user.id ? b.blockedId : b.blockerId));
    const rooms = await prisma.liveStream.findMany({
      where: { status: 'live', videoProvider: 'agora', roomType: 'video', userId: { notIn: [user.id, ...blockedIds] } },
      include: { user: { select: { id: true, username: true, displayName: true, avatarUrl: true } } },
      orderBy: { viewerCount: 'desc' },
      take: 30,
    });
    const free = [];
    for (const r of rooms) if (!(await isInBattle(r.id))) free.push({ roomId: r.id, title: r.title, viewerCount: r.viewerCount, host: r.user });
    return { rooms: free };
  }

  @Post(':id/respond')
  @HttpCode(200)
  async respond(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const parsed = z.object({ accept: z.boolean() }).safeParse(body);
    if (!parsed.success) apiError('Invalid response', 422);

    const found = await prisma.pkBattle.findUnique({ where: { id } });
    if (!found || found.hostBId !== user.id) apiError('PK invite not found', 404);
    const battle = await settle(found);
    if (battle.status !== 'invited') apiError('This PK invite has expired', 410);

    if (!parsed.data.accept) {
      await prisma.pkBattle.update({ where: { id: battle.id }, data: { status: 'declined', endedAt: new Date() } });
      return { ok: true };
    }

    const now = new Date();
    const started = await prisma.pkBattle.updateMany({
      where: { id: battle.id, status: 'invited' },
      data: { status: 'active', startedAt: now, endsAt: new Date(now.getTime() + battle.durationSec * 1000) },
    });
    if (started.count === 0) apiError('This PK invite has expired', 410);
    for (const room of [battle.roomAId, battle.roomBId]) {
      await pushLiveEvent(room, {
        type: 'join',
        userId: user.id,
        username: 'PK',
        avatarUrl: null,
        text: `battle started: ${Math.round(battle.durationSec / 60)} minutes, gifts count as points`,
      });
    }
    return { battle: await prisma.pkBattle.findUnique({ where: { id: battle.id } }) };
  }

  @Post(':id/end')
  @HttpCode(200)
  async end(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const battle = await prisma.pkBattle.findUnique({ where: { id } });
    if (!battle || (battle.hostAId !== user.id && battle.hostBId !== user.id)) apiError('PK not found', 404);

    if (battle.status === 'invited') {
      await prisma.pkBattle.updateMany({ where: { id: battle.id, status: 'invited' }, data: { status: 'cancelled', endedAt: new Date() } });
      return { ok: true };
    }
    if (battle.status !== 'active') return { battle };
    await prisma.pkBattle.updateMany({ where: { id: battle.id, status: 'active' }, data: { endsAt: new Date() } });
    return { battle: await settle(await prisma.pkBattle.findUniqueOrThrow({ where: { id: battle.id } })) };
  }
}
