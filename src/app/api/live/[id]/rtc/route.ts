import { prisma } from "@/lib/db";
import { eventRoomBlock } from "@/lib/eventverse";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { agoraUid, buildRoomPass, isAgoraConfigured } from "@/lib/agora";

// A short-lived Agora room pass for this LIVE. The host and accepted co-hosts
// get a pass that can send video; everyone else can only watch. Apps call
// this again before the pass runs out (expiresIn seconds).
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const eventBlock = await eventRoomBlock(params.id, user.id);
  if (eventBlock) return jsonError(eventBlock, 403);

  if (!isAgoraConfigured()) return jsonError("Live rooms aren't set up yet", 503);

  const stream = await prisma.liveStream.findUnique({
    where: { id: params.id },
    select: {
      id: true,
      userId: true,
      status: true,
      videoProvider: true,
      roomType: true,
      participants: { where: { status: "accepted" }, select: { userId: true } },
    },
  });
  if (!stream) return jsonError("Live stream not found", 404);
  if (stream.videoProvider !== "agora") return jsonError("This live isn't a phone-app live room", 400);
  if (stream.status !== "live") return jsonError("This live has ended", 400);

  const isHost = stream.userId === user.id;
  if (!isHost) {
    const blocked = await prisma.blockedUser.findFirst({
      where: { OR: [{ blockerId: stream.userId, blockedId: user.id }, { blockerId: user.id, blockedId: stream.userId }] },
      select: { id: true },
    });
    if (blocked) return jsonError("You can't join this live", 403);
  }
  const onStage = isHost || stream.participants.some((p) => p.userId === user.id);

  return jsonOk({
    ...buildRoomPass(stream.id, user.id, onStage ? "publisher" : "subscriber"),
    roomType: stream.roomType,
    hostUid: agoraUid(stream.userId),
    stageUids: stream.participants.map((p) => agoraUid(p.userId)),
  });
});
