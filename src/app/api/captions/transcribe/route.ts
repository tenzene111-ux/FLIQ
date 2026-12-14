import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { generateCaptions } from "@/lib/captions";

const MAX_BYTES = 25 * 1024 * 1024; // Whisper's own limit
const TYPES = ["audio/mp4", "audio/x-m4a", "audio/aac", "audio/mpeg", "audio/wav", "audio/webm", "audio/ogg", "video/mp4"];

/**
 * Auto captions for the phone app's editor: send the video's sound as
 * "file" (the app sends a small mono .m4a); get back timed segments the
 * creator can edit before posting. 503 when OPENAI_API_KEY isn't set.
 */
export const POST = withAuth(async (req, { user }) => {
  if (!process.env.OPENAI_API_KEY) return jsonError("Auto captions aren't switched on yet", 503);
  if (!(await checkRateLimit(req, `captions:${user.id}`, 20, 60 * 60_000))) {
    return jsonError("You've made a lot of captions. Try again later.", 429);
  }
  const form = await req.formData().catch(() => null);
  const file = form?.get("file");
  if (!(file instanceof File)) return jsonError("Send the video's sound", 422);
  const type = file.type.split(";")[0];
  if (!TYPES.includes(type)) return jsonError("Unsupported sound type", 415);
  if (file.size > MAX_BYTES) return jsonError("That video is too long for captions", 413);

  const ext = type === "audio/mpeg" ? "mp3" : type.includes("mp4") || type.includes("m4a") ? "m4a" : type.split("/")[1];
  const segments = await generateCaptions(Buffer.from(await file.arrayBuffer()), `sound.${ext}`, type);
  return jsonOk({ segments: segments ?? [] });
});
