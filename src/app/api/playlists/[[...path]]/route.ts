import type { NextRequest } from "next/server";
import { getCurrentUser } from "@/lib/auth";
import { checkRateLimit, jsonError, withErrorHandling } from "@/lib/api";
import { send } from "@/lib/route-reply-next";
import { playlistRateLimit, playlists } from "@/lib/playlist-handlers";

// Creators' playlists (/api/playlists/...). The handlers are shared with the
// AWS API (src/lib/playlist-handlers.ts).
const route = withErrorHandling<{ path?: string[] }>(async (req: NextRequest, { params }) => {
  const user = await getCurrentUser();
  if (user && user.status !== "active") return jsonError("Account is not active", 403);
  const limit = user ? playlistRateLimit(req.method, user.id) : null;
  if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
    return jsonError("You're doing that too fast. Try again in a bit.", 429);
  }
  const body = req.method === "GET" || req.method === "DELETE" ? null : await req.json().catch(() => null);
  return send(await playlists(req.method, params.path ?? [], user?.id ?? null, body));
});
export { route as GET, route as POST, route as PATCH, route as DELETE };
