import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { CAPSULE_INCLUDE, isCapsuleOpen, serializeCapsule } from "@/lib/capsules";
import { deleteItemFiles } from "@/lib/capsule-routes";

// DELETE /api/capsules/:id/items/:itemId — takes something back out of a
// sealed capsule: your own, or anything if it's your capsule.
export const DELETE = withAuth<{ id: string; itemId: string }>(async (_req, { user, params }) => {
  const item = await prisma.capsuleItem.findUnique({
    where: { id: params.itemId },
    select: { id: true, kind: true, bodyEnc: true, addedById: true, capsule: { select: { id: true, ownerId: true, unlockAt: true } } },
  });
  if (!item || item.capsule.id !== params.id) return jsonError("Not found", 404);
  if (item.addedById !== user.id && item.capsule.ownerId !== user.id) return jsonError("Not found", 404);
  if (isCapsuleOpen(item.capsule)) return jsonError("This capsule has already opened.", 409);
  const count = await prisma.capsuleItem.count({ where: { capsuleId: item.capsule.id } });
  if (count <= 1) return jsonError("A capsule needs at least one thing inside. Cancel the capsule instead.", 409);
  await prisma.capsuleItem.delete({ where: { id: item.id } });
  await deleteItemFiles([item]).catch(() => {});
  const updated = await prisma.timeCapsule.findUnique({ where: { id: item.capsule.id }, include: CAPSULE_INCLUDE });
  return jsonOk({ capsule: serializeCapsule(updated!, user.id) });
});
