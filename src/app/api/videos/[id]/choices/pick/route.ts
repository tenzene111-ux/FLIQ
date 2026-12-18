import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { recordPick } from "@/lib/choices";
import { pickSchema, watchableStory } from "@/lib/choice-routes";

/**
 * POST { choiceId }: the viewer tapped a choice. Saves it (counted once per
 * person) and their progress, and returns how everyone picked at that point.
 */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!(await checkRateLimit(req, `choice-pick:${user.id}`, 300, 60 * 60 * 1000))) {
    return jsonError("Slow down a little.", 429);
  }
  const parsed = pickSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick a choice.", 422);
  const root = await watchableStory(params.id, user.id);
  if (!root) return jsonError("There's no story here", 404);
  const result = await recordPick(root.id, user.id, parsed.data.choiceId);
  if (!result) return jsonError("That choice isn't in this story", 404);
  return jsonOk(result);
});
