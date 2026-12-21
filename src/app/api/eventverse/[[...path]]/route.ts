import type { NextRequest } from "next/server";
import { getCurrentUser } from "@/lib/auth";
import { checkRateLimit, jsonError, withErrorHandling } from "@/lib/api";
import { send } from "@/lib/route-reply-next";
import { eventverse, eventverseRateLimit } from "@/lib/eventverse-handlers";

// FLIQ EVENTVERSE: events with several LIVE rooms, registration, tickets,
// polls and questions (/api/eventverse/...). The handlers are shared with the
// AWS API (src/lib/eventverse-handlers.ts).
const route = withErrorHandling<{ path?: string[] }>(async (req: NextRequest, { params }) => {
  const user = await getCurrentUser();
  if (user && user.status !== "active") return jsonError("Account is not active", 403);
  const path = params.path ?? [];
  const limit = user ? eventverseRateLimit(req.method, path, user.id) : null;
  if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
    return jsonError("You're doing that too fast. Try again in a bit.", 429);
  }
  const body = req.method === "GET" || req.method === "DELETE" ? null : await req.json().catch(() => null);
  const viewer = user ? { id: user.id, isAdmin: user.isAdmin } : null;
  const q = req.nextUrl.searchParams;
  return send(await eventverse(req.method, path, viewer, body, { k: q.get("k"), tab: q.get("tab"), room: q.get("room") }));
});
export { route as GET, route as POST, route as PUT, route as PATCH, route as DELETE };
