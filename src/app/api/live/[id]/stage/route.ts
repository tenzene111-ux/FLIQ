import { prisma } from "@/lib/db";
import { eventRoomBlock } from "@/lib/eventverse";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { agoraUid } from "@/lib/agora";
import { roomExtras } from "@/lib/live-goals";
import { battleView, currentBattle } from "@/lib/pk";

const BRIEF_USER = { id: true, username: true, displayName: true, avatarUrl: true, isVerified: true } as const;

// Who is on stage in a LIVE right now, polled by the phone app every few
// seconds, along with any PK battle the room is in. The host also sees who is asking to join; everyone sees their own
// stage status (none | invited | requested | accepted).
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const eventBlock = await eventRoomBlock(params.id, user.id);
  if (eventBlock) return jsonError(eventBlock, 403);

  const stream = await prisma.liveStream.findUnique({
    where: { id: params.id },
    select: { id: true, userId: true, status: true, roomType: true, commentsOn: true, giftsEnabled: true, guestsEnabled: true, maxGuests: true, viewerCount: true },
  });
  if (!stream) return jsonError("Live stream not found", 404);
  const isHost = stream.userId === user.id;

  const participants = await prisma.liveParticipant.findMany({
    where: { liveStreamId: stream.id, status: { in: ["accepted", "requested", "invited"] } },
    include: { user: { select: BRIEF_USER } },
    orderBy: [{ joinedAt: "asc" }, { invitedAt: "asc" }],
  });
  const mine = participants.find((p) => p.userId === user.id);
  const [battle, extras] = await Promise.all([currentBattle(stream.id), roomExtras(stream, user)]);

  return jsonOk({
    status: stream.status,
    roomType: stream.roomType,
    commentsOn: stream.commentsOn,
    giftsEnabled: stream.giftsEnabled,
    guestsEnabled: stream.guestsEnabled,
    maxGuests: stream.maxGuests,
    viewerCount: stream.viewerCount,
    hostUid: agoraUid(stream.userId),
    seats: participants
      .filter((p) => p.status === "accepted")
      .map((p) => ({ user: p.user, uid: agoraUid(p.userId), mutedByHost: p.mutedByHost })),
    requests: isHost ? participants.filter((p) => p.status === "requested").map((p) => ({ user: p.user })) : [],
    myStatus: isHost ? "host" : (mine?.status ?? "none"),
    myMutedByHost: mine?.status === "accepted" ? mine.mutedByHost : false,
    pk: battle ? await battleView(battle, stream.id, user.id) : null,
    ...extras,
  });
});
