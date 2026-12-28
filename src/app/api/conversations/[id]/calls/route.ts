import { z } from "zod";
import { prisma } from "@/lib/db";
import { familyPairBlock } from "@/lib/family";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { callPass, callsConfigured, serializeCall, startCall } from "@/lib/calls";

const schema = z.object({ type: z.enum(["voice", "video"]) });

/** Rings the other person in a one-to-one chat. */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!callsConfigured()) return jsonError("Calls aren't switched on yet", 503);
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick a voice or video call", 422);

  const conversation = await prisma.conversation.findUnique({
    where: { id: params.id },
    include: { participants: true },
  });
  const me = conversation?.participants.find((p) => p.userId === user.id);
  if (!conversation || !me) return jsonError("Conversation not found", 404);
  if (conversation.isGroup || conversation.isSaved) return jsonError("Calls work in one-to-one chats", 422);
  const other = conversation.participants.find((p) => p.userId !== user.id);
  if (!other) return jsonError("Conversation not found", 404);
  if (me.isRequest || other.isRequest) return jsonError("You can call once they've accepted your messages", 403);
  const blocked = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: user.id, blockedId: other.userId }, { blockerId: other.userId, blockedId: user.id }] },
  });
  if (blocked) return jsonError("You can't call this person", 403);
  const family = await familyPairBlock(user.id, other.userId);
  if (family) return jsonError(family, 403);

  const call = await startCall(params.id, user.id, parsed.data.type);
  return jsonOk({ call: serializeCall(call), pass: callPass(call.id, user.id) }, 201);
});
