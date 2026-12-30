import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

/** Joins a channel to read its posts (leave with /conversations/:id/leave). */
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const channel = await prisma.conversation.findUnique({ where: { id: params.id } });
  if (!channel?.isChannel) return jsonError("Channel not found", 404);
  await prisma.conversationParticipant.upsert({
    where: { conversationId_userId: { conversationId: params.id, userId: user.id } },
    create: { conversationId: params.id, userId: user.id, role: "member" },
    update: {},
  });
  return jsonOk({ conversationId: params.id });
});
