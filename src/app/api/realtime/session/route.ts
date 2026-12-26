import { NextRequest } from "next/server";
import { cookies } from "next/headers";
import { prisma } from "@/lib/db";
import { jsonError, jsonOk, withAuth } from "@/lib/api";
import {
  ensureAuthUser,
  realtimeConfig,
  refreshSupabaseSession,
  sessionForUser,
  softly,
  supabaseAuthEnabled,
  type SupabaseSession,
  verifySupabaseToken,
} from "@/lib/supabase-auth";

// Phase 5: tells an app how to listen for live updates.
//
// Every signed-in person has a private Realtime channel, `user:<authUserId>`.
// The database posts a short signal there when they get a notification or a
// message, or when someone reads their conversation; apps then reload through
// the API. Only the channel's owner can listen (rule in the realtime migration).
//
// The phone app already holds a Supabase session (Phase 3) and only needs the
// address and topic. The website signs in with its own cookie, so for it this
// route also hands out a short-lived Supabase access token, keeping the refresh
// token in an httpOnly cookie so the next call can renew instead of starting over.

const REFRESH_COOKIE = "fliq_rt";

export const GET = withAuth(async (req: NextRequest, { user }) => {
  if (!supabaseAuthEnabled()) return jsonOk({ enabled: false });

  const account = await prisma.user.findUnique({
    where: { id: user.id },
    select: { id: true, email: true, passwordHash: true, emailVerified: true, authUserId: true },
  });
  if (!account) return jsonError("Not authenticated", 401);

  let authUserId = account.authUserId;
  if (!authUserId) {
    const linked = await softly("link account", () => ensureAuthUser(account));
    if (linked === "linked" || linked === "created" || linked === "exists") {
      authUserId = (await prisma.user.findUnique({ where: { id: user.id }, select: { authUserId: true } }))?.authUserId ?? null;
    }
  }
  if (!authUserId) return jsonOk({ enabled: false });

  const { url, key } = realtimeConfig();
  const base = { enabled: true, url, key, topic: `user:${authUserId}` };

  // Phone app: it signs Realtime in with its own session.
  if (req.nextUrl.searchParams.get("token") === "none") return jsonOk(base);

  const store = await cookies();
  let session: SupabaseSession | null = null;
  const saved = store.get(REFRESH_COOKIE)?.value;
  if (saved) {
    const renewed = await softly("renew realtime session", () => refreshSupabaseSession(saved));
    // The cookie may belong to someone who used this browser before.
    if (renewed && renewed !== "refused" && (await verifySupabaseToken(renewed.accessToken)) === authUserId) {
      session = renewed;
    }
  }
  if (!session) {
    const fresh = await softly("open realtime session", () => sessionForUser(account.email));
    if (fresh && (await verifySupabaseToken(fresh.accessToken)) === authUserId) session = fresh;
  }
  if (!session) return jsonError("Live updates are unavailable right now", 503);

  const res = jsonOk({ ...base, accessToken: session.accessToken, expiresAt: session.expiresAt });
  res.cookies.set(REFRESH_COOKIE, session.refreshToken, {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "lax",
    path: "/api/realtime",
    maxAge: 60 * 60 * 24 * 30,
  });
  return res;
});
