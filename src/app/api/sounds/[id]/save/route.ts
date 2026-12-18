import { checkRateLimit, jsonError, withAuth } from "@/lib/api";
import { setSoundSaved } from "@/lib/sound-handlers";
import { send } from "@/lib/route-reply-next";

/** POST adds the sound to your Favorites; DELETE takes it off. */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!(await checkRateLimit(req, `sound-save:${user.id}`, 300, 60 * 60 * 1000))) {
    return jsonError("Slow down a little.", 429);
  }
  return send(await setSoundSaved(user.id, params.id, true));
});

export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => {
  return send(await setSoundSaved(user.id, params.id, false));
});
