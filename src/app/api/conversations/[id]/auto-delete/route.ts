import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

// Off, 1 minute, 1 hour, 1 day, 1 week.
const CHOICES = [null, 60, 3600, 86400, 604800] as const;
const schema = z.object({ seconds: z.number().int().nullable() });

/**
 * Sets the chat's auto-delete timer: messages sent from now on disappear
 * for everyone after that time. In groups only the owner and admins can.
 */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success || !(CHOICES as readonly (number | null)[]).includes(parsed.data.seconds)) {
    return jsonError("Pick off, 1 minute, 1 hour, 1 day or 1 week", 422);
  }
  const me = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: params.id, userId: user.id } },
    include: { conversation: true },
  });
  if (!me) return jsonError("Conversation not found", 404);
  if (me.conversation.isGroup && me.role === "member") return jsonError("Only the group's owner or admins can do that", 403);
  await prisma.conversation.update({ where: { id: params.id }, data: { autoDeleteSeconds: parsed.data.seconds } });
  return jsonOk({ seconds: parsed.data.seconds });
});
