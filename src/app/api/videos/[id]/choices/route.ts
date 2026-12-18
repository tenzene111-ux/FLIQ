import { getCurrentUser } from "@/lib/auth";
import { withAuth, withErrorHandling, jsonError, checkRateLimit } from "@/lib/api";
import { getStory, removeStory, saveStory } from "@/lib/choice-handlers";
import { send } from "@/lib/route-reply-next";

// FLIQ CHOICE: the handlers are shared with the AWS API (src/lib/choice-handlers.ts).

/** GET: the story this video is part of. 404 when none or not allowed. */
export const GET = withErrorHandling<{ id: string }>(async (_req, { params }) => {
  const viewer = await getCurrentUser();
  return send(await getStory(viewer?.id ?? null, params.id));
});

/** PUT: the creator saves the story's choices and scene settings. */
export const PUT = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!(await checkRateLimit(req, `choice-save:${user.id}`, 60, 60 * 60 * 1000))) {
    return jsonError("You're saving too fast. Try again in a bit.", 429);
  }
  return send(await saveStory(user.id, params.id, await req.json().catch(() => null)));
});

/** DELETE: the creator removes the story (its own "branch" clips go too). */
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => send(await removeStory(user.id, params.id)));
