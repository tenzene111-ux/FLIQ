import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { isInBattle, PK_DURATIONS } from "@/lib/pk";
import { isAgoraConfigured } from "@/lib/agora";

const schema = z.object({
  opponentRoomId: z.string().min(1),
  durationSec: z.number().int().refine((d) => (PK_DURATIONS as readonly number[]).includes(d)).default(300),
});

// Challenge another host to a PK battle. They have 30 seconds to accept.
export const POST = withAuth(async (req, { user }) => {
  if (!isAgoraConfigured()) return jsonError("Live rooms aren't set up yet", 503);
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick a host and a length (3, 5 or 10 minutes)", 422);

  const mine = await prisma.liveStream.findFirst({ where: { userId: user.id, status: "live", videoProvider: "agora", roomType: "video" } });
  if (!mine) return jsonError("Go LIVE in a video room from the app first", 400);
  const theirs = await prisma.liveStream.findUnique({ where: { id: parsed.data.opponentRoomId } });
  if (!theirs || theirs.status !== "live" || theirs.videoProvider !== "agora" || theirs.roomType !== "video") {
    return jsonError("That host isn't LIVE in a video room anymore", 404);
  }
  if (theirs.userId === user.id) return jsonError("You can't battle yourself", 400);
  const blocked = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: user.id, blockedId: theirs.userId }, { blockerId: theirs.userId, blockedId: user.id }] },
  });
  if (blocked) return jsonError("You can't battle this host", 403);
  if (await isInBattle(mine.id)) return jsonError("You're already in a PK", 409);
  if (await isInBattle(theirs.id)) return jsonError("That host is already in a PK", 409);

  const battle = await prisma.pkBattle.create({
    data: { roomAId: mine.id, roomBId: theirs.id, hostAId: user.id, hostBId: theirs.userId, durationSec: parsed.data.durationSec },
  });
  return jsonOk({ battle }, 201);
});
