import { withAuth } from "@/lib/api";
import { getStoryAnalytics } from "@/lib/choice-handlers";
import { send } from "@/lib/route-reply-next";

/** GET: the creator's numbers for the story that starts at this video. */
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => send(await getStoryAnalytics(user.id, params.id)));
