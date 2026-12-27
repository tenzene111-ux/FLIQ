import { z } from "zod";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { createDirectUpload, isStreamEnabled } from "@/lib/video-stream";
import { isR2Enabled, signImageUpload } from "@/lib/r2";
import { ALLOWED_AUDIO_TYPES, ALLOWED_IMAGE_TYPES, ALLOWED_VIDEO_TYPES } from "@/lib/storage";

// Voice recordings phones also save, for chats and capsules (not for sounds).
const EXTRA_AUDIO_TYPES = ["audio/flac", "audio/amr", "audio/3gpp"];

// Phase 4: hands out one-time links so the phone or browser can upload
// straight to Cloudflare (videos → Stream, pictures → R2). The post itself is
// then created with POST /api/videos using streamUid / photoUrls.

/** Which direct uploads are switched on. */
export const GET = withAuth(async () => jsonOk({ video: isStreamEnabled(), image: isR2Enabled() }));

const schema = z.discriminatedUnion("kind", [
  z.object({ kind: z.literal("video") }),
  z.object({
    kind: z.literal("image"),
    contentType: z.string(),
    count: z.number().int().min(1).max(10).default(1),
  }),
  // A story picture or short video, kept in R2 (stories last 24 hours).
  z.object({ kind: z.literal("story"), contentType: z.string() }),
  // A photo in a comment (then POST the comment with photoUrl).
  z.object({ kind: z.literal("comment"), contentType: z.string() }),
  // A sound someone uploads for others to use (then POST /api/sounds).
  z.object({ kind: z.literal("sound"), contentType: z.string() }),
  // A photo, video or voice message sent in a chat (then POST the message).
  z.object({ kind: z.literal("chat"), contentType: z.string() }),
  // A photo, video or audio clip sealed in a FLIQ FUTURE time capsule.
  z.object({ kind: z.literal("capsule"), contentType: z.string() }),
  // A clip, sound or voice-over for a shared FLIQ CO-CREATE project.
  z.object({ kind: z.literal("cocreate"), contentType: z.string() }),
]);

export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, `direct-upload:${user.id}`, 30, 60_000))) {
    return jsonError("Too many uploads at once. Try again in a minute.", 429);
  }
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Say what you're uploading", 422);

  if (parsed.data.kind === "video") {
    if (!isStreamEnabled()) return jsonError("Direct video uploads are off", 404);
    const upload = await createDirectUpload(user.id);
    return jsonOk({ ...upload, field: "file", maxBytes: 200 * 1024 * 1024 });
  }

  if (parsed.data.kind === "story") {
    const { contentType } = parsed.data;
    if (!isR2Enabled()) return jsonError("Direct story uploads are off", 404);
    if (![...ALLOWED_IMAGE_TYPES, ...ALLOWED_VIDEO_TYPES].includes(contentType)) {
      return jsonError("Unsupported file type", 415);
    }
    const upload = await signImageUpload("stories", user.id, contentType);
    return jsonOk({ ...upload, mediaType: contentType.startsWith("video/") ? "video" : "image" });
  }

  if (parsed.data.kind === "comment") {
    const { contentType } = parsed.data;
    if (!isR2Enabled()) return jsonError("Photo comments are off", 404);
    if (!ALLOWED_IMAGE_TYPES.includes(contentType)) return jsonError("Unsupported image type", 415);
    return jsonOk(await signImageUpload("comments", user.id, contentType));
  }

  if (parsed.data.kind === "chat") {
    const { contentType } = parsed.data;
    if (!isR2Enabled()) return jsonError("Direct chat uploads are off", 404);
    const allowed = [...ALLOWED_IMAGE_TYPES, ...ALLOWED_VIDEO_TYPES, ...ALLOWED_AUDIO_TYPES, ...EXTRA_AUDIO_TYPES];
    if (!allowed.includes(contentType)) return jsonError("Unsupported file type", 415);
    const upload = await signImageUpload("chat", user.id, contentType);
    const mediaType = contentType.startsWith("video/")
      ? "video"
      : contentType.startsWith("audio/")
        ? "audio"
        : contentType === "image/gif"
          ? "gif"
          : "image";
    return jsonOk({ ...upload, mediaType });
  }

  if (parsed.data.kind === "capsule") {
    const { contentType } = parsed.data;
    if (!isR2Enabled()) return jsonError("Direct capsule uploads are off", 404);
    if (![...ALLOWED_IMAGE_TYPES, ...ALLOWED_VIDEO_TYPES, ...ALLOWED_AUDIO_TYPES, ...EXTRA_AUDIO_TYPES].includes(contentType)) {
      return jsonError("Unsupported file type", 415);
    }
    const upload = await signImageUpload("capsules", user.id, contentType);
    const mediaType = contentType.startsWith("video/") ? "video" : contentType.startsWith("audio/") ? "audio" : "image";
    return jsonOk({ ...upload, mediaType });
  }

  if (parsed.data.kind === "cocreate") {
    const { contentType } = parsed.data;
    if (!isR2Enabled()) return jsonError("Shared project uploads are off", 404);
    if (![...ALLOWED_IMAGE_TYPES, ...ALLOWED_VIDEO_TYPES, ...ALLOWED_AUDIO_TYPES, ...EXTRA_AUDIO_TYPES].includes(contentType)) {
      return jsonError("Unsupported file type", 415);
    }
    const upload = await signImageUpload("cocreate", user.id, contentType);
    const mediaType = contentType.startsWith("video/") ? "video" : contentType.startsWith("audio/") ? "audio" : "image";
    return jsonOk({ ...upload, mediaType });
  }

  if (parsed.data.kind === "sound") {
    const { contentType } = parsed.data;
    if (!isR2Enabled()) return jsonError("Direct sound uploads are off", 404);
    if (!ALLOWED_AUDIO_TYPES.includes(contentType)) return jsonError("Unsupported sound type", 415);
    return jsonOk(await signImageUpload("sounds", user.id, contentType));
  }

  const { contentType, count } = parsed.data;
  if (!isR2Enabled()) return jsonError("Direct picture uploads are off", 404);
  if (!ALLOWED_IMAGE_TYPES.includes(contentType)) return jsonError("Unsupported image type", 415);
  const uploads = await Promise.all(Array.from({ length: count }, () => signImageUpload("photos", user.id, contentType)));
  return jsonOk({ uploads });
});
