import { Body, Controller, Delete, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { PUBLIC_USER_SELECT, apiError, requireUser } from '../auth/session.js';
import { agoraToken, agoraUid, isAgoraConfigured } from '../core/agora.js';
import { clearPinnedMessage, deleteLiveEvent, setPinnedMessage } from '../core/live-chat.js';
import { hasLivePermission } from '../core/live-access.js';
import { logLiveEvent } from '../core/live-events.js';
import { settle } from '../core/pk.js';

// Phase 7: the last LIVE room tools (pinned and deleted chat, moderators,
// reminders, reconnect reports) and the PK camera relay passes. Only the
// website's browser camera (/broadcast) stays there, since it needs the
// Cloudflare Stream key.

const eventSchema = z.object({ eventId: z.string().min(1) });
const usernameSchema = z.object({ username: z.string().min(1) });

async function findStream(id: string) {
  const stream = await prisma.liveStream.findUnique({ where: { id } });
  if (!stream) apiError('Live stream not found', 404);
  return stream;
}

@Controller()
export class RoomToolsController {
  @Post('live/:id/pin')
  @HttpCode(200)
  async pin(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (!(await hasLivePermission(stream.id, user.id, stream.userId, 'pin'))) apiError("You don't have permission to pin messages", 403);
    const parsed = eventSchema.safeParse(body);
    if (!parsed.success) apiError('Missing message', 422);
    const pinned = await setPinnedMessage(stream.id, parsed.data.eventId);
    if (!pinned) apiError('Message not found', 404);
    await prisma.liveStream.update({ where: { id: stream.id }, data: { pinnedMessageId: pinned.id } }).catch(() => {});
    return { pinnedMessage: pinned };
  }

  @Delete('live/:id/pin')
  async unpin(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (!(await hasLivePermission(stream.id, user.id, stream.userId, 'pin'))) apiError("You don't have permission to unpin messages", 403);
    await clearPinnedMessage(stream.id);
    await prisma.liveStream.update({ where: { id: stream.id }, data: { pinnedMessageId: null } }).catch(() => {});
    return { ok: true };
  }

  @Delete('live/:id/chat/:eventId')
  async deleteChat(@Req() req: Request, @Param('id') id: string, @Param('eventId') eventId: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (!(await hasLivePermission(stream.id, user.id, stream.userId, 'delete'))) apiError("You don't have permission to delete this message", 403);
    if (!(await deleteLiveEvent(stream.id, eventId))) apiError('Message not found', 404);
    return { ok: true };
  }

  @Get('live/:id/moderators')
  async moderators(@Req() req: Request, @Param('id') id: string) {
    await requireUser(req);
    const moderators = await prisma.liveModerator.findMany({
      where: { liveStreamId: id },
      include: { user: { select: PUBLIC_USER_SELECT } },
      orderBy: { assignedAt: 'asc' },
    });
    return { moderators };
  }

  @Post('live/:id/moderators')
  @HttpCode(201)
  async addModerator(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can assign moderators', 403);
    const parsed = usernameSchema.safeParse(body);
    if (!parsed.success) apiError('Missing username', 422);
    const target = await prisma.user.findUnique({ where: { username: parsed.data.username.toLowerCase() } });
    if (!target) apiError('User not found', 404);
    if (target.id === user.id) apiError("You're already the host", 400);
    const moderator = await prisma.liveModerator.upsert({
      where: { liveStreamId_userId: { liveStreamId: stream.id, userId: target.id } },
      create: { liveStreamId: stream.id, userId: target.id },
      update: {},
      include: { user: { select: PUBLIC_USER_SELECT } },
    });
    return { moderator };
  }

  @Delete('live/:id/moderators/:username')
  async removeModerator(@Req() req: Request, @Param('id') id: string, @Param('username') username: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can remove moderators', 403);
    const target = await prisma.user.findUnique({ where: { username: username.toLowerCase() } });
    if (!target) apiError('User not found', 404);
    await prisma.liveModerator.deleteMany({ where: { liveStreamId: stream.id, userId: target.id } });
    return { ok: true };
  }

  @Post('live/:id/remind')
  @HttpCode(200)
  async remind(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.status !== 'scheduled') apiError("This live isn't scheduled anymore", 400);
    await prisma.liveReminder.upsert({
      where: { liveStreamId_userId: { liveStreamId: stream.id, userId: user.id } },
      create: { liveStreamId: stream.id, userId: user.id },
      update: {},
    });
    return { reminding: true };
  }

  @Delete('live/:id/remind')
  async unremind(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    await prisma.liveReminder.deleteMany({ where: { liveStreamId: id, userId: user.id } });
    return { reminding: false };
  }

  @Post('live/:id/reconnect')
  @HttpCode(200)
  async reconnect(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const stream = await findStream(id);
    if (stream.userId !== user.id) apiError('Only the host can report a reconnect', 403);
    await logLiveEvent(stream.id, 'LIVE_RECONNECT', user.id);
    return { ok: true };
  }

  @Get('pk/:id/relay')
  async relay(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    if (!isAgoraConfigured()) apiError("Live rooms aren't set up yet", 503);
    const found = await prisma.pkBattle.findUnique({ where: { id } });
    if (!found || (found.hostAId !== user.id && found.hostBId !== user.id)) apiError('PK not found', 404);
    const battle = await settle(found);
    if (battle.status !== 'active') apiError("This PK isn't running", 409);
    const ownRoom = battle.hostAId === user.id ? battle.roomAId : battle.roomBId;
    const otherRoom = battle.hostAId === user.id ? battle.roomBId : battle.roomAId;
    const uid = agoraUid(user.id);
    return {
      source: { channel: ownRoom, uid: 0, token: agoraToken(ownRoom, 0, 'publisher') },
      destination: { channel: otherRoom, uid, token: agoraToken(otherRoom, uid, 'publisher') },
    };
  }
}
