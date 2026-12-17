import { NextRequest } from "next/server";
import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { isValidUsername } from "@/lib/utils";
import { beforeAccountDeleted } from "@/lib/capsule-routes";
import { PUBLIC_USER_SELECT, clearSession } from "@/lib/auth";
import { deleteAuthUser, softly } from "@/lib/supabase-auth";

const schema = z.object({
  username: z.string().min(3).max(30).optional(),
  displayName: z.string().min(1).max(50).optional(),
  bio: z.string().max(160).optional(),
  website: z.string().max(200).optional().nullable(),
  location: z.string().max(100).optional().nullable(),
  avatarUrl: z.string().optional().nullable(),
  genderVisible: z.boolean().optional(),
  gender: z.string().max(30).optional().nullable(),
  interests: z.array(z.string()).optional(),
});

export const PATCH = withAuth(async (req: NextRequest, { user }) => {
  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError(parsed.error.issues[0]?.message ?? "Invalid input", 422);
  const data = parsed.data;

  const USERNAME_COOLDOWN_DAYS = 7;
  if (data.username && data.username.toLowerCase() !== user.username) {
    const lower = data.username.toLowerCase();
    if (!isValidUsername(lower)) return jsonError("Username must be 3-30 characters (letters, numbers, underscore)", 422);
    const existing = await prisma.user.findUnique({ where: { username: lower } });
    if (existing) return jsonError("This username is already taken", 409);

    const current = await prisma.user.findUnique({ where: { id: user.id }, select: { usernameChangedAt: true } });
    if (current?.usernameChangedAt) {
      const cooldownMs = USERNAME_COOLDOWN_DAYS * 24 * 60 * 60 * 1000;
      const elapsed = Date.now() - current.usernameChangedAt.getTime();
      if (elapsed < cooldownMs) {
        const daysLeft = Math.ceil((cooldownMs - elapsed) / (24 * 60 * 60 * 1000));
        return jsonError(`You can change your username again in ${daysLeft} day${daysLeft === 1 ? "" : "s"}`, 422);
      }
    }
  }

  const updated = await prisma.user.update({
    where: { id: user.id },
    data: {
      ...(data.username ? { username: data.username.toLowerCase(), usernameChangedAt: new Date() } : {}),
      ...(data.displayName !== undefined ? { displayName: data.displayName } : {}),
      ...(data.bio !== undefined ? { bio: data.bio } : {}),
      ...(data.website !== undefined ? { website: data.website } : {}),
      ...(data.location !== undefined ? { location: data.location } : {}),
      ...(data.avatarUrl !== undefined ? { avatarUrl: data.avatarUrl } : {}),
      ...(data.genderVisible !== undefined ? { genderVisible: data.genderVisible } : {}),
      ...(data.gender !== undefined ? { gender: data.gender } : {}),
      ...(data.interests !== undefined ? { interests: JSON.stringify(data.interests) } : {}),
    },
    select: { ...PUBLIC_USER_SELECT, email: true, emailVerified: true, interests: true, usernameChangedAt: true },
  });

  return jsonOk({ user: updated });
});

export const DELETE = withAuth(async (_req, { user }) => {
  const { authUserId } = await prisma.user.findUniqueOrThrow({ where: { id: user.id }, select: { authUserId: true } });
  // Time capsules: sealed ones are cancelled (their people are told) and
  // their stored files removed before the account's rows go.
  await softly("tidy time capsules", () => beforeAccountDeleted(user.id));
  await prisma.user.delete({ where: { id: user.id } });
  // The sign-in goes too, so the deleted account can't be used from the app.
  await softly("delete sign-in", () => deleteAuthUser(authUserId));
  await clearSession();
  return jsonOk({ ok: true });
});
