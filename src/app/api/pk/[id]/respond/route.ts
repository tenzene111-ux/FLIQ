import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { settle } from "@/lib/pk";
import { pushLiveEvent } from "@/lib/live-chat";

// The challenged host accepts (the clock starts now) or declines.
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = z.object({ accept: z.boolean() }).safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Invalid response", 422);

  const found = await prisma.pkBattle.findUnique({ where: { id: params.id } });
  if (!found || found.hostBId !== user.id) return jsonError("PK invite not found", 404);
  const battle = await settle(found);
  if (battle.status !== "invited") return jsonError("This PK invite has expired", 410);

  if (!parsed.data.accept) {
    await prisma.pkBattle.update({ where: { id: battle.id }, data: { status: "declined", endedAt: new Date() } });
    return jsonOk({ ok: true });
  }

  const now = new Date();
  const started = await prisma.pkBattle.updateMany({
    where: { id: battle.id, status: "invited" },
    data: { status: "active", startedAt: now, endsAt: new Date(now.getTime() + battle.durationSec * 1000) },
  });
  if (started.count === 0) return jsonError("This PK invite has expired", 410);
  for (const room of [battle.roomAId, battle.roomBId]) {
    await pushLiveEvent(room, { type: "join", userId: user.id, username: "PK", avatarUrl: null, text: `battle started: ${Math.round(battle.durationSec / 60)} minutes, gifts count as points` });
  }
  return jsonOk({ battle: await prisma.pkBattle.findUnique({ where: { id: battle.id } }) });
});
