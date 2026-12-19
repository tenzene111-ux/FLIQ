import { NextRequest, NextResponse } from "next/server";
import { prisma } from "@/lib/db";
import { checkRateLimit } from "@/lib/api";
import { finishDirectUpload, isStreamEnabled, refreshStreamStatus, verifyStreamWebhook } from "@/lib/video-stream";

// Cloudflare Stream calls this when a video finishes encoding (or fails).
//
// With CLOUDFLARE_STREAM_WEBHOOK_SECRET set, only signed calls are accepted.
// Without it (Admin → Services → Cloudflare Stream → "Check it works" connects
// the webhook but can't store the secret), a call is only a hint: nothing in
// it is trusted, and the video's real state is read back from Cloudflare with
// our own key. A fake call can at most make us re-check a video early.
export async function POST(req: NextRequest) {
  if (!isStreamEnabled()) return NextResponse.json({ error: "Stream not configured" }, { status: 400 });
  const secret = process.env.CLOUDFLARE_STREAM_WEBHOOK_SECRET;
  const rawBody = await req.text();
  if (secret && !verifyStreamWebhook(rawBody, req.headers.get("webhook-signature"), secret)) {
    return NextResponse.json({ error: "Invalid signature" }, { status: 400 });
  }
  if (!secret && !(await checkRateLimit(req, "stream-webhook", 120, 60_000))) {
    return NextResponse.json({ error: "Too many requests" }, { status: 429 });
  }

  let uid: string | undefined;
  try {
    uid = (JSON.parse(rawBody) as { uid?: unknown }).uid as string | undefined;
  } catch {
    return NextResponse.json({ error: "Bad request" }, { status: 400 });
  }
  if (typeof uid !== "string" || !uid || uid.length > 64) return NextResponse.json({ ok: true });

  const video = await prisma.video.findFirst({ where: { streamUid: uid }, select: { id: true, status: true, hlsUrl: true } });
  if (!video) return NextResponse.json({ ok: true });

  try {
    // A direct upload waiting to go live (Phase 4): publish it if Stream is done.
    if (video.status === "processing") await finishDirectUpload(video.id);
    // An older video sent to Stream after upload: switch it to the adaptive stream.
    else if (!video.hlsUrl) await refreshStreamStatus(video.id);
  } catch (err) {
    console.error(`[stream] webhook couldn't update ${video.id}`, err);
  }
  return NextResponse.json({ ok: true });
}
