import crypto from "crypto";
import jwt from "jsonwebtoken";
import { cookies } from "next/headers";
import { NextRequest, NextResponse } from "next/server";

// Google / Apple sign-in for the phone app. The app opens the website's usual
// /api/auth/google (or apple) in a secure browser tab with ?mobile=<challenge>.
// The website runs the normal OAuth dance; at the end, instead of setting a
// cookie, it sends the browser to fliq://auth?code=… . The app swaps that
// code for its session at POST /api/auth/mobile-exchange, proving it started
// the sign-in with the secret behind <challenge> (like PKCE), so another app
// that grabbed the fliq:// link can't use it.

const JWT_SECRET = process.env.JWT_SECRET || "dev-secret-change-in-production";
const COOKIE = "oauth_mobile";
export const APP_CALLBACK = "fliq://auth";

/** Remembers that this sign-in is for the phone app (call when starting). */
export async function rememberMobileStart(req: NextRequest, sameSiteNone = false) {
  const challenge = req.nextUrl.searchParams.get("mobile");
  const store = await cookies();
  if (!challenge || !/^[A-Za-z0-9_-]{43}$/.test(challenge)) {
    store.delete(COOKIE);
    return;
  }
  store.set(COOKIE, challenge, {
    httpOnly: true,
    secure: sameSiteNone || process.env.NODE_ENV === "production",
    sameSite: sameSiteNone ? "none" : "lax",
    maxAge: 600,
    path: "/",
  });
}

/** The phone app's challenge if this sign-in came from it (and forgets it). */
export async function takeMobileChallenge(): Promise<string | null> {
  const store = await cookies();
  const challenge = store.get(COOKIE)?.value ?? null;
  if (challenge) store.delete(COOKIE);
  return challenge;
}

/** Sends the browser back to the app with a 2-minute sign-in code. */
export function redirectToApp(userId: string, challenge: string, isNew: boolean) {
  const code = jwt.sign({ sub: userId, ch: challenge, new: isNew, typ: "mobile-oauth" }, JWT_SECRET, {
    expiresIn: 120,
  });
  return NextResponse.redirect(`${APP_CALLBACK}?code=${encodeURIComponent(code)}`);
}

/** Sends the browser back to the app with an error (e.g. google_failed). */
export function redirectToAppError(error: string) {
  return NextResponse.redirect(`${APP_CALLBACK}?error=${encodeURIComponent(error)}`);
}

/** Checks a code from redirectToApp against the app's secret; returns who signed in. */
export function verifyMobileCode(code: string, verifier: string): { userId: string; isNew: boolean } | null {
  try {
    const payload = jwt.verify(code, JWT_SECRET) as { sub?: string; ch?: string; new?: boolean; typ?: string };
    if (payload.typ !== "mobile-oauth" || !payload.sub || !payload.ch) return null;
    const expected = crypto.createHash("sha256").update(verifier).digest("base64url");
    const a = Buffer.from(expected);
    const b = Buffer.from(payload.ch);
    if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
    return { userId: payload.sub, isNew: Boolean(payload.new) };
  } catch {
    return null;
  }
}
