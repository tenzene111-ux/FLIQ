import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { recordProgress } from "@/lib/choices";
import { progressSchema, watchableStory } from "@/lib/choice-routes";

/**
 * POST { action: start | restart | end, videoId? }: saves where the viewer is
 * in the story, so they can carry on later, and whether they finished it.
 */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const parsed = progressSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("That doesn't look right.", 422);
  const root = await watchableStory(params.id, user.id);
  if (!root) return jsonError("There's no story here", 404);
  const saved = await recordProgress(root.id, user.id, parsed.data.action, parsed.data.videoId);
  if (!saved) return jsonError("That clip isn't an ending of this story.", 422);
  return jsonOk({
    progress: {
      currentVideoId: saved.currentVideoId,
      path: saved.path,
      completedAt: saved.completedAt?.toISOString() ?? null,
      endingVideoId: saved.endingVideoId,
    },
  });
});
