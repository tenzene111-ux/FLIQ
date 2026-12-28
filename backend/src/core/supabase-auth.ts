// Supabase Auth bridge (Phase 3 of the stack move).
//
// FLIQ accounts keep living in the User table; each one gets a matching
// Supabase Auth user (User.authUserId) that carries the same bcrypt password
// hash, so nobody has to reset their password. While the move is under way:
// - sign-in still checks the password here, then makes sure the Supabase user
//   exists and (for the phone app) hands back a Supabase session as well;
// - the website and the API accept both the old FLIQ token and a Supabase
//   access token.
// Everything here is off until SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY and
// SUPABASE_SECRET_KEY are set, and every call fails soft: if Supabase is down,
// people still sign in with the old token.
//
// The API keeps an exact copy in backend/src/core/ (see backend/scripts/check-shared.mjs).
import { createHash, randomBytes } from "node:crypto";
import { createRemoteJWKSet, decodeProtectedHeader, jwtVerify, type JWTVerifyGetKey } from "jose";
import { prisma } from "../prisma/client.js";

function supabaseUrl() {
  return (process.env.SUPABASE_URL || process.env.NEXT_PUBLIC_SUPABASE_URL || "").replace(/\/+$/, "");
}
function publishableKey() {
  return (
    process.env.SUPABASE_PUBLISHABLE_KEY ||
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ||
    process.env.SUPABASE_ANON_KEY ||
    ""
  );
}
function secretKey() {
  return process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY || "";
}

/** What an app needs to open a Realtime connection (both values are public). */
export function realtimeConfig() {
  return { url: supabaseUrl(), key: publishableKey() };
}

/** True when Supabase Auth is set up (all three settings present). */
export function supabaseAuthEnabled() {
  return Boolean(supabaseUrl() && publishableKey() && secretKey());
}

// Supabase's API gateway takes the new keys (sb_publishable_…, sb_secret_…)
// in the apikey header only; the older JWT-style keys also go in Authorization.
function keyHeaders(key: string): Record<string, string> {
  return key.startsWith("eyJ") ? { apikey: key, Authorization: `Bearer ${key}` } : { apikey: key };
}

let jwks: { url: string; get: JWTVerifyGetKey } | null = null;
function keySet(url: string) {
  if (!jwks || jwks.url !== url) {
    jwks = { url, get: createRemoteJWKSet(new URL(`${url}/auth/v1/.well-known/jwks.json`), { cacheMaxAge: 10 * 60_000 }) };
  }
  return jwks.get;
}

/**
 * The Supabase user id in a Supabase access token, or null if the token isn't
 * a valid, unexpired Supabase token for this project. Signing keys (ES256/RS256)
 * are checked against the project's public keys; HS256 tokens only when the
 * project's legacy SUPABASE_JWT_SECRET is set.
 */
export async function verifySupabaseToken(token: string): Promise<string | null> {
  const url = supabaseUrl();
  if (!url || !token) return null;
  try {
    const options = { issuer: `${url}/auth/v1`, audience: "authenticated" };
    const { alg } = decodeProtectedHeader(token);
    let sub: unknown;
    if (alg === "HS256") {
      const legacy = process.env.SUPABASE_JWT_SECRET;
      if (!legacy) return null;
      sub = (await jwtVerify(token, new TextEncoder().encode(legacy), options)).payload.sub;
    } else {
      sub = (await jwtVerify(token, keySet(url), options)).payload.sub;
    }
    return typeof sub === "string" && sub ? sub : null;
  } catch {
    return null;
  }
}

/**
 * The FLIQ user linked to a Supabase user id, if any. Supabase can be signed
 * in to directly with just a password (or an emailed link), so its tokens
 * don't count for accounts with 2-step verification: those use the FLIQ token,
 * which is only handed out after the code.
 */
