import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { createLiveInput, deleteLiveInput, getWhipUrl, isLiveVideoEnabled } from "@/lib/live-video";

// Host only: returns the secret URL the host's browser publishes its camera
// to. Creates the LIVE's video input on first call.
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const stream = await prisma.liveStream.findUnique({ where: { id: params.id } });
  if (!stream) return jsonError("Live stream not found", 404);
  if (stream.userId !== user.id) return jsonError("Only the host can broadcast this live", 403);
  if (stream.status !== "live") return jsonError("This live isn't on air", 400);
  if (!isLiveVideoEnabled()) return jsonOk({ enabled: false });

  if (stream.liveInputUid) {
    return jsonOk({ enabled: true, whipUrl: await getWhipUrl(stream.liveInputUid) });
  }
  const input = await createLiveInput(stream.id);
  // Guard against two tabs racing: only the first input is kept.
  const claimed = await prisma.liveStream.updateMany({
    where: { id: stream.id, liveInputUid: null },
    data: { liveInputUid: input.uid, whepUrl: input.whepUrl },
  });
  if (claimed.count === 0) {
    await deleteLiveInput(input.uid);
    const fresh = await prisma.liveStream.findUniqueOrThrow({ where: { id: stream.id } });
    return jsonOk({ enabled: true, whipUrl: await getWhipUrl(fresh.liveInputUid!) });
  }
  return jsonOk({ enabled: true, whipUrl: input.whipUrl });
});
