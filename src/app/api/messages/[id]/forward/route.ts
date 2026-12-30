import { z } from "zod";
import { prisma } from "@/lib/db";
import { familyChatBlock } from "@/lib/family";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { afterMessageSent } from "@/lib/messaging";

const schema = z.object({ conversationIds: z.array(z.string()).min(1).max(10) });

/**
 * Forwards a message to up to 10 of your chats. The copy keeps its text and
 * media and shows "Forwarded from <name>". Shared posts and profiles are
 * carried over too.
 */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick at least one chat", 422);

  const original = await prisma.message.findUnique({
    where: { id: params.id },
    include: { sender: { select: { displayName: true, username: true } } },
  });
  if (!original || original.isDeleted) return jsonError("Message not found", 404);
  const canSee = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: original.conversationId, userId: user.id } },
  });
  if (!canSee) return jsonError("Message not found", 404);

  const targets = await prisma.conversationParticipant.findMany({
    where: { userId: user.id, conversationId: { in: parsed.data.conversationIds }, isRequest: false },
    select: { conversationId: true },
  });
  if (targets.length === 0) return jsonError("You can't send to those chats", 422);

  const from = original.forwardedFrom ?? (original.sender.displayName || original.sender.username);
  let sent = 0;
  for (const t of targets) {
    if (await familyChatBlock(t.conversationId, user.id)) continue;
    sent++;
    await prisma.message.create({
      data: {
        conversationId: t.conversationId,
        senderId: user.id,
        type: original.type,
        text: original.text,
        mediaUrl: original.mediaUrl,
        sharedVideoId: original.sharedVideoId,
        sharedUserId: original.sharedUserId,
        sharedHashtagId: original.sharedHashtagId,
        sharedSoundId: original.sharedSoundId,
        sharedLiveId: original.sharedLiveId,
        forwardedFrom: original.senderId === user.id && !original.forwardedFrom ? null : from,
      },
    });
    await afterMessageSent(t.conversationId, user.id);
  }
  if (!sent) return jsonError("You can't send to those chats", 403);
  return jsonOk({ forwarded: sent });
});
