import jwt from 'jsonwebtoken';
import type { Request } from 'express';
import { HttpException } from '@nestjs/common';
import { prisma } from '../prisma/client.js';
import { touchPresence } from '../core/presence.js';
import { userIdForAuthUser, verifySupabaseToken } from '../core/supabase-auth.js';

/**
 * Sign-in still happens on the website during the move (Phase 3 moves it to
 * Supabase Auth). The website signs a token with JWT_SECRET; the phone app
 * sends it as "Authorization: Bearer <token>" and the website itself uses the
 * fliq_session cookie. This API accepts both, with the same JWT_SECRET, and
 * also a Supabase access token for a linked account (Phase 3).
 */
const SESSION_COOKIE = 'fliq_session';

function jwtSecret() {
  return process.env.JWT_SECRET || 'dev-secret-change-in-production';
}

function readCookie(req: Request, name: string) {
  const header = req.headers.cookie;
  if (!header) return null;
  for (const part of header.split(';')) {
    const [k, ...v] = part.trim().split('=');
    if (k === name) return decodeURIComponent(v.join('='));
  }
  return null;
}

export async function sessionUserId(req: Request): Promise<string | null> {
  const auth = req.headers.authorization;
  const bearer = auth?.startsWith('Bearer ') ? auth.slice(7).trim() : null;
  const token = bearer || readCookie(req, SESSION_COOKIE);
  if (!token) return null;
  try {
    const payload = jwt.verify(token, jwtSecret()) as { sub: string };
    return payload.sub;
  } catch {
    const authUserId = await verifySupabaseToken(token);
    return authUserId ? userIdForAuthUser(authUserId) : null;
  }
}

// Same fields as the website's PUBLIC_USER_SELECT (src/lib/auth.ts).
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

const CURRENT_USER_SELECT = {
  ...PUBLIC_USER_SELECT,
  email: true,
  emailVerified: true,
  interests: true,
  usernameChangedAt: true,
} as const;

async function loadUser(userId: string) {
  return prisma.user.findUnique({ where: { id: userId }, select: CURRENT_USER_SELECT });
}
export type CurrentUser = NonNullable<Awaited<ReturnType<typeof loadUser>>>;

const CACHE = Symbol('fliqCurrentUser');
type CachedRequest = Request & { [CACHE]?: Promise<CurrentUser | null> };

/** The signed-in user, or null. Looked up once per request. */
export function currentUser(req: Request): Promise<CurrentUser | null> {
  const r = req as CachedRequest;
  if (!r[CACHE]) {
    r[CACHE] = sessionUserId(req).then((id) => (id ? loadUser(id) : null));
  }
  return r[CACHE];
}

/** The signed-in, active user; otherwise the same 401/403 errors the website gives. */
export async function requireUser(req: Request): Promise<CurrentUser> {
  const user = await currentUser(req);
  if (!user) throw new HttpException({ error: 'Not authenticated' }, 401);
  if (user.status !== 'active') throw new HttpException({ error: 'Account is not active' }, 403);
  touchPresence(user.id);
  return user;
}

/** An error response in the website's shape: { error: message }. */
export function apiError(message: string, status: number): never {
  throw new HttpException({ error: message }, status);
}
