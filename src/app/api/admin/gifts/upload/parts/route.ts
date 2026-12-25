import { withAdmin, jsonError, jsonOk } from "@/lib/api";
import { GIFT_PART_BYTES, GIFT_VIDEO_MAX_BYTES, isGiftVideoSize, mp4Size } from "@/lib/gift-video";
import { deleteR2Upload, getFromR2, isR2Enabled, putToR2, r2PublicUrl } from "@/lib/r2";

// Gift videos too big for one request (Vercel stops at 4.5 MB):
//   PUT  ?id=…&part=0, 1, …   one part each, as the request body
//   POST { id, parts }        joins them, checks the video and stores it
// Parts wait in R2 in between, because requests don't share memory.

export const maxDuration = 60;

const MAX_PARTS = Math.ceil(GIFT_VIDEO_MAX_BYTES / GIFT_PART_BYTES);
const ID = /^[A-Za-z0-9-]{16,40}$/;
const folder = (adminId: string, id: string) => `gifts/parts/${adminId}/${id}`;
// 501 tells the page to send the file whole instead.
const usable = () => process.env.STORAGE_PROVIDER === "r2" && isR2Enabled();
const storageError = (err: unknown) => {
  console.error(err);
  return jsonError(`The file storage didn't take the file: ${err instanceof Error ? err.message.slice(0, 200) : "unknown reason"}`, 502);
};

export const PUT = withAdmin(async (req, { user }) => {
  if (!usable()) return jsonError("Uploads in parts need R2", 501);
  const query = new URL(req.url).searchParams;
  const id = query.get("id") ?? "";
  const part = Number(query.get("part") ?? NaN);
  if (!ID.test(id) || !Number.isInteger(part) || part < 0 || part >= MAX_PARTS) return jsonError("Bad upload part", 422);
  const body = Buffer.from(await req.arrayBuffer());
  if (!body.length || body.length > GIFT_PART_BYTES) return jsonError("Bad upload part", 413);
  try {
    await putToR2(body, { folder: folder(user.id, id), name: String(part), ext: "part", contentType: "application/octet-stream" });
    return jsonOk({ ok: true });
  } catch (err) {
    return storageError(err);
  }
});

export const POST = withAdmin(async (req, { user }) => {
  if (!usable()) return jsonError("Uploads in parts need R2", 501);
  const { id, parts } = ((await req.json().catch(() => null)) ?? {}) as { id?: unknown; parts?: unknown };
  if (typeof id !== "string" || !ID.test(id) || typeof parts !== "number" || !Number.isInteger(parts) || parts < 1 || parts > MAX_PARTS) {
    return jsonError("Bad upload", 422);
  }
  const keys = Array.from({ length: parts }, (_, i) => `${folder(user.id, id)}/${i}.part`);
  try {
    const got = await Promise.all(keys.map(getFromR2));
    const whole = got.filter((b) => b !== null);
    if (whole.length !== parts) return jsonError("Part of the upload is missing. Try again.", 409);
    const buffer = Buffer.concat(whole);
    if (buffer.length > GIFT_VIDEO_MAX_BYTES) return jsonError("That video is too big", 413);
    if (!isGiftVideoSize(mp4Size(buffer))) {
      return jsonError("That video isn't a transparent gift video. Upload it in Admin → Gifts, which converts it.", 422);
    }
    const { url } = await putToR2(buffer, { folder: "gifts/animation", ext: "mp4", contentType: "video/mp4" });
    return jsonOk({ url });
  } catch (err) {
    return storageError(err);
  } finally {
    await Promise.all(keys.map((key) => deleteR2Upload(r2PublicUrl(key))));
  }
});
