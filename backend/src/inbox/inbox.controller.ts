import { Body, Controller, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { PUBLIC_USER_SELECT, apiError, requireUser } from '../auth/session.js';
import { queryParam } from '../common/http.js';
import { canShowOnlineStatus, getOrCreateDirectConversation } from '../core/messaging.js';
import { autoReport, blockedMessage, checkPost } from '../core/moderation.js';
import { messageInclude, serializeMessage } from '../core/serialize.js';

// Phase 7: ports of the website's direct-message routes the phone app uses.
// New messages still reach phones live and by push, because the database
// itself announces them (Supabase Realtime and push triggers).

const messageSchema = z.object({
  type: z.enum(['text', 'image', 'video', 'audio', 'gif']).default('text'),
  text: z.string().max(2000).optional(),
  mediaUrl: z.string().optional(),
  replyToId: z.string().optional().nullable(),
});

async function requireParticipant(conversationId: string, userId: string) {
  const participant = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId, userId } },
  });
  if (!participant) apiError('Conversation not found', 404);
  return participant;
}

@Controller('conversations')
export class InboxController {
  @Get()
  async list(@Req() req: Request) {
    const user = await requireUser(req);
    const tab = queryParam(req, 'tab') === 'requests' ? 'requests' : 'messages';

    const participations = await prisma.conversationParticipant.findMany({
      where: { userId: user.id, isRequest: tab === 'requests' },
      include: {
        conversation: {
          include: {
            participants: { include: { user: { select: PUBLIC_USER_SELECT } } },
            messages: { orderBy: { createdAt: 'desc' }, take: 1, include: { sender: { select: { username: true } } } },
          },
        },
      },
      orderBy: { conversation: { updatedAt: 'desc' } },
    });

    const conversations = await Promise.all(
      participations.map(async (p) => {
        const other = !p.conversation.isGroup ? p.conversation.participants.find((x) => x.userId !== user.id)?.user : undefined;
        const lastMessage = p.conversation.messages[0];
        const unreadCount = await prisma.message.count({
          where: { conversationId: p.conversationId, senderId: { not: user.id }, createdAt: { gt: p.lastReadAt }, isDeleted: false },
        });
        return {
          id: p.conversationId,
          isGroup: p.conversation.isGroup,
          name: p.conversation.isGroup ? p.conversation.name : null,
          avatarUrl: p.conversation.isGroup ? p.conversation.avatarUrl : null,
          memberCount: p.conversation.isGroup ? p.conversation.participants.length : null,
          user: other ?? null,
          online: other ? await canShowOnlineStatus(other.id, user.id) : false,
          lastMessage: lastMessage
            ? {
                text: lastMessage.isDeleted ? 'Message deleted' : lastMessage.text,
                type: lastMessage.type,
                createdAt: lastMessage.createdAt,
                senderId: lastMessage.senderId,
                senderUsername: lastMessage.sender.username,
              }
            : null,
          unreadCount,
          muted: p.muted,
          updatedAt: p.conversation.updatedAt,
        };
      }),
    );
    return { conversations };
  }

  @Get(':id/messages')
  async messages(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    await requireParticipant(id, user.id);
    // The newest 200 (oldest first); ?before=<time> loads the ones before that.
    const before = queryParam(req, 'before');
    const beforeDate = before ? new Date(before) : null;
    const newest = await prisma.message.findMany({
      where: {
        conversationId: id,
        ...(beforeDate && !isNaN(beforeDate.getTime()) ? { createdAt: { lt: beforeDate } } : {}),
      },
      include: messageInclude(),
      orderBy: { createdAt: 'desc' },
      take: 200,
    });
    return { messages: newest.reverse().map(serializeMessage), hasMore: newest.length === 200 };
  }

  @Post(':id/messages')
  @HttpCode(201)
  async send(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const participant = await requireParticipant(id, user.id);
    const parsed = messageSchema.safeParse(body);
    if (!parsed.success) apiError('Invalid message', 422);
    const data = parsed.data;
    if (!data.text?.trim() && !data.mediaUrl) apiError("Message can't be empty", 422);

    const recentDms = data.text
      ? await prisma.message.findMany({
          where: { senderId: user.id, createdAt: { gte: new Date(Date.now() - 10 * 60_000) } },
          select: { text: true },
          take: 30,
        })
      : [];
    const verdict = data.text
      ? await checkPost(data.text, user, recentDms.map((m) => m.text ?? ''))
      : { verdict: 'allow' as const };
    if (verdict.verdict === 'block') apiError(blockedMessage(verdict), 422);

    // Sending a reply un-marks a pending request for the sender's side.
    if (participant.isRequest) {
      await prisma.conversationParticipant.update({ where: { id: participant.id }, data: { isRequest: false } });
    }
    const message = await prisma.message.create({
      data: {
        conversationId: id,
        senderId: user.id,
        type: data.type,
        text: data.text,
        mediaUrl: data.mediaUrl,
        replyToId: data.replyToId || null,
      },
      include: messageInclude(),
    });

    if (verdict.verdict === 'review') {
      await autoReport({ targetType: 'message', messageId: message.id, reportedUserId: user.id, verdict });
    }
    await prisma.conversation.update({ where: { id }, data: { updatedAt: new Date() } });
    await prisma.conversationParticipant.update({
      where: { conversationId_userId: { conversationId: id, userId: user.id } },
      data: { lastReadAt: new Date() },
    });
    return { message: serializeMessage(message) };
  }

  @Post(':id/read')
  @HttpCode(200)
  async read(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const updated = await prisma.conversationParticipant
      .update({ where: { conversationId_userId: { conversationId: id, userId: user.id } }, data: { lastReadAt: new Date() } })
      .catch(() => null);
    if (!updated) apiError('Conversation not found', 404);
    return { ok: true };
  }

  @Post('with/:username')
  @HttpCode(200)
  async withUser(@Req() req: Request, @Param('username') username: string) {
    const user = await requireUser(req);
    const gate = await getOrCreateDirectConversation(user.id, username);
    if (!gate.ok) apiError(gate.reason, gate.reason === 'User not found' ? 404 : 403);
    return { conversationId: gate.conversationId };
  }
}
