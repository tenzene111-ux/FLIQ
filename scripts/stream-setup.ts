/**
 * One-time setup for adaptive streaming (Cloudflare Stream).
 *
 *   npx tsx scripts/stream-setup.ts webhook   # registers /api/webhooks/stream, prints the secret
 *   npx tsx scripts/stream-setup.ts backfill  # sends existing videos to Stream, refreshes pending ones
 *
 * Needs CLOUDFLARE_ACCOUNT_ID, CLOUDFLARE_STREAM_TOKEN, NEXT_PUBLIC_APP_URL
 * and (for backfill) DATABASE_URL in the environment — e.g. after
 * `vercel env pull .env`.
 */
import { prisma } from "../src/lib/db";
import { isStreamEnabled, sendToStream, refreshStreamStatus } from "../src/lib/video-stream";

async function registerWebhook() {
  const app = process.env.NEXT_PUBLIC_APP_URL;
  if (!app) throw new Error("Set NEXT_PUBLIC_APP_URL to your live site, e.g. https://fliq-beta.vercel.app");
  const res = await fetch(`https://api.cloudflare.com/client/v4/accounts/${process.env.CLOUDFLARE_ACCOUNT_ID}/stream/webhook`, {
    method: "PUT",
    headers: { Authorization: `Bearer ${process.env.CLOUDFLARE_STREAM_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({ notificationUrl: new URL("/api/webhooks/stream", app).toString() }),
  });
  const body = await res.json();
  if (!body.success) throw new Error(JSON.stringify(body.errors));
  console.log("Webhook registered. Add this to your Vercel environment variables:");
  console.log(`CLOUDFLARE_STREAM_WEBHOOK_SECRET=${body.result.secret}`);
}

async function backfill() {
  const videos = await prisma.video.findMany({
    where: { postType: "video", status: "published", videoUrl: { not: null }, hlsUrl: null },
    select: { id: true, streamUid: true },
    orderBy: { createdAt: "desc" },
  });
  console.log(`${videos.length} videos without an adaptive stream`);
  for (const v of videos) {
    if (v.streamUid) await refreshStreamStatus(v.id).catch((e) => console.error(v.id, e.message));
    else await sendToStream(v.id);
  }
  console.log("Done. Newly sent videos finish encoding within a few minutes; run again to pick up any missed webhooks.");
}

async function main() {
  if (!isStreamEnabled()) throw new Error("Set CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_STREAM_TOKEN first");
  const cmd = process.argv[2];
  if (cmd === "webhook") await registerWebhook();
  else if (cmd === "backfill") await backfill();
  else console.log("Usage: npx tsx scripts/stream-setup.ts <webhook|backfill>");
}

main()
  .catch((e) => {
    console.error(e);
    process.exitCode = 1;
  })
  .finally(() => prisma.$disconnect());
