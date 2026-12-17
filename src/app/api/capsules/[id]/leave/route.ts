import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { deleteItemFiles } from "@/lib/capsule-routes";

// POST /api/capsules/:id/leave — an invited person takes themselves off a
// capsule. A contributor's additions leave with them while it's sealed.
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const member = await prisma.capsuleMember.findUnique({
    where: { capsuleId_userId: { capsuleId: params.id, userId: user.id } },
    select: { capsule: { select: { unlockAt: true } } },
  });
  if (!member) return jsonError("Capsule not found", 404);
  const sealed = member.capsule.unlockAt.getTime() > Date.now();
  if (sealed) {
    const mine = await prisma.capsuleItem.findMany({
      where: { capsuleId: params.id, addedById: user.id },
      select: { kind: true, bodyEnc: true },
    });
    const total = await prisma.capsuleItem.count({ where: { capsuleId: params.id } });
    if (mine.length > 0 && mine.length < total) {
      await prisma.capsuleItem.deleteMany({ where: { capsuleId: params.id, addedById: user.id } });
      await deleteItemFiles(mine).catch(() => {});
    }
  }
  await prisma.capsuleMember.delete({ where: { capsuleId_userId: { capsuleId: params.id, userId: user.id } } });
  return jsonOk({ ok: true });
});
