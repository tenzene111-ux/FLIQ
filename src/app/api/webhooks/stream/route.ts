import { NextRequest, NextResponse } from "next/server";
import { prisma } from "@/lib/db";
import { finishDirectUpload, verifyStreamWebhook } from "@/lib/video-stream";

// Cloudflare Stream calls this when a video finishes encoding (or fails).
// Only signed requests are trusted; the stored hlsUrl is what players use.
export async function POST(req: NextRequest) {
  const secret = process.env.CLOUDFLARE_STREAM_WEBHOOK_SECRET;
  if (!secret) return NextResponse.json({ error: "Webhook not configured" }, { status: 400 });

  const rawBody = await req.text();
  if (!verifyStreamWebhook(rawBody, req.headers.get("webhook-signature"), secret)) {
    return NextResponse.json({ error: "Invalid signature" }, { status: 400 });
  }

  const event = JSON.parse(rawBody) as {
    uid?: string;
    readyToStream?: boolean;
    playback?: { hls?: string };
    status?: { state?: string; errorReasonText?: string };
  };
  if (!event.uid) return NextResponse.json({ ok: true });

  // A direct upload waiting to go live (Phase 4): publish it now.
  const waiting = await prisma.video.findFirst({ where: { streamUid: event.uid, status: "processing" }, select: { id: true } });
  if (waiting) {
    await finishDirectUpload(waiting.id);
    return NextResponse.json({ ok: true });
  }

  if (event.readyToStream && event.playback?.hls) {
    await prisma.video.updateMany({ where: { streamUid: event.uid }, data: { hlsUrl: event.playback.hls } });
  } else if (event.status?.state === "error") {
    // Leave hlsUrl empty: the video keeps playing from its original file.
    console.error(`[stream] encoding failed for ${event.uid}: ${event.status.errorReasonText ?? "unknown"}`);
  }
  return NextResponse.json({ ok: true });
}
