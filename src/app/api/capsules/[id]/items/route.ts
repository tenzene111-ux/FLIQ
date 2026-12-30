import { withAuth } from "@/lib/api";
import { addCapsuleItem } from "@/lib/capsule-handlers";
import { send } from "@/lib/route-reply-next";

// POST /api/capsules/:id/items — adds a note, photo, video or audio clip.
export const POST = withAuth<{ id: string }>(async (req, { user, params }) =>
  send(await addCapsuleItem(user.id, params.id, await req.json().catch(() => null))),
);
