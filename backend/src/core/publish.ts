import { prisma } from "../prisma/client.js";
import { extractMentions } from "../common/http.js";
import { moderateNewPost } from "./moderation.js";

/**
 * What happens when a post goes public: people @mentioned in the caption are
 * told, and a video's own audio becomes a reusable "original sound" (unless
 * the creator picked a sound or opted out). Used right away by POST
 * /api/videos, and by finishDirectUpload once Cloudflare Stream has encoded a
 * direct upload. Pass moderate: true to also run the background safety check.
 */
export async function afterPublish(videoId: string, opts: { moderate?: boolean } = {}) {
  const video = await prisma.video.findUnique({
    where: { id: videoId },
    select: {
      id: true,
      userId: true,
      caption: true,
      postType: true,
      soundId: true,
      allowSoundReuse: true,
      videoUrl: true,
      thumbnailUrl: true,
      duration: true,
      status: true,
      user: { select: { displayName: true } },
    },
  });
  if (!video || video.status !== "published") return;

  const mentionUsernames = extractMentions(video.caption);
  if (mentionUsernames.length) {
    const mentioned = await prisma.user.findMany({ where: { username: { in: mentionUsernames } }, select: { id: true } });
    for (const m of mentioned) {
      if (m.id === video.userId) continue;
      await prisma.notification.create({ data: { recipientId: m.id, actorId: video.userId, type: "mention", videoId: video.id } });
    }
  }

  // The audio track plays fine through an <audio> element even though the
  // file is the whole video container, so no separate extraction is needed.
  if (video.postType === "video" && !video.soundId && video.allowSoundReuse && video.videoUrl) {
    const sound = await prisma.sound.create({
      data: {
        title: "original sound",
        artist: video.user.displayName,
        coverUrl: video.thumbnailUrl,
        audioUrl: video.videoUrl,
        duration: video.duration,
        isOriginal: true,
        ownerId: video.userId,
      },
    });
    await prisma.video.update({ where: { id: video.id }, data: { soundId: sound.id } });
  }

  if (opts.moderate) await moderateNewPost(video.id);
}
