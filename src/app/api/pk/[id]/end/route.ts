import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { settle } from "@/lib/pk";

// Either host ends the battle early (or the inviter cancels an unanswered
// invite). Scores so far decide the winner.
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const battle = await prisma.pkBattle.findUnique({ where: { id: params.id } });
  if (!battle || (battle.hostAId !== user.id && battle.hostBId !== user.id)) return jsonError("PK not found", 404);

  if (battle.status === "invited") {
    await prisma.pkBattle.updateMany({ where: { id: battle.id, status: "invited" }, data: { status: "cancelled", endedAt: new Date() } });
    return jsonOk({ ok: true });
  }
  if (battle.status !== "active") return jsonOk({ battle });
  await prisma.pkBattle.updateMany({ where: { id: battle.id, status: "active" }, data: { endsAt: new Date() } });
  const settled = await settle(await prisma.pkBattle.findUniqueOrThrow({ where: { id: battle.id } }));
  return jsonOk({ battle: settled });
});
