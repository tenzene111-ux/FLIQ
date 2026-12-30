import type { NextRequest } from "next/server";
import { jsonError, withAuth } from "@/lib/api";
import { family } from "@/lib/family-handlers";
import { rateLimit } from "@/lib/rate-limit";
import { send } from "@/lib/route-reply-next";

// Family Pairing (/api/family/...), see src/lib/family-handlers.ts.
const route = withAuth<{ path?: string[] }>(async (req: NextRequest, { user, params }) => {
  const path = params.path ?? [];
  // Codes are guessed far less often than this; usage comes twice a minute.
  const codes = path[0] === "join" || (path[0] === "code" && path.length === 2);
  const { ok } = await rateLimit(`family${codes ? "-code" : ""}:${user.id}`, codes ? 10 : 60, 60_000);
  if (!ok) return jsonError("You're doing that too fast. Try again in a bit.", 429);
  const body = req.method === "POST" || req.method === "PATCH" ? await req.json().catch(() => null) : null;
  return send(await family(req.method, path, user.id, body));
});
export { route as GET, route as POST, route as PATCH, route as DELETE };
