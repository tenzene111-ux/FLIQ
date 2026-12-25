import { withAdmin, jsonError, jsonOk } from "@/lib/api";
import { getStorage } from "@/lib/storage";
import { GIFT_VIDEO, mp4Size } from "@/lib/gift-video";

// Uploads one file for a gift: its animation (Lottie .json, or a transparent
// gift .mp4 for large and legendary gifts), sound or icon.
// Returns the public address to save on the gift.

const KINDS = {
  // Vercel refuses requests over 4.5 MB.
  animation: { types: ["application/json", "video/mp4"], maxBytes: 4 * 1024 * 1024, ext: "" },
  sound: { types: ["audio/mp4", "audio/x-m4a", "audio/aac", "audio/mpeg"], maxBytes: 2 * 1024 * 1024, ext: "" },
  icon: { types: ["image/png", "image/webp", "image/gif"], maxBytes: 300 * 1024, ext: "" },
} as const;

export const POST = withAdmin(async (req) => {
  const form = await req.formData().catch(() => null);
  const file = form?.get("file");
  const kind = form?.get("kind");
  if (!(file instanceof File)) return jsonError("Choose a file", 422);
  if (kind !== "animation" && kind !== "sound" && kind !== "icon") return jsonError("Unknown file kind", 422);
  const rule = KINDS[kind];

  // Browsers often send .json and .m4a files with an empty or odd type.
  const name = file.name.toLowerCase();
  const type =
    kind === "animation" && name.endsWith(".json") ? "application/json"
    : kind === "animation" && name.endsWith(".mp4") ? "video/mp4"
    : kind === "sound" && name.endsWith(".m4a") ? "audio/mp4"
    : kind === "sound" && name.endsWith(".mp3") ? "audio/mpeg"
    : file.type;
  if (!(rule.types as readonly string[]).includes(type)) {
    return jsonError(kind === "animation" ? "Animations must be Lottie .json files or gift .mp4 videos" : kind === "sound" ? "Sounds must be .m4a or .mp3" : "Icons must be .png, .webp or .gif", 415);
  }
  if (file.size > rule.maxBytes) return jsonError(`That file is too big (limit ${Math.round(rule.maxBytes / 1024)} KB)`, 413);

  const buffer = Buffer.from(await file.arrayBuffer());
  if (type === "video/mp4") {
    // Admin → Gifts converts videos before sending them (src/lib/gift-convert.ts).
    // An ordinary video would show as a solid rectangle over the LIVE.
    const size = mp4Size(buffer);
    if (size?.width !== GIFT_VIDEO.width || size.height !== GIFT_VIDEO.height) {
      return jsonError("That video isn't a transparent gift video. Upload it in Admin → Gifts, which converts it.", 422);
    }
  } else if (kind === "animation") {
    // A Lottie file is JSON with a version, a size and layers.
    const lottie = (() => {
      try {
        return JSON.parse(buffer.toString("utf8")) as { v?: unknown; w?: unknown; h?: unknown; layers?: unknown };
      } catch {
        return null;
      }
    })();
    if (!lottie || typeof lottie.v !== "string" || typeof lottie.w !== "number" || !Array.isArray(lottie.layers)) {
      return jsonError("That .json file isn't a Lottie animation", 422);
    }
  }

  const ext = rule.ext || (type === "application/json" ? "json" : type === "video/mp4" ? "mp4" : type === "audio/mpeg" ? "mp3" : type === "audio/mp4" || type === "audio/x-m4a" || type === "audio/aac" ? "m4a" : type.split("/")[1]);
  try {
    const { url } = await getStorage().upload(buffer, { folder: `gifts/${kind}`, ext, contentType: type });
    return jsonOk({ url });
  } catch (err) {
    // Only admins see this, so say what the storage answered.
    console.error(err);
    return jsonError(`The file storage didn't take the file: ${err instanceof Error ? err.message.slice(0, 200) : "unknown reason"}`, 502);
  }
});
