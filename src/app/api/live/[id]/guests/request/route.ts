import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { pushLiveEvent } from "@/lib/live-chat";

// A viewer asks to join the stage. The host accepts through
// POST /guests/invite (which puts a requester straight on stage) or
// declines through DELETE /guests/[username].
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const stream = await prisma.liveStream.findUnique({ where: { id: params.id } });
  if (!stream) return jsonError("Live stream not found", 404);
  if (stream.status !== "live") return jsonError("This live isn't active", 400);
  if (stream.userId === user.id) return jsonError("You're already hosting", 400);
  if (!stream.guestsEnabled) return jsonError("The host isn't taking guests right now", 403);

  const blocked = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: stream.userId, blockedId: user.id }, { blockerId: user.id, blockedId: stream.userId }] },
  });
  if (blocked) return jsonError("You can't join this live", 403);

  const existing = await prisma.liveParticipant.findUnique({ where: { liveStreamId_userId: { liveStreamId: stream.id, userId: user.id } } });
  if (existing?.status === "accepted") return jsonError("You're already on stage", 409);
  if (existing?.status === "requested" || existing?.status === "invited") return jsonOk({ participant: existing });

  const participant = await prisma.liveParticipant.upsert({
    where: { liveStreamId_userId: { liveStreamId: stream.id, userId: user.id } },
    create: { liveStreamId: stream.id, userId: user.id, status: "requested" },
    update: { status: "requested", joinedAt: null, leftAt: null, invitedAt: new Date(), mutedByHost: false },
  });
  await pushLiveEvent(stream.id, { type: "join", userId: user.id, username: user.username, avatarUrl: user.avatarUrl, text: "asked to join the stage" });
  return jsonOk({ participant }, 201);
});

// Take back a request.
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  await prisma.liveParticipant.updateMany({
    where: { liveStreamId: params.id, userId: user.id, status: "requested" },
    data: { status: "declined" },
  });
  return jsonOk({ ok: true });
});
