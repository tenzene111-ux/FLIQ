import { createHmac, timingSafeEqual } from "crypto";
import { prisma } from "@/lib/db";

/**
 * Adaptive video streaming via Cloudflare Stream.
 *
 * Uploads are still saved to normal storage first, so a post works the
 * moment it's created. When Cloudflare Stream is configured, the file is
 * then handed to Stream (it fetches it by URL), which re-encodes it into
 * small adaptive HLS renditions served from Cloudflare's global network.
 * When encoding finishes, Stream calls /api/webhooks/stream and the video's
 * hlsUrl is filled in; players switch to it automatically and keep using
 * the original file until then (or if Stream is not set up at all).
 *
 * Env:
 *   CLOUDFLARE_ACCOUNT_ID      — Cloudflare dashboard → right sidebar "Account ID"
 *   CLOUDFLARE_STREAM_TOKEN    — API token with "Stream:Edit" permission
 *   CLOUDFLARE_STREAM_WEBHOOK_SECRET — returned when registering the webhook
 *                                (see scripts/stream-setup.mjs)
 *   NEXT_PUBLIC_APP_URL        — public site URL, used to turn relative
 *                                upload paths into URLs Stream can fetch
 */

const API = "https://api.cloudflare.com/client/v4";

export function isStreamEnabled() {
  return Boolean(process.env.CLOUDFLARE_ACCOUNT_ID && process.env.CLOUDFLARE_STREAM_TOKEN);
}

type StreamVideo = {
  uid: string;
  readyToStream: boolean;
  playback?: { hls?: string; dash?: string };
  status?: { state?: string };
};

async function streamFetch(path: string, init?: RequestInit): Promise<StreamVideo> {
  const res = await fetch(`${API}/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}/stream${path}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${process.env.CLOUDFLARE_STREAM_TOKEN}`,
      "Content-Type": "application/json",
      ...init?.headers,
    },
  });
  const body = (await res.json().catch(() => null)) as { success?: boolean; result?: StreamVideo; errors?: unknown } | null;
  if (!res.ok || !body?.success || !body.result) {
    throw new Error(`Cloudflare Stream request failed (${res.status}): ${JSON.stringify(body?.errors ?? body)}`);
  }
  return body.result;
}

function absoluteUrl(url: string) {
  if (/^https?:\/\//.test(url)) return url;
  const base = process.env.NEXT_PUBLIC_APP_URL;
  return base ? new URL(url, base).toString() : null;
}

/**
 * Hands a stored video to Cloudflare Stream for adaptive encoding. Safe to
 * call for any video: does nothing when Stream isn't configured, the post
 * isn't a video, or it was already sent. Never throws — a failure here just
 * means the video keeps playing from its original file.
 */
export async function sendToStream(videoId: string) {
  if (!isStreamEnabled()) return;
  try {
    const video = await prisma.video.findUnique({ where: { id: videoId }, select: { id: true, postType: true, videoUrl: true, streamUid: true } });
    if (!video || video.postType !== "video" || !video.videoUrl || video.streamUid) return;
    const url = absoluteUrl(video.videoUrl);
    if (!url) {
      console.warn(`[stream] skipping ${videoId}: relative video URL and NEXT_PUBLIC_APP_URL is not set`);
      return;
    }
    const result = await streamFetch("/copy", {
      method: "POST",
      body: JSON.stringify({ url, meta: { name: videoId, fliqVideoId: videoId } }),
    });
    await prisma.video.update({
      where: { id: videoId },
      data: { streamUid: result.uid, hlsUrl: result.readyToStream ? result.playback?.hls ?? null : null },
    });
  } catch (err) {
    console.error(`[stream] could not send video ${videoId}`, err);
  }
}

/** Re-checks a video Stream is still encoding (used by the backfill script if webhooks were missed). */
export async function refreshStreamStatus(videoId: string) {
  const video = await prisma.video.findUnique({ where: { id: videoId }, select: { streamUid: true, hlsUrl: true } });
  if (!video?.streamUid || video.hlsUrl) return video?.hlsUrl ?? null;
  const result = await streamFetch(`/${video.streamUid}`);
  if (result.readyToStream && result.playback?.hls) {
    await prisma.video.update({ where: { id: videoId }, data: { hlsUrl: result.playback.hls } });
    return result.playback.hls;
  }
  return null;
}

/**
 * Verifies the `Webhook-Signature: time=<unix>,sig1=<hex>` header Cloudflare
 * Stream sends: sig1 = HMAC-SHA256(secret, `${time}.${rawBody}`). Rejects
 * signatures older than 5 minutes to stop replays.
 */
export function verifyStreamWebhook(rawBody: string, header: string | null, secret: string) {
  if (!header) return false;
  const parts = Object.fromEntries(header.split(",").map((p) => p.split("=", 2) as [string, string]));
  const time = Number(parts.time);
  if (!parts.sig1 || !Number.isFinite(time)) return false;
  if (Math.abs(Date.now() / 1000 - time) > 300) return false;
  const expected = createHmac("sha256", secret).update(`${parts.time}.${rawBody}`).digest("hex");
  const a = Buffer.from(expected);
  const b = Buffer.from(parts.sig1);
  return a.length === b.length && timingSafeEqual(a, b);
}
