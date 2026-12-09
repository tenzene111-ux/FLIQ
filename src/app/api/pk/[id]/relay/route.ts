import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { agoraToken, agoraUid, isAgoraConfigured } from "@/lib/agora";
import { settle } from "@/lib/pk";

// What a host's app needs to relay their camera into the other room while
// the battle runs (Agora cross-channel media relay): a token for their own
// room as the source (id 0, as Agora requires) and one for the other room
// under their own id.
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  if (!isAgoraConfigured()) return jsonError("Live rooms aren't set up yet", 503);
  const found = await prisma.pkBattle.findUnique({ where: { id: params.id } });
  if (!found || (found.hostAId !== user.id && found.hostBId !== user.id)) return jsonError("PK not found", 404);
  const battle = await settle(found);
  if (battle.status !== "active") return jsonError("This PK isn't running", 409);

  const ownRoom = battle.hostAId === user.id ? battle.roomAId : battle.roomBId;
  const otherRoom = battle.hostAId === user.id ? battle.roomBId : battle.roomAId;
  const uid = agoraUid(user.id);
  return jsonOk({
    source: { channel: ownRoom, uid: 0, token: agoraToken(ownRoom, 0, "publisher") },
    destination: { channel: otherRoom, uid, token: agoraToken(otherRoom, uid, "publisher") },
  });
});
