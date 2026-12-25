import { AwsClient } from "aws4fetch";
import { nanoid } from "nanoid";

/**
 * Cloudflare R2 (Phase 4): pictures go straight from the phone or browser to
 * R2 with a short-lived signed upload link, so they never pass through the
 * website (whose requests are capped at ~4.5 MB on Vercel). The server can
 * also write to R2 itself (STORAGE_PROVIDER=r2, see src/lib/storage.ts).
 *
 * Env (Cloudflare dashboard → R2):
 *   R2_ACCOUNT_ID         — or CLOUDFLARE_ACCOUNT_ID
 *   R2_ACCESS_KEY_ID      — R2 → Manage API tokens → Create (Object Read & Write)
 *   R2_SECRET_ACCESS_KEY  — shown once with the token
 *   R2_BUCKET             — bucket name, e.g. fliq-media
 *   R2_PUBLIC_URL         — the bucket's public address (r2.dev or a custom domain)
 */

function config() {
  const accountId = process.env.R2_ACCOUNT_ID || process.env.CLOUDFLARE_ACCOUNT_ID || "";
  return {
    accountId,
    accessKeyId: process.env.R2_ACCESS_KEY_ID || "",
    secretAccessKey: process.env.R2_SECRET_ACCESS_KEY || "",
    bucket: process.env.R2_BUCKET || "",
    publicUrl: (process.env.R2_PUBLIC_URL || "").replace(/\/+$/, ""),
    // Tests point this at a stand-in; normally it's derived from the account.
    endpoint: (process.env.R2_ENDPOINT || (accountId ? `https://${accountId}.r2.cloudflarestorage.com` : "")).replace(/\/+$/, ""),
  };
}

export function isR2Enabled() {
  const c = config();
  return Boolean(c.endpoint && c.accessKeyId && c.secretAccessKey && c.bucket && c.publicUrl);
}

let client: { key: string; aws: AwsClient } | null = null;
function aws() {
  const c = config();
  const key = `${c.accessKeyId}:${c.secretAccessKey}`;
  if (!client || client.key !== key) {
    client = { key, aws: new AwsClient({ accessKeyId: c.accessKeyId, secretAccessKey: c.secretAccessKey, service: "s3", region: "auto" }) };
  }
  return client.aws;
}

const encodeKey = (key: string) => key.split("/").map(encodeURIComponent).join("/");

function objectUrl(key: string) {
  const c = config();
  return `${c.endpoint}/${c.bucket}/${encodeKey(key)}`;
}

/** The public address an object will have once uploaded. */
export function r2PublicUrl(key: string) {
  return `${config().publicUrl}/${encodeKey(key)}`;
}

/** True when a URL points at one of this user's uploads in the given folder. */
export function isOwnR2Upload(url: string, folder: string, userId: string) {
  if (!isR2Enabled()) return false;
  const prefix = `${config().publicUrl}/${folder}/${userId}/`;
  return url.startsWith(prefix) && !url.slice(prefix.length).includes("/") && !url.includes("..");
}

const EXT: Record<string, string> = {
  "image/png": "png",
  "image/jpeg": "jpg",
  "image/webp": "webp",
  "image/gif": "gif",
  // Story videos (short clips straight from the phone app).
  "video/mp4": "mp4",
  "video/quicktime": "mov",
  "video/webm": "webm",
  "video/x-m4v": "m4v",
  // Sounds people upload (the phone app sends AAC in an .m4a).
  "audio/mp4": "m4a",
  "audio/x-m4a": "m4a",
  "audio/aac": "aac",
  "audio/mpeg": "mp3",
  "audio/wav": "wav",
  "audio/x-wav": "wav",
  "audio/ogg": "ogg",
  "audio/webm": "weba",
  "audio/flac": "flac",
  "audio/amr": "amr",
  "audio/3gpp": "3gp",
};

export type SignedUpload = { uploadUrl: string; publicUrl: string; key: string; contentType: string; expiresIn: number };

/**
 * A signed link that lets the caller PUT one file of exactly this type into
 * folder/<userId>/<random>.<ext> for the next 10 minutes.
 */
export async function signImageUpload(folder: string, userId: string, contentType: string): Promise<SignedUpload> {
  const ext = EXT[contentType] ?? "jpg";
  const key = `${folder}/${userId}/${nanoid(16)}.${ext}`;
  const expiresIn = 600;
  const signed = await aws().sign(
    new Request(`${objectUrl(key)}?X-Amz-Expires=${expiresIn}`, { method: "PUT", headers: { "Content-Type": contentType } }),
    { aws: { signQuery: true, allHeaders: true } },
  );
  return { uploadUrl: signed.url.toString(), publicUrl: r2PublicUrl(key), key, contentType, expiresIn };
}

/** Deletes one of our own uploads by its public address. Best effort. */
export async function deleteR2Upload(url: string) {
  if (!isR2Enabled()) return;
  const prefix = `${config().publicUrl}/`;
  if (!url.startsWith(prefix) || url.includes("..")) return;
  const key = decodeURIComponent(url.slice(prefix.length));
  await aws()
    .fetch(objectUrl(key), { method: "DELETE" })
    .catch(() => undefined);
}

/** Reads an object back through the API, or null if it isn't there. */
export async function getFromR2(key: string): Promise<Buffer | null> {
  const signed = await aws().sign(objectUrl(key), { method: "GET" });
  const res = await fetch(signed.url, { headers: signed.headers, cache: "no-store" });
  if (res.status === 404) return null;
  if (!res.ok) throw new Error(`R2 read failed (${res.status})`);
  return Buffer.from(await res.arrayBuffer());
}

/** Server-side upload (avatars, covers and the like). `name` replaces the random file name. */
export async function putToR2(buffer: Buffer, opts: { folder: string; ext: string; contentType: string; name?: string }) {
  const key = `${opts.folder}/${opts.name ?? nanoid(12)}.${opts.ext}`;
  const headers = { "Content-Type": opts.contentType };
  // Signed first, then sent with a plain fetch: aws().fetch passes a Request,
  // and Next.js then sends its body without a Content-Length, which R2 refuses (411).
  const signed = await aws().sign(objectUrl(key), { method: "PUT", headers });
  const send = () => fetch(signed.url, { method: "PUT", headers: signed.headers, body: new Uint8Array(buffer), cache: "no-store" });
  let res = await send();
  if (res.status >= 500 || res.status === 429) res = await send();
  if (!res.ok) {
    const reason = (await res.text().catch(() => "")).match(/<Code>([^<]{1,60})<\/Code>/)?.[1];
    throw new Error(`R2 upload failed (${res.status}${reason ? ` ${reason}` : ""})`);
  }
  return { url: r2PublicUrl(key), key };
}
