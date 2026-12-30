import { withAuth } from "@/lib/api";
import { removeCapsuleItem } from "@/lib/capsule-handlers";
import { send } from "@/lib/route-reply-next";

// DELETE /api/capsules/:id/items/:itemId — takes something back out.
export const DELETE = withAuth<{ id: string; itemId: string }>(async (_req, { user, params }) =>
  send(await removeCapsuleItem(user.id, params.id, params.itemId)),
);
