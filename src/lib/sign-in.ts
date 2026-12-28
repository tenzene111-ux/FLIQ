import type { User } from "@prisma/client";
import { prisma } from "@/lib/db";
import { createSession, isMobileClient, PUBLIC_USER_SELECT } from "@/lib/auth";
import { jsonOk } from "@/lib/api";
import { ensureAuthUser, signInWithSupabase, softly, supabaseAuthEnabled } from "@/lib/supabase-auth";

/** Why this account can't sign in, or null. */
export function signInBlock(user: { status: string }) {
  if (user.status === "banned") return "This account has been banned.";
  if (user.status === "suspended") return "This account is suspended.";
  return null;
}

/**
 * The last step of signing in, once the person has proved who they are: opens
 * the session. [password] is left out after a 2-step code, because those
 * accounts don't use Supabase sessions (see userIdForAuthUser).
 */
export async function finishSignIn(user: User, password?: string) {
  if (user.status === "deactivated") {
    await prisma.user.update({ where: { id: user.id }, data: { status: "active" } });
  }

  const token = await createSession(user.id);
  const mobile = await isMobileClient();

  // Phase 3: give the account its Supabase Auth twin (same password hash) and,
  // for the phone app, a Supabase session next to the FLIQ token.
  let supabase = null;
  if (supabaseAuthEnabled()) {
    await softly("link account", () => ensureAuthUser(user));
    if (mobile && password) supabase = await softly("sign in", () => signInWithSupabase(user.email, password));
  }

  const safeUser = await prisma.user.findUnique({
    where: { id: user.id },
    select: { ...PUBLIC_USER_SELECT, email: true, emailVerified: true, interests: true, usernameChangedAt: true },
  });

  // The phone app keeps the token itself (it has no browser cookies).
  return jsonOk({ user: safeUser, ...(mobile ? { token, ...(supabase ? { supabase } : {}) } : {}) });
}
