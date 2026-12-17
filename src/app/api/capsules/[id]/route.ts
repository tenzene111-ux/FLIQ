import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { CAPSULE_INCLUDE, canSeeCapsule, isCapsuleOpen, serializeCapsule } from "@/lib/capsules";

// GET /api/capsules/:id — the capsule; its contents only once it's open.
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const capsule = await prisma.timeCapsule.findUnique({ where: { id: params.id }, include: CAPSULE_INCLUDE });
  if (!capsule || !(await canSeeCapsule(capsule, user.id))) return jsonError("Capsule not found", 404);
  if (isCapsuleOpen(capsule) && capsule.ownerId !== user.id) {
    await prisma.capsuleRecipient
      .updateMany({ where: { capsuleId: capsule.id, userId: user.id, openedAt: null }, data: { openedAt: new Date() } })
      .catch(() => {});
  }
  return jsonOk({ capsule: serializeCapsule(capsule, user.id) });
});

// DELETE /api/capsules/:id — the owner can throw a capsule away at any time.
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const capsule = await prisma.timeCapsule.findUnique({ where: { id: params.id }, select: { ownerId: true } });
  if (!capsule || capsule.ownerId !== user.id) return jsonError("Capsule not found", 404);
  await prisma.timeCapsule.delete({ where: { id: params.id } });
  return jsonOk({ ok: true });
});
