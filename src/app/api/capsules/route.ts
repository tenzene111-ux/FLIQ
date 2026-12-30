import { withAuth, jsonError, checkRateLimit } from "@/lib/api";
import { createCapsule, listCapsules } from "@/lib/capsule-handlers";
import { send } from "@/lib/route-reply-next";

// FLIQ FUTURE: the handlers are shared with the AWS API (src/lib/capsule-handlers.ts).

// GET /api/capsules?box=mine|shared|received|public[&user=username]
export const GET = withAuth(async (req, { user }) => {
  const params = new URL(req.url).searchParams;
  return send(await listCapsules(user.id, params.get("box") ?? "mine", params.get("user")));
});

// POST /api/capsules — seals a new capsule and tells the invited people.
export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, `capsule-create:${user.id}`, 30, 60 * 60_000))) {
    return jsonError("That's a lot of capsules. Try again in a while.", 429);
  }
  return send(await createCapsule(user.id, await req.json().catch(() => null)));
});
