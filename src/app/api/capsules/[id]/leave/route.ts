import { withAuth } from "@/lib/api";
import { leaveCapsule } from "@/lib/capsule-handlers";
import { send } from "@/lib/route-reply-next";

// POST /api/capsules/:id/leave — an invited person takes themselves off.
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => send(await leaveCapsule(user.id, params.id)));
