import { prisma } from "@/lib/db";
import { getCurrentUser } from "@/lib/auth";
import { withAuth, withErrorHandling, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { checkChoices, deleteStoryClips, loadStory, saveChoices } from "@/lib/choices";
import { saveSchema, watchableStory } from "@/lib/choice-routes";

/**
 * GET: the CHOICE story this video is part of (its first video, the clips,
 * the choices with how many people picked each, scene timing, and where the
 * viewer got to). 404 when it's not in a story or the viewer can't see it.
 */
export const GET = withErrorHandling<{ id: string }>(async (_req, { params }) => {
  const viewer = await getCurrentUser();
  const root = await watchableStory(params.id, viewer?.id ?? null);
  if (!root) return jsonError("There's no story here", 404);
  const story = await loadStory(root.id, viewer?.id ?? null);
  if (!story) return jsonError("There's no story here", 404);
  return jsonOk({ story });
});

/**
 * PUT: the creator saves the choices and scene settings of the story that
 * starts at this video (one of their published videos). An empty list of
 * choices removes the story.
 */
export const PUT = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!(await checkRateLimit(req, `choice-save:${user.id}`, 60, 60 * 60 * 1000))) {
    return jsonError("You're saving too fast. Try again in a bit.", 429);
  }
  const video = await prisma.video.findUnique({
    where: { id: params.id },
    select: { id: true, userId: true, status: true, postType: true },
  });
  if (!video || video.userId !== user.id) return jsonError("Video not found", 404);
  if (video.status !== "published" || video.postType !== "video") {
    return jsonError("A story starts from one of your posted videos.", 422);
  }
  const parsed = saveSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Those choices don't look right.", 422);
  const checked = await checkChoices(video.id, user.id, parsed.data.choices, parsed.data.scenes);
  if (!checked.ok) return jsonError(checked.error, 422);
  await saveChoices(video.id, user.id, checked.choices, checked.scenes);
  return jsonOk({ story: await loadStory(video.id, user.id) });
});

/** DELETE: the creator removes the story (its own "branch" clips go too). */
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const video = await prisma.video.findUnique({ where: { id: params.id }, select: { id: true, userId: true } });
  if (!video || video.userId !== user.id) return jsonError("Video not found", 404);
  await deleteStoryClips(video.id, user.id);
  await prisma.$transaction([
    prisma.choiceEdge.deleteMany({ where: { rootVideoId: video.id } }),
    prisma.choiceScene.deleteMany({ where: { rootVideoId: video.id } }),
    prisma.choiceProgress.deleteMany({ where: { rootVideoId: video.id } }),
  ]);
  return jsonOk({ ok: true });
});
