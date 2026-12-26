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

const API = () => (process.env.CLOUDFLARE_API_BASE || "https://api.cloudflare.com/client/v4").replace(/\/+$/, "");

export function isStreamEnabled() {
  return Boolean(process.env.CLOUDFLARE_ACCOUNT_ID && process.env.CLOUDFLARE_STREAM_TOKEN);
}

type StreamVideo = {
  uid: string;
  readyToStream: boolean;
  playback?: { hls?: string; dash?: string };
  status?: { state?: string; errorReasonText?: string };
  creator?: string | null;
  meta?: Record<string, unknown>;
  duration?: number;
  thumbnail?: string;
};

async function streamFetch<T = StreamVideo>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(`${API()}/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}/stream${path}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${process.env.CLOUDFLARE_STREAM_TOKEN}`,
      "Content-Type": "application/json",
      ...init?.headers,
    },
  });
  const body = (await res.json().catch(() => null)) as { success?: boolean; result?: T; errors?: unknown } | null;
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

// ---------------------------------------------------------------------------
// Direct uploads (Phase 4): the phone or browser sends the video straight to
// Cloudflare Stream, so it never passes through the website. The post waits
// in status "processing" until Stream has encoded it, then switches to the
// status the creator chose (see finishDirectUpload).

export const MAX_DIRECT_VIDEO_SECONDS = 10 * 60;

/** A one-time link the caller POSTs the video file to (form field "file", up to 200 MB). */
export async function createDirectUpload(userId: string) {
  const result = await streamFetch<{ uploadURL: string; uid: string }>("/direct_upload", {
    method: "POST",
    body: JSON.stringify({
      maxDurationSeconds: MAX_DIRECT_VIDEO_SECONDS,
      creator: userId,
      meta: { fliqUserId: userId },
      expiry: new Date(Date.now() + 60 * 60_000).toISOString(),
    }),
  });
  return { uploadUrl: result.uploadURL, uid: result.uid };
}

/** The Stream video if it was uploaded by this user, else null. */
export async function ownStreamVideo(uid: string, userId: string) {
  if (!/^[a-z0-9]{32}$/i.test(uid)) return null;
  try {
    const video = await streamFetch(`/${uid}`);
    const owner = video.creator ?? (video.meta?.fliqUserId as string | undefined);
    return owner === userId ? video : null;
  } catch {
    return null;
  }
}

/** Asks Stream for an MP4 copy (for downloads, duets and reusable sounds); returns its future URL. */
async function requestMp4(uid: string) {
  try {
    const result = await streamFetch<{ default?: { url?: string } }>(`/${uid}/downloads`, { method: "POST" });
    return result.default?.url ?? null;
  } catch (err) {
    console.error(`[stream] couldn't request an MP4 for ${uid}`, err);
    return null;
  }
}

/**
 * Finishes a direct upload once Stream has encoded it: fills in the playback
 * addresses and publishes the post (status "processing" → the status the
 * creator picked). Returns the video's status afterwards. Safe to call again
 * and again (webhook, the uploader's status checks, the backfill script).
 */
export async function finishDirectUpload(videoId: string, known?: StreamVideo) {
  const video = await prisma.video.findUnique({
    where: { id: videoId },
    select: { id: true, status: true, streamUid: true, publishOnReady: true, videoUrl: true, thumbnailUrl: true },
  });
  if (!video?.streamUid) return video?.status ?? null;
  if (video.status !== "processing") return video.status;
  const stream: StreamVideo = known ?? (await streamFetch<StreamVideo>(`/${video.streamUid}`));
  if (stream.status?.state === "error") {
    await prisma.video.update({ where: { id: video.id }, data: { status: "failed" } });
    return "failed";
  }
  if (!stream.readyToStream || !stream.playback?.hls) return "processing";

  const mp4 = video.videoUrl ?? (await requestMp4(video.streamUid));
  const target = video.publishOnReady && ["draft", "branch", "scheduled"].includes(video.publishOnReady) ? video.publishOnReady : "published";
  // Only one caller gets to publish (the webhook and a status check can race).
  const { count } = await prisma.video.updateMany({
    where: { id: video.id, status: "processing" },
    data: {
      status: target,
      publishOnReady: null,
      hlsUrl: stream.playback.hls,
      videoUrl: mp4,
      ...(stream.thumbnail && !video.thumbnailUrl ? { thumbnailUrl: stream.thumbnail } : {}),
      ...(stream.duration && stream.duration > 0 ? { duration: Math.max(1, Math.round(stream.duration)) } : {}),
    },
  });
  if (count === 1 && target === "published") {
    const { afterPublish } = await import("@/lib/publish");
    await afterPublish(video.id, { moderate: true });
  }
  // A CHOICE clip doesn't go to followers, but is still safety-checked.
  if (count === 1 && target === "branch") {
    const { moderateNewPost } = await import("@/lib/moderation");
    await moderateNewPost(video.id).catch(() => {});
  }
  return target;
}

/**
 * Finishes every direct upload still waiting as "processing" (oldest first).
 * A safety net for posts whose uploader closed the page before Stream was done
 * and when the Stream webhook isn't connected. Used by Admin → Services.
 */
export async function finishPendingUploads(limit = 25) {
  const pending = await prisma.video.findMany({
    where: { status: "processing", streamUid: { not: null } },
    select: { id: true },
    orderBy: { createdAt: "asc" },
    take: limit,
  });
  const result = { published: 0, waiting: 0, failed: 0 };
  for (const v of pending) {
    const status = await finishDirectUpload(v.id).catch((err) => {
      console.error(`[stream] couldn't finish ${v.id}`, err);
      return "processing";
    });
    if (status === "failed") result.failed++;
    else if (status === "processing") result.waiting++;
    else result.published++;
  }
  return result;
}

/**
 * Points Cloudflare Stream's "video is ready" webhook at this site. Safe to
 * repeat (Cloudflare keeps one webhook per account). Returns the signing secret
 * Cloudflare hands back, so it can be added as CLOUDFLARE_STREAM_WEBHOOK_SECRET.
 */
export async function connectStreamWebhook(): Promise<{ url: string; secret: string | null }> {
  const app = process.env.NEXT_PUBLIC_APP_URL;
  if (!app) throw new Error("Set NEXT_PUBLIC_APP_URL to your live site first");
  const url = new URL("/api/webhooks/stream", app).toString();
  const result = await streamFetch<{ notificationUrl?: string; secret?: string }>("/webhook", {
    method: "PUT",
    body: JSON.stringify({ notificationUrl: url }),
  });
  return { url: result.notificationUrl ?? url, secret: result.secret ?? null };
}
