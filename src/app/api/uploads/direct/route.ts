import { z } from "zod";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { createDirectUpload, isStreamEnabled } from "@/lib/video-stream";
import { isR2Enabled, signImageUpload } from "@/lib/r2";
import { ALLOWED_IMAGE_TYPES } from "@/lib/storage";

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

  const { contentType, count } = parsed.data;
  if (!isR2Enabled()) return jsonError("Direct picture uploads are off", 404);
  if (!ALLOWED_IMAGE_TYPES.includes(contentType)) return jsonError("Unsupported image type", 415);
  const uploads = await Promise.all(Array.from({ length: count }, () => signImageUpload("photos", user.id, contentType)));
  return jsonOk({ uploads });
});
