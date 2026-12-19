import { withAuth, jsonError, checkRateLimit } from "@/lib/api";
import { pickChoice } from "@/lib/choice-handlers";
import { send } from "@/lib/route-reply-next";

/** POST { choiceId }: the viewer tapped a choice; returns everyone's picks. */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!(await checkRateLimit(req, `choice-pick:${user.id}`, 300, 60 * 60 * 1000))) {
    return jsonError("Slow down a little.", 429);
  }
  return send(await pickChoice(user.id, params.id, await req.json().catch(() => null)));
});
