import { cache } from "react";
import { cookies, headers } from "next/headers";
import bcrypt from "bcryptjs";
import jwt from "jsonwebtoken";
import { prisma } from "@/lib/db";
import { userIdForAuthUser, verifySupabaseToken } from "@/lib/supabase-auth";

const JWT_SECRET = process.env.JWT_SECRET || "dev-secret-change-in-production";
const SESSION_COOKIE = "fliq_session";
const SESSION_MAX_AGE = 60 * 60 * 24 * 30; // 30 days

export async function hashPassword(password: string) {
  return bcrypt.hash(password, 10);
}

export async function verifyPassword(password: string, hash: string) {
  return bcrypt.compare(password, hash);
}

export function signSessionToken(userId: string) {
  return jwt.sign({ sub: userId }, JWT_SECRET, { expiresIn: SESSION_MAX_AGE });
}

export async function createSession(userId: string): Promise<string> {
  const token = signSessionToken(userId);
  const store = await cookies();
  store.set(SESSION_COOKIE, token, {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "lax",
    maxAge: SESSION_MAX_AGE,
    path: "/",
  });
  return token;
}

export async function clearSession() {
  const store = await cookies();
  store.delete(SESSION_COOKIE);
}

/** Header the phone app sends on sign-in to get its session token in the response body. */
export const MOBILE_CLIENT_HEADER = "x-fliq-client";

export async function isMobileClient() {
  return (await headers()).get(MOBILE_CLIENT_HEADER) === "mobile";
}

// The web app uses the session cookie; the phone app sends the same signed
// token as "Authorization: Bearer <token>". A Supabase access token for a
// linked account works too (Phase 3, see src/lib/supabase-auth.ts).
export async function getSessionUserId(): Promise<string | null> {
  const store = await cookies();
  const auth = (await headers()).get("authorization");
  const bearer = auth?.startsWith("Bearer ") ? auth.slice(7).trim() : null;
  const token = bearer || store.get(SESSION_COOKIE)?.value;
  if (!token) return null;
  try {
    const payload = jwt.verify(token, JWT_SECRET) as { sub: string };
    return payload.sub;
  } catch {
    const authUserId = await verifySupabaseToken(token);
    return authUserId ? userIdForAuthUser(authUserId) : null;
  }
}

// Public-safe user shape returned by the API / used across the app.
export const PUBLIC_USER_SELECT = {
  id: true,
  username: true,
  displayName: true,
  bio: true,
  avatarUrl: true,
  website: true,
  location: true,
  genderVisible: true,
  gender: true,
  isVerified: true,
  isCreator: true,
  isAdmin: true,
  isPrivate: true,
  status: true,
  createdAt: true,
} as const;

// Memoized per request: the root layout, the app layout and the page all ask
// for the signed-in user, and without this each one hit the database again.
export const getCurrentUser = cache(async () => {
  const userId = await getSessionUserId();
  if (!userId) return null;
  const user = await prisma.user.findUnique({
    where: { id: userId },
    select: { ...PUBLIC_USER_SELECT, email: true, emailVerified: true, interests: true, usernameChangedAt: true },
  });
  return user;
});

export async function requireUser() {
  const user = await getCurrentUser();
  if (!user) {
    throw new AuthError("Not authenticated");
  }
  return user;
}

export class AuthError extends Error {}
