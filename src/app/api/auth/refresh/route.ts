import { NextRequest } from "next/server";
import { z } from "zod";
import { jsonError, jsonOk, checkRateLimit, withErrorHandling } from "@/lib/api";
import { refreshSupabaseSession, supabaseAuthEnabled } from "@/lib/supabase-auth";

const schema = z.object({ refreshToken: z.string().min(1).max(2000) });

// The phone app renews its Supabase session here shortly before the access
// token runs out (Phase 3). The server holds the Supabase key, so the app
// doesn't need one.
export const POST = withErrorHandling(async (req: NextRequest) => {
  if (!(await checkRateLimit(req, "auth-refresh", 30, 60_000))) {
    return jsonError("Too many attempts. Try again in a minute.", 429);
  }
  if (!supabaseAuthEnabled()) return jsonError("Supabase sign-in is off", 404);
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Missing refresh token", 422);

  const result = await refreshSupabaseSession(parsed.data.refreshToken);
  if (result === "refused") return jsonError("Session expired. Please sign in again.", 401);
  if (!result) return jsonError("Couldn't renew the session. Try again.", 503);
  return jsonOk({ supabase: result });
});
