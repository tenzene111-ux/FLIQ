import type { NextRequest } from "next/server";
import { checkRateLimit, jsonError, withAuth } from "@/lib/api";
import { fanClubRateLimit, fanClubs } from "@/lib/fan-club-handlers";
import { send } from "@/lib/route-reply-next";

// LIVE Fan Clubs (/api/fan-club/...). The handlers are shared with the AWS API
// (src/lib/fan-club-handlers.ts).
const route = withAuth<{ path?: string[] }>(async (req: NextRequest, { user, params }) => {
  const limit = fanClubRateLimit(req.method, user.id);
  if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
    return jsonError("You're doing that too fast. Try again in a bit.", 429);
  }
  const body = req.method === "PATCH" ? await req.json().catch(() => null) : null;
  return send(await fanClubs(req.method, params.path ?? [], user.id, body));
});
export { route as GET, route as PATCH, route as DELETE };
