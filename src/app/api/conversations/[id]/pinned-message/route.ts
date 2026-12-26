import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

const schema = z.object({ messageId: z.string().nullable() });

/**
 * Pins a message at the top of the chat for everyone in it (or unpins it
 * with messageId: null). In groups only the owner and admins can.
 */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Invalid request", 422);
  const participant = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: params.id, userId: user.id } },
    include: { conversation: true },
  });
  if (!participant) return jsonError("Conversation not found", 404);
  if (participant.conversation.isGroup && participant.role === "member") {
    return jsonError("Only the group's owner or admins can pin messages", 403);
  }
  if (parsed.data.messageId) {
    const message = await prisma.message.findFirst({
      where: { id: parsed.data.messageId, conversationId: params.id, isDeleted: false },
    });
    if (!message) return jsonError("Message not found", 404);
  }
  await prisma.conversation.update({
    where: { id: params.id },
    data: { pinnedMessageId: parsed.data.messageId },
  });
  return jsonOk({ pinnedMessageId: parsed.data.messageId });
});
