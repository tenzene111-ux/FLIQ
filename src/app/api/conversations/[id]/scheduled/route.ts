import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { blockedMessage, checkPost } from "@/lib/moderation";
import { sendRules } from "@/lib/messaging";

const MAX_PER_CHAT = 100;
const schema = z.object({
  text: z.string().trim().min(1).max(2000),
  sendAt: z.string().datetime(),
});

function serialize(s: { id: string; text: string; sendAt: Date }) {
  return { id: s.id, text: s.text, sendAt: s.sendAt.toISOString() };
}

/** Your scheduled messages in this chat, soonest first. */
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const scheduled = await prisma.scheduledMessage.findMany({
    where: { conversationId: params.id, senderId: user.id },
    orderBy: { sendAt: "asc" },
  });
  return jsonOk({ scheduled: scheduled.map(serialize) });
});

/** Schedules a text message to send later (up to a year ahead). */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick a message and a time", 422);
  const sendAt = new Date(parsed.data.sendAt);
  if (sendAt.getTime() < Date.now() + 30_000) return jsonError("Pick a time at least a minute from now", 422);
  if (sendAt.getTime() > Date.now() + 365 * 86_400_000) return jsonError("Pick a time within a year", 422);

  const me = await prisma.conversationParticipant.findUnique({
    where: { conversationId_userId: { conversationId: params.id, userId: user.id } },
  });
  if (!me) return jsonError("Conversation not found", 404);
  const rules = await sendRules(params.id, me.role, user.id);
  if (rules.error) return jsonError(rules.error, 403);
  const count = await prisma.scheduledMessage.count({ where: { conversationId: params.id, senderId: user.id } });
  if (count >= MAX_PER_CHAT) return jsonError(`You can schedule up to ${MAX_PER_CHAT} messages in a chat`, 422);

  const verdict = await checkPost(parsed.data.text, user, []);
  if (verdict.verdict === "block") return jsonError(blockedMessage(verdict), 422);

  const s = await prisma.scheduledMessage.create({
    data: { conversationId: params.id, senderId: user.id, text: parsed.data.text, sendAt },
  });
  return jsonOk({ scheduled: serialize(s) }, 201);
});
