import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { afterPublish } from "./publish.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { serializeVideo, videoInclude } from "./serialize.js";

// Scheduled posts (TikTok's "Schedule video"). A post made with POST
// /api/videos and a scheduledFor time waits with status "scheduled", which no
// feed, profile or search shows. The AWS API's timer publishes it when the time comes.
//   GET   /scheduled-posts               your waiting posts, soonest first
//   PATCH /scheduled-posts/:id           { scheduledFor } picks another time
//   POST  /scheduled-posts/:id/publish   posts it now
// Deleting one is DELETE /api/videos/:id, like any other post.

/** How far ahead a post can be scheduled. */
export const MAX_SCHEDULE_DAYS = 30;

/** Reads a scheduled time. A time in the past is fine here; the caller decides what that means. */
export function parseScheduleTime(raw: unknown): { date: Date } | { error: string } {
  const parsed = z.iso.datetime({ offset: true }).safeParse(raw);
  if (!parsed.success) return { error: "Pick a valid time" };
  const date = new Date(parsed.data);
  // An extra day of slack, so time zones and slow uploads don't trip it.
  if (date.getTime() > Date.now() + (MAX_SCHEDULE_DAYS + 1) * 86_400_000) {
    return { error: `You can schedule up to ${MAX_SCHEDULE_DAYS} days ahead` };
  }
  return { date };
}

/** Publishes one waiting post. Returns false if it was already published (or never scheduled). */
async function publishScheduled(id: string) {
  // Only one caller gets to publish it. createdAt becomes the time it went
  // out, so it shows up in feeds and on the profile as a new post.
  const { count } = await prisma.video.updateMany({
    where: { id, status: "scheduled" },
    data: { status: "published", scheduledFor: null, createdAt: new Date() },
  });
  if (count !== 1) return false;
  await afterPublish(id, { moderate: true });
  const video = await prisma.video.findUnique({
    where: { id },
    select: { userId: true, status: true, replyToComment: { select: { userId: true } } },
  });
  const commenter = video?.replyToComment?.userId;
  if (video && video.status === "published" && commenter && commenter !== video.userId) {
    await prisma.notification.create({ data: { recipientId: commenter, actorId: video.userId, type: "video_reply", videoId: id } });
  }
  return true;
}

/** Publishes every scheduled post whose time has come. Run by the AWS API's timer. */
export async function publishDuePosts() {
  const due = await prisma.video.findMany({
    where: { status: "scheduled", scheduledFor: { lte: new Date() }, user: { status: "active" } },
    select: { id: true },
    orderBy: { scheduledFor: "asc" },
    take: 50,
  });
  let published = 0;
  for (const v of due) {
    try {
      if (await publishScheduled(v.id)) published++;
    } catch (err) {
      console.error(`[schedule] couldn't publish ${v.id}`, err);
    }
  }
  return published;
}

/** Waiting posts: ready ones, and ones Cloudflare is still encoding. */
const waiting = { OR: [{ status: "scheduled" }, { status: "processing", publishOnReady: "scheduled" }] };

export async function scheduledPosts(method: string, path: string[], me: string, body: unknown): Promise<Reply> {
  if (path.length === 0 && method === "GET") {
    const rows = await prisma.video.findMany({
      where: { userId: me, ...waiting },
      include: videoInclude(me),
      orderBy: { scheduledFor: "asc" },
      take: 100,
    });
    return ok({ videos: rows.map((v) => serializeVideo(v)) });
  }

  const [id, action] = path;
  const changing = (path.length === 1 && method === "PATCH") || (path.length === 2 && action === "publish" && method === "POST");
  if (!changing) return fail("Not found", 404);
  const video = await prisma.video.findFirst({ where: { id, userId: me, ...waiting }, select: { id: true, status: true } });
  if (!video) return fail("Scheduled post not found", 404);

  if (method === "PATCH") {
    const at = parseScheduleTime((body as { scheduledFor?: unknown } | null)?.scheduledFor);
    if ("error" in at) return fail(at.error, 422);
    if (at.date.getTime() <= Date.now()) return fail("Pick a time in the future", 422);
    const { count } = await prisma.video.updateMany({ where: { id, ...waiting }, data: { scheduledFor: at.date } });
    if (!count) return fail("This post has already gone out", 409);
    return ok({ scheduledFor: at.date.toISOString() });
  }

  // Post now. One that's still encoding goes out as soon as it's ready.
  if (video.status === "processing") {
    const { count } = await prisma.video.updateMany({
      where: { id, status: "processing" },
      data: { publishOnReady: "published", scheduledFor: null },
    });
    if (count) return ok({ status: "processing" });
  }
  await publishScheduled(id);
  return ok({ status: "published" });
}
