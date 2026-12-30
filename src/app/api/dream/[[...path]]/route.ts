import type { NextRequest } from "next/server";
import { getCurrentUser } from "@/lib/auth";
import { checkRateLimit, jsonError, withErrorHandling } from "@/lib/api";
import { send } from "@/lib/route-reply-next";
import { dream, dreamRateLimit } from "@/lib/dream-handlers";

// FLIQ DREAM: AI stories from a prompt (/api/dream/...). The handlers are
// shared with the AWS API (src/lib/dream-handlers.ts), which also runs the
// generation jobs.
const route = withErrorHandling<{ path?: string[] }>(async (req: NextRequest, { params }) => {
  const user = await getCurrentUser();
  if (user && user.status !== "active") return jsonError("Account is not active", 403);
  const path = params.path ?? [];
  const limit = user ? dreamRateLimit(req.method, path, user.id) : null;
  if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
    return jsonError("You're doing that too fast. Try again in a bit.", 429);
  }
  const body = req.method === "GET" || req.method === "DELETE" ? null : await req.json().catch(() => null);
  const viewer = user ? { id: user.id, isAdmin: user.isAdmin } : null;
  return send(await dream(req.method, path, viewer, body, { k: req.nextUrl.searchParams.get("k") }));
});
export { route as GET, route as POST, route as PUT, route as PATCH, route as DELETE };
