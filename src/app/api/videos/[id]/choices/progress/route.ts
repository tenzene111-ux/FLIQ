import { withAuth } from "@/lib/api";
import { saveProgress } from "@/lib/choice-handlers";
import { send } from "@/lib/route-reply-next";

/** POST { action: start | restart | end, videoId? }: saves where the viewer is. */
export const POST = withAuth<{ id: string }>(async (req, { user, params }) =>
  send(await saveProgress(user.id, params.id, await req.json().catch(() => null))),
);
