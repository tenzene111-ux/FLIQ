import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { finishDirectUpload } from "@/lib/video-stream";

// The uploader checks here until Cloudflare Stream has encoded a direct
// upload; each check also finishes the post if Stream is done (so posts go
// live even when the Stream webhook isn't set up).
export const GET = withAuth<{ uid: string }>(async (_req, { user, params }) => {
  const { uid } = params;
  const video = await prisma.video.findFirst({ where: { streamUid: uid, userId: user.id }, select: { id: true, status: true } });
  if (!video) return jsonError("Upload not found", 404);
  const status = video.status === "processing" ? await finishDirectUpload(video.id).catch(() => "processing") : video.status;
  return jsonOk({ id: video.id, status });
});
