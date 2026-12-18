import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { storyAnalytics } from "@/lib/choices";

/** GET: the creator's numbers for the story that starts at this video. */
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const video = await prisma.video.findUnique({ where: { id: params.id }, select: { id: true, userId: true } });
  if (!video || video.userId !== user.id) return jsonError("Video not found", 404);
  return jsonOk({ analytics: await storyAnalytics(video.id) });
});
