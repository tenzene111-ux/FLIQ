import { withAuth } from "@/lib/api";
import { deleteCapsule, getCapsule, updateCapsule } from "@/lib/capsule-handlers";
import { send } from "@/lib/route-reply-next";

// GET: the capsule (contents only once open). PATCH: the owner changes a
// sealed capsule. DELETE: the owner cancels or deletes it.
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => send(await getCapsule(user.id, params.id)));

export const PATCH = withAuth<{ id: string }>(async (req, { user, params }) =>
  send(await updateCapsule(user.id, params.id, await req.json().catch(() => null))),
);

export const DELETE = withAuth<{ id: string }>(async (_req, { user, params }) => send(await deleteCapsule(user.id, params.id)));
