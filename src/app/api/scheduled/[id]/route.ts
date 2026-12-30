import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";

/** Cancels one of your scheduled messages. */
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const res = await prisma.scheduledMessage.deleteMany({ where: { id: params.id, senderId: user.id } });
  if (res.count === 0) return jsonError("Scheduled message not found", 404);
  return jsonOk({ ok: true });
});
