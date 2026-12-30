import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

const schema = z.object({ archived: z.boolean() });

/** Moves a chat to or from your Archived chats. */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Invalid request", 422);
  const participant = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: params.id, userId: user.id } },
  });
  if (!participant) return jsonError("Conversation not found", 404);
  await prisma.conversationParticipant.update({
    where: { id: participant.id },
    // Archiving also unpins, so the pinned list stays about the main inbox.
    data: { archived: parsed.data.archived, pinnedAt: null },
  });
  return jsonOk({ archived: parsed.data.archived });
});
