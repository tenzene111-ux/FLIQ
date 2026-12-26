import { z } from "zod";
import { recordCreation, remixPermission } from "@/lib/dna";
import { after } from "next/server";
import { prisma } from "@/lib/db";
import { finishDirectUpload, isStreamEnabled, ownStreamVideo, sendToStream } from "@/lib/video-stream";
import { isOwnR2Upload } from "@/lib/r2";
import { afterPublish } from "@/lib/publish";
import { parseScheduleTime } from "@/lib/scheduled-posts";
import { checkPost, autoReport, moderateNewPost, blockedMessage } from "@/lib/moderation";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { getStorage, MAX_VIDEO_BYTES, MAX_IMAGE_BYTES, ALLOWED_IMAGE_TYPES } from "@/lib/storage";
import { extractHashtags } from "@/lib/utils";
import { cleanCaptions, generateCaptions } from "@/lib/captions";
import { videoInclude, serializeVideo } from "@/lib/serialize";
import { getFollowingIdSet } from "@/lib/social";

const MAX_PHOTOS = 10;

export const POST = withAuth(async (req, { user }) => {
  const form = await req.formData().catch(() => null);
  if (!form) return jsonError("Invalid form submission", 422);

  const postType = String(form.get("postType")) === "photo" ? "photo" : "video";

  const caption = String(form.get("caption") || "").slice(0, 2200);
  const location = form.get("location") ? String(form.get("location")).slice(0, 100) : null;
  const privacy = ["everyone", "followers", "onlyMe"].includes(String(form.get("privacy"))) ? String(form.get("privacy")) : "everyone";
  const allowComments = form.get("allowComments") !== "false";
  const allowDuet = form.get("allowDuet") !== "false";
  const allowStitch = form.get("allowStitch") !== "false";
  const allowDownload = form.get("allowDownload") !== "false";
  const allowSoundReuse = form.get("allowSoundReuse") !== "false";
  const allowReuse = form.get("allowReuse") !== "false";
  const soundId = form.get("soundId") ? String(form.get("soundId")) : null;
  const cover = form.get("cover") ? String(form.get("cover")) : null;
  // "branch": a CHOICE clip, only shown inside its story (never in feeds or on profiles).
  const requestedStatus = String(form.get("status"));
  let status = requestedStatus === "draft" ? "draft" : requestedStatus === "branch" ? "branch" : "published";
  // "Schedule post": the post waits as "scheduled" and goes out by itself
  // (src/lib/scheduled-posts.ts). If the upload took so long that the time has
  // passed, it's simply posted now.
  let scheduledFor: Date | null = null;
  if (status === "published" && form.get("scheduledFor")) {
    const at = parseScheduleTime(String(form.get("scheduledFor")));
    if ("error" in at) return jsonError(at.error, 422);
    if (at.date.getTime() > Date.now()) {
      scheduledFor = at.date;
      status = "scheduled";
    }
  }

  // Duets, stitches and remixes follow the original's DNA rights: its
  // switches, and whether its creator lets anyone remix, asks first, or not at all.
  let duetOfId: string | undefined;
  let stitchOfId: string | undefined;
  let remixOfId: string | undefined;
  let remixRequestId: string | undefined;
  for (const kind of ["duet", "stitch", "remix"] as const) {
    const requested = form.get(`${kind}OfId`) ? String(form.get(`${kind}OfId`)) : null;
    if (!requested || duetOfId || stitchOfId || remixOfId) continue;
    const original = await prisma.video.findUnique({ where: { id: requested } });
    if (!original || original.status !== "published" || original.postType !== "video") continue;
    const allowed = await remixPermission(original, user.id, kind);
    if (!allowed.ok) return jsonError(allowed.error, 403);
    if (kind === "duet") duetOfId = original.id;
    else if (kind === "stitch") stitchOfId = original.id;
    else remixOfId = original.id;
    remixRequestId = allowed.requestId ?? undefined;
  }

  // "Reply with video": only the creator of the commented video can answer a
  // comment this way, like TikTok.
  let replyToCommentId: string | undefined;
  let replyToCommenterId: string | undefined;
  const requestedReplyId = form.get("replyToCommentId") ? String(form.get("replyToCommentId")) : null;
  if (requestedReplyId) {
    const comment = await prisma.comment.findUnique({
      where: { id: requestedReplyId },
      select: { id: true, userId: true, isDeleted: true, isHidden: true, video: { select: { userId: true } } },
    });
    if (comment && !comment.isDeleted && !comment.isHidden && comment.video.userId === user.id) {
      replyToCommentId = comment.id;
      replyToCommenterId = comment.userId;
    }
  }

  // Poll or question sticker: { kind, question, options }.
  const poll = parsePoll(form.get("poll"));
  if (poll) {
    const pollVerdict = await checkPost([poll.question, ...poll.options].join("\n"), user);
    if (pollVerdict.verdict === "block") return jsonError(blockedMessage(pollVerdict), 422);
  }

  const captionVerdict = caption ? await checkPost(caption, user) : { verdict: "allow" as const };
  if (captionVerdict.verdict === "block") return jsonError(blockedMessage(captionVerdict), 422);

  const hashtagTags = extractHashtags(caption);

  const captionsRequested = form.get("generateCaptions") === "true";

  let videoUrl: string | null = null;
  let thumbnailUrl = cover || "";
  let duration: number;
  let photoUrls: string[] = [];
  // Captions the phone app already made (and the creator edited).
  const sentCaptions = cleanCaptions(form.get("captions"));
  let captions: string | null = sentCaptions ? JSON.stringify(sentCaptions) : null;
  // Phase 4 direct uploads: the file already went straight to Cloudflare.
  const streamUid = form.get("streamUid") ? String(form.get("streamUid")) : null;
  let streamVideo: Awaited<ReturnType<typeof ownStreamVideo>> = null;
  const directPhotoUrls = form.getAll("photoUrls").map(String).filter(Boolean);

  if (postType === "photo" && directPhotoUrls.length) {
    if (directPhotoUrls.length > MAX_PHOTOS) return jsonError(`You can post up to ${MAX_PHOTOS} photos`, 422);
    if (!directPhotoUrls.every((u) => isOwnR2Upload(u, "photos", user.id))) return jsonError("Unknown photo upload", 422);
    photoUrls = directPhotoUrls;
    thumbnailUrl = thumbnailUrl || photoUrls[0];
    duration = Math.max(1, Math.round(Number(form.get("duration")) || photoUrls.length * 3));
  } else if (postType === "video" && streamUid) {
    if (!isStreamEnabled()) return jsonError("Direct video uploads are off", 422);
    streamVideo = await ownStreamVideo(streamUid, user.id);
    if (!streamVideo) return jsonError("Unknown video upload", 422);
    if (await prisma.video.findUnique({ where: { streamUid }, select: { id: true } })) {
      return jsonError("This video was already posted", 409);
    }
    const rawDuration = Number(form.get("duration"));
    duration = Number.isFinite(rawDuration) && rawDuration > 0 ? Math.max(1, Math.round(rawDuration)) : 15;
  } else if (postType === "photo") {
    const photoFiles = form.getAll("photos").filter((f): f is File => f instanceof File);
    if (photoFiles.length === 0) return jsonError("At least one photo is required", 422);
    if (photoFiles.length > MAX_PHOTOS) return jsonError(`You can post up to ${MAX_PHOTOS} photos`, 422);
    for (const f of photoFiles) {
      if (!ALLOWED_IMAGE_TYPES.includes(f.type)) return jsonError("Unsupported image type", 415);
      if (f.size > MAX_IMAGE_BYTES) return jsonError("Each photo must be under 15MB", 413);
    }

    const uploaded = await Promise.all(
      photoFiles.map(async (f) => {
        const buffer = Buffer.from(await f.arrayBuffer());
        const ext = f.type.split("/")[1] || "jpg";
        const { url } = await getStorage().upload(buffer, { folder: "photos", ext, contentType: f.type });
        return url;
      })
    );
    photoUrls = uploaded;
    thumbnailUrl = thumbnailUrl || uploaded[0];
    duration = Math.max(1, Math.round(Number(form.get("duration")) || photoUrls.length * 3));
  } else {
    const file = form.get("video");
    if (!(file instanceof File)) return jsonError("A video file is required", 422);
    if (file.size === 0) return jsonError("The video file is empty", 422);
    if (file.size > MAX_VIDEO_BYTES) return jsonError("Video is too large (max 200MB)", 413);

    const buffer = Buffer.from(await file.arrayBuffer());
    const ext = file.type.includes("mp4") ? "mp4" : "webm";
    const uploaded = await getStorage().upload(buffer, { folder: "videos", ext, contentType: file.type || "video/webm" });
    videoUrl = uploaded.url;
    const rawDuration = Number(form.get("duration"));
    duration = Number.isFinite(rawDuration) && rawDuration > 0 ? Math.max(1, Math.round(rawDuration)) : 15;

    if (captionsRequested && !captions) {
      const segments = await generateCaptions(buffer, `video.${ext}`, file.type || "video/webm");
      captions = segments ? JSON.stringify(segments) : null;
    }
  }

  const video = await prisma.video.create({
    data: {
      userId: user.id,
      caption,
      postType,
      videoUrl,
      thumbnailUrl,
      duration,
      location,
      privacy,
      allowComments,
      allowDuet,
      allowStitch,
      allowDownload,
      allowSoundReuse,
      allowReuse,
      captions,
      soundId: soundId || undefined,
      // A direct upload waits as "processing" until Stream has encoded it.
      status: streamVideo ? "processing" : status,
      scheduledFor,
      ...(streamVideo ? { streamUid: streamVideo.uid, publishOnReady: status } : {}),
      duetOfId,
      stitchOfId,
      remixOfId,
      remixRequestId,
      replyToCommentId,
      poll: poll ? { create: { ...poll, counts: poll.options.map(() => 0) } } : undefined,
      analytics: { create: {} },
      photos: photoUrls.length ? { create: photoUrls.map((url, order) => ({ url, order })) } : undefined,
      hashtags: {
        create: await Promise.all(
          hashtagTags.map(async (tag) => {
            const hashtag = await prisma.hashtag.upsert({
              where: { tag },
              create: { tag },
              update: { viewCount: { increment: 1 } },
            });
            return { hashtagId: hashtag.id };
          })
        ),
      },
    },
    include: videoInclude(user.id),
  });

  // DNA: the first line of its history (and the remix permission it used).
  await recordCreation(video.id).catch((err) => console.error(`[dna] couldn't record ${video.id}`, err));

  let finalVideo = video;
  if (streamVideo) {
    // Already encoded (short clips can be)? Then it goes live right away.
    const now = await finishDirectUpload(video.id, streamVideo).catch((err) => {
      console.error(`[stream] couldn't finish ${video.id}`, err);
      return "processing";
    });
    if (now !== "processing") finalVideo = await prisma.video.findUniqueOrThrow({ where: { id: video.id }, include: videoInclude(user.id) });
  } else if (status === "published") {
    await afterPublish(video.id);
    finalVideo = await prisma.video.findUniqueOrThrow({ where: { id: video.id }, include: videoInclude(user.id) });
  }

  // Adaptive streaming: encode in the background so posting stays instant.
  if (status !== "draft" && postType === "video" && !streamVideo) after(() => sendToStream(video.id));
  // Safety: check the cover/photos in the background; flagged captions go to review.
  // (Direct uploads are checked when they go live, in finishDirectUpload.)
  if (status !== "draft" && !streamVideo) after(() => moderateNewPost(video.id));
  if (captionVerdict.verdict === "review") {
    after(() => autoReport({ targetType: "video", videoId: video.id, reportedUserId: user.id, verdict: captionVerdict }));
  }

  if (replyToCommenterId && replyToCommenterId !== user.id && status === "published") {
    await prisma.notification
      .create({ data: { recipientId: replyToCommenterId, actorId: user.id, type: "video_reply", videoId: video.id } })
      .catch(() => {});
  }

  const followingIds = await getFollowingIdSet(user.id);
  return jsonOk({ video: serializeVideo(finalVideo, followingIds) }, 201);
});

const pollSchema = z.discriminatedUnion("kind", [
  z.object({
    kind: z.literal("poll"),
    question: z.string().trim().min(1).max(100),
    options: z.array(z.string().trim().min(1).max(40)).min(2).max(4),
  }),
  z.object({ kind: z.literal("question"), question: z.string().trim().min(1).max(100) }),
]);

function parsePoll(raw: FormDataEntryValue | null): { kind: string; question: string; options: string[] } | null {
  if (typeof raw !== "string" || !raw) return null;
  try {
    const parsed = pollSchema.safeParse(JSON.parse(raw));
    if (!parsed.success) return null;
    return parsed.data.kind === "poll" ? parsed.data : { ...parsed.data, options: [] };
  } catch {
    return null;
  }
}
