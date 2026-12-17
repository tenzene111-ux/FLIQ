import { prisma } from "@/lib/db";
import { jsonError, jsonOk, withErrorHandling } from "@/lib/api";

/**
 * Gives a video that uses its own audio an "Original sound" page.
 * Older videos were posted without one, so it is made the first time
 * someone taps the sound; after that the video points at it.
 */
export const POST = withErrorHandling<{ id: string }>(async (_req, { params }) => {
  const video = await prisma.video.findUnique({
    where: { id: params.id },
    include: { user: { select: { id: true, username: true, displayName: true, avatarUrl: true } } },
  });
  if (!video || video.status === "removed") return jsonError("Video not found", 404);
  if (video.soundId) return jsonOk({ soundId: video.soundId });
  if (video.postType !== "video" || !video.videoUrl) return jsonError("This post has no sound", 404);

  const soundId = await prisma.$transaction(async (tx) => {
    const sound = await tx.sound.create({
      data: {
        title: `Original sound - ${video.user.displayName || video.user.username}`,
        artist: video.user.username,
        coverUrl: video.user.avatarUrl || video.thumbnailUrl,
        audioUrl: video.videoUrl!,
        duration: Math.max(1, video.duration),
        isOriginal: true,
        ownerId: video.user.id,
      },
    });
    // Only link it if nobody else did in the meantime.
    const linked = await tx.video.updateMany({ where: { id: video.id, soundId: null }, data: { soundId: sound.id } });
    if (linked.count === 0) {
      await tx.sound.delete({ where: { id: sound.id } });
      return (await tx.video.findUnique({ where: { id: video.id }, select: { soundId: true } }))!.soundId!;
    }
    return sound.id;
  });
  return jsonOk({ soundId });
});
