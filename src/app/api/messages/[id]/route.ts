import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { checkPost, autoReport, blockedMessage } from "@/lib/moderation";
import { messageInclude, serializeMessage } from "@/lib/serialize";

export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const message = await prisma.message.findUnique({ where: { id: params.id } });
  if (!message) return jsonError("Message not found", 404);
  if (message.senderId !== user.id) return jsonError("You can only delete your own messages", 403);

  await prisma.message.update({ where: { id: message.id }, data: { isDeleted: true, text: null, mediaUrl: null } });
  return jsonOk({ ok: true });
});

const editSchema = z.object({ text: z.string().trim().min(1).max(2000) });

/** Edits your own text message (within 48 hours), like Telegram. */
export const PATCH = withAuth<{ id: string }>(async (req, { user, params }) => {
  const message = await prisma.message.findUnique({ where: { id: params.id } });
  if (!message || message.isDeleted) return jsonError("Message not found", 404);
  if (message.senderId !== user.id) return jsonError("You can only edit your own messages", 403);
  if (message.type !== "text") return jsonError("Only text messages can be edited", 422);
  if (Date.now() - message.createdAt.getTime() > 48 * 3600_000) {
    return jsonError("Messages can only be edited for 48 hours", 422);
  }
  const parsed = editSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Message can't be empty", 422);

  const verdict = await checkPost(parsed.data.text, user, []);
  if (verdict.verdict === "block") return jsonError(blockedMessage(verdict), 422);

  const updated = await prisma.message.update({
    where: { id: message.id },
    data: { text: parsed.data.text, editedAt: new Date() },
    include: messageInclude(),
  });
  if (verdict.verdict === "review") {
    await autoReport({ targetType: "message", messageId: updated.id, reportedUserId: user.id, verdict });
  }
  return jsonOk({ message: serializeMessage(updated) });
});
