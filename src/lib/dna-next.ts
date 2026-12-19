import type { NextRequest } from "next/server";
import { getCurrentUser } from "@/lib/auth";
import { checkRateLimit, jsonError, withErrorHandling } from "@/lib/api";
import { send } from "@/lib/route-reply-next";
import type { Reply } from "@/lib/route-reply";
import { dnaRateLimit, type Viewer } from "@/lib/dna-handlers";

// Website side of the FLIQ DNA routes: one catch-all route per area calls
// the shared handlers in src/lib/dna-handlers.ts (the AWS API calls the same).

type Handler = (method: string, path: string[], viewer: Viewer, body: unknown, req: NextRequest) => Promise<Reply>;

export function dnaRoute<P extends { path?: string[] }>(handler: (params: P) => Handler) {
  return withErrorHandling<P>(async (req, { params }) => {
    const user = await getCurrentUser();
    if (user && user.status !== "active") return jsonError("Account is not active", 403);
    const path = params.path ?? [];
    const limit = user ? dnaRateLimit(req.method, path, user.id) : null;
    if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
      return jsonError("You're doing that too fast. Try again in a bit.", 429);
    }
    const body = req.method === "GET" || req.method === "DELETE" ? null : await req.json().catch(() => null);
    const viewer = user ? { id: user.id, isAdmin: user.isAdmin } : null;
    return send(await handler(params)(req.method, path, viewer, body, req));
  });
}
