import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

const MAX_PINNED = 5;
const schema = z.object({ pinned: z.boolean() });

/** Pins or unpins a chat at the top of your inbox (up to 5, like Telegram). */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Invalid request", 422);
  const participant = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: params.id, userId: user.id } },
  });
  if (!participant) return jsonError("Conversation not found", 404);

  if (parsed.data.pinned && !participant.pinnedAt) {
    const count = await prisma.conversationParticipant.count({
      where: { userId: user.id, pinnedAt: { not: null }, archived: participant.archived },
    });
    if (count >= MAX_PINNED) return jsonError(`You can pin up to ${MAX_PINNED} chats. Unpin one first.`, 422);
  }
  await prisma.conversationParticipant.update({
    where: { id: participant.id },
    data: { pinnedAt: parsed.data.pinned ? participant.pinnedAt ?? new Date() : null },
  });
  return jsonOk({ pinned: parsed.data.pinned });
});