export async function userIdForAuthUser(authUserId: string): Promise<string | null> {
  const user = await prisma.user.findUnique({
    where: { authUserId },
    select: { id: true, twoStep: { select: { enabledAt: true } } },
  });
  return user && !user.twoStep?.enabledAt ? user.id : null;
}

/** With 2-step verification on, Supabase isn't given the person's password. */
async function keepsPassword(where: { id: string } | { authUserId: string }) {
  const user = await prisma.user.findUnique({ where, select: { twoStep: { select: { enabledAt: true } } } });
  return !user?.twoStep?.enabledAt;
}

/**
 * The Supabase user id FLIQ uses for an existing account: a UUID derived from
 * the FLIQ id, so importing the same account twice can never make two users.
 */
export function authUserIdFor(userId: string) {
  const h = createHash("sha1").update(`fliq-user:${userId}`).digest();
  h[6] = (h[6] & 0x0f) | 0x50;
  h[8] = (h[8] & 0x3f) | 0x80;
  const x = h.subarray(0, 16).toString("hex");
  return `${x.slice(0, 8)}-${x.slice(8, 12)}-${x.slice(12, 16)}-${x.slice(16, 20)}-${x.slice(20, 32)}`;
}

async function adminRequest(method: string, path: string, body?: unknown) {
  const res = await fetch(`${supabaseUrl()}/auth/v1/admin${path}`, {
    method,
    headers: { ...keyHeaders(secretKey()), "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(10_000),
  });
  const data = (await res.json().catch(() => null)) as Record<string, unknown> | null;
  return { ok: res.ok, status: res.status, data };
}

type AuthLinkUser = {
  id: string;
  email: string;
  passwordHash: string | null;
  emailVerified: boolean;
  authUserId: string | null;
};

export type EnsureResult = "linked" | "created" | "exists" | "conflict" | "off";

/**
 * Makes sure this FLIQ account has a Supabase Auth user with the same email
 * and password hash, and records the link. Safe to call again and again.
 * "conflict" means the email already belongs to a different Supabase user
 * (nothing is changed then).
 */
export async function ensureAuthUser(user: AuthLinkUser): Promise<EnsureResult> {
  if (!supabaseAuthEnabled()) return "off";
  if (user.authUserId) return "linked";
  const id = authUserIdFor(user.id);
  const withPassword = user.passwordHash && (await keepsPassword({ id: user.id }));
  const created = await adminRequest("POST", "/users", {
    id,
    email: user.email,
    ...(withPassword ? { password_hash: user.passwordHash } : {}),
    // FLIQ lets people in before they verify their email, so Supabase must too;
    // the real state stays in User.emailVerified (and app_metadata).
    email_confirm: true,
    app_metadata: { fliq_user_id: user.id, fliq_email_verified: user.emailVerified },
  });
  let result: EnsureResult = "created";
  if (!created.ok) {
    // Already there from an earlier run? Then it has our id.
    const existing = await adminRequest("GET", `/users/${id}`);
    if (!existing.ok || existing.data?.id !== id) {
      const reason = created.data?.msg || created.data?.message || created.data?.error_code || created.status;
      if (created.status === 422 || created.status === 409) return "conflict";
      throw new Error(`Supabase Auth: couldn't create the user (${reason})`);
    }
    result = "exists";
  }
  await prisma.user.update({ where: { id: user.id }, data: { authUserId: id } });
  return result;
}

/** Removes the linked Supabase Auth user when a FLIQ account is deleted. */
export async function deleteAuthUser(authUserId: string | null) {
  if (!supabaseAuthEnabled() || !authUserId) return;
  const res = await adminRequest("DELETE", `/users/${authUserId}`);
  if (!res.ok && res.status !== 404) throw new Error(`Supabase Auth: couldn't delete the user (${res.status})`);
}

/** Copies a new password hash to the linked Supabase user, if there is one. */
export async function syncAuthPassword(authUserId: string | null, passwordHash: string) {
  if (!supabaseAuthEnabled() || !authUserId || !(await keepsPassword({ authUserId }))) return;
  const res = await adminRequest("PUT", `/users/${authUserId}`, { password_hash: passwordHash });
  if (!res.ok) throw new Error(`Supabase Auth: couldn't update the password (${res.status})`);
}

/** Turning on 2-step verification: the old password stops working at Supabase. */
export async function dropAuthPassword(authUserId: string | null) {
  if (!supabaseAuthEnabled() || !authUserId) return;
  const res = await adminRequest("PUT", `/users/${authUserId}`, { password: randomBytes(32).toString("base64url") });
  if (!res.ok) throw new Error(`Supabase Auth: couldn't clear the password (${res.status})`);
}

export type SupabaseSession = { accessToken: string; refreshToken: string; expiresAt: number };

/** Signs in to Supabase with email + password; null if Supabase says no. */
export async function signInWithSupabase(email: string, password: string): Promise<SupabaseSession | null> {
  if (!supabaseAuthEnabled()) return null;
  const res = await fetch(`${supabaseUrl()}/auth/v1/token?grant_type=password`, {
    method: "POST",
    headers: { ...keyHeaders(publishableKey()), "content-type": "application/json" },
    body: JSON.stringify({ email, password }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) return null;
  return toSession(await res.json().catch(() => null));
}

/**
 * Swaps a Supabase refresh token for a new session (the phone app calls this
 * through /api/auth/refresh shortly before its access token runs out).
 * "refused" means the refresh token is used up or revoked.
 */
export async function refreshSupabaseSession(refreshToken: string): Promise<SupabaseSession | "refused" | null> {
  if (!supabaseAuthEnabled()) return null;
  const res = await fetch(`${supabaseUrl()}/auth/v1/token?grant_type=refresh_token`, {
    method: "POST",
    headers: { ...keyHeaders(publishableKey()), "content-type": "application/json" },
    body: JSON.stringify({ refresh_token: refreshToken }),
    signal: AbortSignal.timeout(10_000),
  });
  if (res.status === 400 || res.status === 401 || res.status === 403) return "refused";
  if (!res.ok) return null;
  return toSession(await res.json().catch(() => null));
}

/**
 * Opens a Supabase session for a user who is already signed in to FLIQ some
 * other way (the website's cookie), without their password: the admin API makes
 * a one-time sign-in link and we redeem it straight away. Nothing is emailed.
 * The website uses this so its pages can join the user's private live channel.
 */
export async function sessionForUser(email: string): Promise<SupabaseSession | null> {
  if (!supabaseAuthEnabled()) return null;
  const link = await adminRequest("POST", "/generate_link", { type: "magiclink", email });
  if (!link.ok) return null;
  const props = link.data?.properties as { hashed_token?: unknown } | undefined;
  const tokenHash = link.data?.hashed_token ?? props?.hashed_token;
  if (typeof tokenHash !== "string" || !tokenHash) return null;
  const res = await fetch(`${supabaseUrl()}/auth/v1/verify`, {
    method: "POST",
    headers: { ...keyHeaders(publishableKey()), "content-type": "application/json" },
    body: JSON.stringify({ type: "magiclink", token_hash: tokenHash }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!res.ok) return null;
  return toSession(await res.json().catch(() => null));
}

function toSession(data: { access_token?: string; refresh_token?: string; expires_at?: number; expires_in?: number } | null) {
  if (!data?.access_token || !data.refresh_token) return null;
  return {
    accessToken: data.access_token,
    refreshToken: data.refresh_token,
    expiresAt: data.expires_at ?? Math.floor(Date.now() / 1000) + (data.expires_in ?? 3600),
  };
}

/** Runs a Supabase step without letting a Supabase problem break sign-in. */
export async function softly<T>(what: string, step: () => Promise<T>): Promise<T | null> {
  try {
    return await step();
  } catch (err) {
    console.error(`[supabase-auth] ${what}:`, err instanceof Error ? err.message : err);
    return null;
  }
}
