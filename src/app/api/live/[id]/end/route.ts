import { after } from "next/server";
import { prisma } from "@/lib/db";
import { deleteLiveInput } from "@/lib/live-video";
import { flushReactionCount } from "@/lib/live-chat";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { clearLiveEvents } from "@/lib/live-chat";
import { logLiveEvent } from "@/lib/live-events";
import { endBattlesFor } from "@/lib/pk";

export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const stream = await prisma.liveStream.findUnique({ where: { id: params.id } });
  if (!stream) return jsonError("Live stream not found", 404);
  if (stream.userId !== user.id) return jsonError("Only the host can end this live", 403);

  // A PK this room is in ends now; scores so far decide it.
  await endBattlesFor(stream.id).catch(() => {});

  // Save any reactions still being counted so the summary is complete.
  await flushReactionCount(
    stream.id,
    (count) => prisma.liveStream.update({ where: { id: stream.id }, data: { reactionCount: { increment: count } } }),
    true
  ).catch(() => {});

  const endedAt = new Date();
  const [updated] = await prisma.$transaction([
    prisma.liveStream.update({ where: { id: stream.id }, data: { status: "ended", endedAt, whepUrl: null } }),
    prisma.liveParticipant.updateMany({ where: { liveStreamId: stream.id, status: "accepted", leftAt: null }, data: { leftAt: endedAt, status: "left" } }),
  ]);

  const [uniqueViewerRows, newFollowers] = await Promise.all([
    prisma.liveEvent.findMany({ where: { liveStreamId: stream.id, eventType: "LIVE_VIEWER_JOINED" }, distinct: ["userId"], select: { userId: true } }),
    prisma.follow.count({ where: { followingId: user.id, status: "accepted", createdAt: { gte: stream.startedAt, lte: endedAt } } }),
  ]);

  await logLiveEvent(stream.id, "LIVE_ENDED", user.id);
  await clearLiveEvents(stream.id).catch(() => {}); // kept a day at most anyway
  if (stream.liveInputUid) after(() => deleteLiveInput(stream.liveInputUid!));

  const durationSec = Math.max(0, Math.round((endedAt.getTime() - stream.startedAt.getTime()) / 1000));

  return jsonOk({
    ok: true,
    summary: {
      durationSec,
      peakViewerCount: updated.peakViewerCount,
      totalViewers: updated.totalViewers,
      uniqueViewers: uniqueViewerRows.filter((r) => r.userId).length,
      chatCount: updated.chatCount,
      reactionCount: updated.reactionCount,
      newFollowers,
      coinsEarned: updated.coinsEarned,
    },
  });
});
