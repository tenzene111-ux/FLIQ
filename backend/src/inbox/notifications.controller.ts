import { Body, Controller, Delete, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { PUBLIC_USER_SELECT, apiError, requireUser } from '../auth/session.js';
import { queryParam } from '../common/http.js';

// Phase 7: ports of the website's notification list, unread badges and push
// phone registration, with the same answers.

const TAB_TYPES: Record<string, string[] | undefined> = {
  all: undefined,
  likes: ['like'],
  comments: ['comment'],
  followers: ['follow', 'follow_request'],
  mentions: ['mention'],
};

type Actor = { id: string; username: string; displayName: string; avatarUrl: string | null; isVerified: boolean } | null;
type VideoBrief = { id: string; thumbnailUrl: string; caption: string } | null;
type LiveBrief = { id: string; status: string } | null;
interface Item {
  id: string;
  type: string;
  isRead: boolean;
  createdAt: string;
  commentText: string | null;
  actor: Actor;
  secondActor: Actor;
  othersCount: number;
  video: VideoBrief;
  liveStream: LiveBrief;
  capsuleId?: string | null;
  coProjectId?: string | null;
  actorIds?: Set<string>;
}

const pushSchema = z.object({ token: z.string().min(20).max(4096), platform: z.enum(['android', 'ios']) });

@Controller()
export class NotificationsController {
  @Get('notifications')
  async list(@Req() req: Request) {
    const user = await requireUser(req);
    const types = TAB_TYPES[queryParam(req, 'tab') || 'all'];
    const notifications = await prisma.notification.findMany({
      where: { recipientId: user.id, ...(types ? { type: { in: types } } : {}) },
      include: {
        actor: { select: PUBLIC_USER_SELECT },
        video: { select: { id: true, thumbnailUrl: true, caption: true } },
        liveStream: { select: { id: true, status: true } },
      },
      orderBy: { createdAt: 'desc' },
      take: 200,
    });

    // Every like on the same video collapses into one "Alex, Maya and N
    // others liked your video" row, as on the website.
    const likeGroups = new Map<string, Item>();
    const items: Item[] = [];
    for (const n of notifications) {
      if (n.type === 'like' && n.videoId) {
        const existing = likeGroups.get(n.videoId);
        if (existing) {
          if (n.actorId && !existing.actorIds!.has(n.actorId)) {
            existing.actorIds!.add(n.actorId);
            if (!existing.secondActor) existing.secondActor = n.actor;
          }
          if (!n.isRead) existing.isRead = false;
          continue;
        }
        const group: Item = {
          id: `grouped-like-${n.videoId}`,
          type: 'like',
          isRead: n.isRead,
          createdAt: n.createdAt.toISOString(),
          commentText: null,
          actor: n.actor,
          secondActor: null,
          othersCount: 0,
          video: n.video,
          liveStream: null,
          actorIds: new Set(n.actorId ? [n.actorId] : []),
        };
        likeGroups.set(n.videoId, group);
        items.push(group);
      } else {
        items.push({
          id: n.id,
          type: n.type,
          isRead: n.isRead,
          createdAt: n.createdAt.toISOString(),
          commentText: n.commentText,
          actor: n.actor,
          secondActor: null,
          othersCount: 0,
          video: n.video,
          liveStream: n.liveStream,
          capsuleId: n.capsuleId,
          coProjectId: n.coProjectId,
        });
      }
    }
    return {
      notifications: items.map(({ actorIds, ...rest }) =>
        actorIds ? { ...rest, othersCount: Math.max(0, actorIds.size - (rest.secondActor ? 2 : 1)) } : rest,
      ),
    };
  }

  @Post('notifications/read-all')
  @HttpCode(200)
  async readAll(@Req() req: Request) {
    const user = await requireUser(req);
    await prisma.notification.updateMany({ where: { recipientId: user.id, isRead: false }, data: { isRead: true } });
    return { ok: true };
  }

  @Post('notifications/:id/read')
  @HttpCode(200)
  async readOne(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const notification = await prisma.notification.findUnique({ where: { id } });
    if (!notification || notification.recipientId !== user.id) apiError('Not found', 404);
    await prisma.notification.update({ where: { id }, data: { isRead: true } });
    return { ok: true };
  }

  @Get('unread-counts')
  async unread(@Req() req: Request) {
    const user = await requireUser(req);
    const notifications = await prisma.notification.count({ where: { recipientId: user.id, isRead: false } });
    const participations = await prisma.conversationParticipant.findMany({
      where: { userId: user.id, isRequest: false },
      select: { conversationId: true, lastReadAt: true },
    });
    let messages = 0;
    for (const p of participations) {
      const unread = await prisma.message.count({
        where: { conversationId: p.conversationId, senderId: { not: user.id }, createdAt: { gt: p.lastReadAt }, isDeleted: false },
      });
      if (unread > 0) messages += 1; // unread conversations, not raw messages
    }
    return { notifications, messages };
  }

  @Post('push/devices')
  @HttpCode(200)
  async addDevice(@Req() req: Request, @Body() body: unknown) {
    const user = await requireUser(req);
    const parsed = pushSchema.safeParse(body);
    if (!parsed.success) apiError('Invalid push token', 422);
    const { token, platform } = parsed.data;
    await prisma.pushDevice.upsert({
      where: { token },
      create: { token, platform, userId: user.id },
      update: { platform, userId: user.id },
    });
    const old = await prisma.pushDevice.findMany({
      where: { userId: user.id },
      orderBy: { lastSeenAt: 'desc' },
      skip: 10,
      select: { id: true },
    });
    if (old.length) await prisma.pushDevice.deleteMany({ where: { id: { in: old.map((d) => d.id) } } });
    return { ok: true };
  }

  @Delete('push/devices')
  async removeDevice(@Req() req: Request, @Body() body: unknown) {
    const user = await requireUser(req);
    const token = (body as { token?: unknown } | null)?.token;
    if (typeof token !== 'string') apiError('Invalid push token', 422);
    await prisma.pushDevice.deleteMany({ where: { token, userId: user.id } });
    return { ok: true };
  }
}
