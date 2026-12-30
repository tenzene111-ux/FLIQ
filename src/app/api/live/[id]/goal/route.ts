import { withAuth } from "@/lib/api";
import { liveGoal } from "@/lib/live-goals";
import { send } from "@/lib/route-reply-next";

// The host's gift goal in a LIVE. Viewers get it with the room (../stage).
export const PUT = withAuth<{ id: string }>(async (req, { user, params }) => send(await liveGoal("PUT", params.id, user.id, await req.json().catch(() => null))));
export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => send(await liveGoal("DELETE", params.id, user.id, null)));
