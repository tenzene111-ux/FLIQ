import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { checkChoices, deleteStoryClips, loadStory, recordPick, recordProgress, saveChoices, storyAnalytics } from "./choices.js";
import { pickSchema, progressSchema, saveSchema, watchableStory } from "./choice-routes.js";

// FLIQ CHOICE request handlers, shared by the website's /api/videos/:id/choices
// routes and the AWS API's choices controller. Rate limits stay with each server.

/**
 * GET: the story this video is part of (its first video, the clips, the
 * choices with how many people picked each, scene timing, and where the
 * viewer got to). 404 when it's not in a story or the viewer can't see it.
 */
export async function getStory(viewerId: string | null, videoId: string): Promise<Reply> {
  const root = await watchableStory(videoId, viewerId);
  if (!root) return fail("There's no story here", 404);
  const story = await loadStory(root.id, viewerId);
  if (!story) return fail("There's no story here", 404);
  return ok({ story });
}

/**
 * PUT: the creator saves the choices and scene settings of the story that
 * starts at this video (one of their published videos). An empty list of
 * choices removes the story.
 */
export async function saveStory(userId: string, videoId: string, input: unknown): Promise<Reply> {
  const video = await prisma.video.findUnique({
    where: { id: videoId },
    select: { id: true, userId: true, status: true, postType: true },
  });
  if (!video || video.userId !== userId) return fail("Video not found", 404);
  if (video.status !== "published" || video.postType !== "video") {
    return fail("A story starts from one of your posted videos.", 422);
  }
  const parsed = saveSchema.safeParse(input);
  if (!parsed.success) return fail("Those choices don't look right.", 422);
  const checked = await checkChoices(video.id, userId, parsed.data.choices, parsed.data.scenes);
  if (!checked.ok) return fail(checked.error, 422);
  await saveChoices(video.id, userId, checked.choices, checked.scenes);
  return ok({ story: await loadStory(video.id, userId) });
}

/** DELETE: the creator removes the story (its own "branch" clips go too). */
export async function removeStory(userId: string, videoId: string): Promise<Reply> {
  const video = await prisma.video.findUnique({ where: { id: videoId }, select: { id: true, userId: true } });
  if (!video || video.userId !== userId) return fail("Video not found", 404);
  await deleteStoryClips(video.id, userId);
  await prisma.$transaction([
    prisma.choiceEdge.deleteMany({ where: { rootVideoId: video.id } }),
    prisma.choiceScene.deleteMany({ where: { rootVideoId: video.id } }),
    prisma.choiceProgress.deleteMany({ where: { rootVideoId: video.id } }),
  ]);
  return ok({ ok: true });
}

/**
 * POST { choiceId }: the viewer tapped a choice. Saves it (counted once per
 * person) and their progress, and returns how everyone picked at that point.
 */
export async function pickChoice(userId: string, videoId: string, input: unknown): Promise<Reply> {
  const parsed = pickSchema.safeParse(input);
  if (!parsed.success) return fail("Pick a choice.", 422);
  const root = await watchableStory(videoId, userId);
  if (!root) return fail("There's no story here", 404);
  const result = await recordPick(root.id, userId, parsed.data.choiceId);
  if (!result) return fail("That choice isn't in this story", 404);
  return ok(result);
}

/**
 * POST { action: start | restart | end, videoId? }: saves where the viewer is
 * in the story, so they can carry on later, and whether they finished it.
 */
export async function saveProgress(userId: string, videoId: string, input: unknown): Promise<Reply> {
  const parsed = progressSchema.safeParse(input);
  if (!parsed.success) return fail("That doesn't look right.", 422);
  const root = await watchableStory(videoId, userId);
  if (!root) return fail("There's no story here", 404);
  const saved = await recordProgress(root.id, userId, parsed.data.action, parsed.data.videoId);
  if (!saved) return fail("That clip isn't an ending of this story.", 422);
  return ok({
    progress: {
      currentVideoId: saved.currentVideoId,
      path: saved.path,
      completedAt: saved.completedAt?.toISOString() ?? null,
      endingVideoId: saved.endingVideoId,
    },
  });
}

/** GET: the creator's numbers for the story that starts at this video. */
export async function getStoryAnalytics(userId: string, videoId: string): Promise<Reply> {
  const video = await prisma.video.findUnique({ where: { id: videoId }, select: { id: true, userId: true } });
  if (!video || video.userId !== userId) return fail("Video not found", 404);
  return ok({ analytics: await storyAnalytics(video.id) });
}
