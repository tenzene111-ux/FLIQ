import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { checkPost, autoReport, blockedMessage } from "@/lib/moderation";
import { messageInclude, serializeMessage } from "@/lib/serialize";
import { afterMessageSent, deliverDueScheduled, notExpired, sendRules, wipeExpiredMessages } from "@/lib/messaging";

async function requireParticipant(conversationId: string, userId: string) {
  return prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId, userId } },
  });
}

export const GET = withAuth<{ id: string }>(async (req, { user, params }) => {
  const participant = await requireParticipant(params.id, user.id);
  if (!participant) return jsonError("Conversation not found", 404);

  // Catch up on this chat's timers: due scheduled messages go out and
  // expired ones are wiped.
  await deliverDueScheduled(params.id);
  await wipeExpiredMessages(params.id);

  // The newest 200 (oldest first); ?before=<time> loads the ones before that.
  const before = new URL(req.url).searchParams.get("before");
  const beforeDate = before ? new Date(before) : null;
  const newest = await prisma.message.findMany({
    where: {
      conversationId: params.id,
      ...notExpired(),
      ...(beforeDate && !isNaN(beforeDate.getTime()) ? { createdAt: { lt: beforeDate } } : {}),
    },
    include: messageInclude(),
    orderBy: { createdAt: "desc" },
    take: 200,
  });

  return jsonOk({ messages: newest.reverse().map(serializeMessage), hasMore: newest.length === 200 });
});

const schema = z.object({
  type: z.enum(["text", "image", "video", "audio", "gif"]).default("text"),
  text: z.string().max(2000).optional(),
  mediaUrl: z.string().optional(),
  replyToId: z.string().optional().nullable(),
});

export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const participant = await requireParticipant(params.id, user.id);
  if (!participant) return jsonError("Conversation not found", 404);

  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError("Invalid message", 422);
  if (!parsed.data.text?.trim() && !parsed.data.mediaUrl) return jsonError("Message can't be empty", 422);
  const rules = await sendRules(params.id, participant.role, user.id);
  if (rules.error) return jsonError(rules.error, 403);

  const recentDms = parsed.data.text
    ? await prisma.message.findMany({
        where: { senderId: user.id, createdAt: { gte: new Date(Date.now() - 10 * 60_000) } },
        select: { text: true },
        take: 30,
      })
    : [];
  const verdict = parsed.data.text
    ? await checkPost(parsed.data.text, user, recentDms.map((m) => m.text ?? ""))
    : { verdict: "allow" as const };
  if (verdict.verdict === "block") return jsonError(blockedMessage(verdict), 422);

  // Sending a reply un-marks a pending request for the sender's side.
  if (participant.isRequest) {
    await prisma.conversationParticipant.update({ where: { id: participant.id }, data: { isRequest: false } });
  }
  const message = await prisma.message.create({
    data: {
      conversationId: params.id,
      senderId: user.id,
      type: parsed.data.type,
      text: parsed.data.text,
      mediaUrl: parsed.data.mediaUrl,
      replyToId: parsed.data.replyToId || null,
      expiresAt: rules.expiresAt,
    },
    include: messageInclude(),
  });

  if (verdict.verdict === "review") {
    await autoReport({ targetType: "message", messageId: message.id, reportedUserId: user.id, verdict });
  }
  await afterMessageSent(params.id, user.id);

  return jsonOk({ message: serializeMessage(message) }, 201);
});
