import { z } from "zod";
import { prisma } from "@/lib/db";
import { getCurrentUser } from "@/lib/auth";
import { jsonError, jsonOk, withErrorHandling } from "@/lib/api";

const schema = z.object({ watchSeconds: z.number().min(0).max(3600).default(0), completed: z.boolean().default(false) });

export const POST = withErrorHandling<{ id: string }>(async (req, { params }) => {
  const video = await prisma.video.findUnique({ where: { id: params.id } });
  if (!video) return jsonError("Video not found", 404);

  const body = await req.json().catch(() => ({}));
  const parsed = schema.safeParse(body);
  const data = parsed.success ? parsed.data : { watchSeconds: 0, completed: false };

  const viewer = await getCurrentUser();
  await prisma.videoView.create({
    data: { videoId: video.id, userId: viewer?.id, watchSeconds: data.watchSeconds, completed: data.completed },
  });

  // Keep the video's running totals current: view count, average watch time
  // and completion rate feed the For You ranking and creator analytics.
  // One atomic statement, so simultaneous views can't overwrite each other.
  const watched = Math.min(data.watchSeconds, Math.max(video.duration, 1) * 3);
  const completed = data.completed ? 1 : 0;
  const updated = await prisma.$executeRaw`
    UPDATE "VideoAnalytics" SET
      "avgWatchSeconds" = ("avgWatchSeconds" * "views" + ${watched}) / ("views" + 1),
      "completionRate" = ("completionRate" * "views" + ${completed}) / ("views" + 1),
      "views" = "views" + 1
    WHERE "videoId" = ${video.id}`;
  // Paid promotions count delivered views and finish when they hit their target.
  // Only other people's views count, never the creator's own.
  if (viewer?.id !== video.userId) {
    await prisma.$executeRaw`
      UPDATE "Promotion" SET
        "deliveredViews" = "deliveredViews" + 1,
        "status" = CASE WHEN "deliveredViews" + 1 >= "targetViews" THEN 'completed' ELSE "status" END,
        "completedAt" = CASE WHEN "deliveredViews" + 1 >= "targetViews" THEN NOW() ELSE "completedAt" END
      WHERE "videoId" = ${video.id} AND "status" = 'active'`;
  }
  if (updated === 0) {
    await prisma.videoAnalytics
      .create({ data: { videoId: video.id, views: 1, avgWatchSeconds: watched, completionRate: completed } })
      .catch(() => {}); // created concurrently by another view
  }

  return jsonOk({ ok: true });
});
