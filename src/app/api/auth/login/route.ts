import { NextRequest } from "next/server";
import { z } from "zod";
import { prisma } from "@/lib/db";
import { verifyPassword, createSession, isMobileClient, PUBLIC_USER_SELECT } from "@/lib/auth";
import { jsonError, jsonOk, checkRateLimit, withErrorHandling } from "@/lib/api";
import { ensureAuthUser, signInWithSupabase, softly, supabaseAuthEnabled } from "@/lib/supabase-auth";

const schema = z.object({
  identifier: z.string().min(1), // email or username
  password: z.string().min(1),
});

export const POST = withErrorHandling(async (req: NextRequest) => {
  if (!(await checkRateLimit(req, "login", 20, 60_000))) {
    return jsonError("Too many attempts. Try again in a minute.", 429);
  }

  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError("Enter your email/username and password", 422);

  const { identifier, password } = parsed.data;
  const user = await prisma.user.findFirst({
    where: {
      OR: [{ email: identifier.toLowerCase() }, { username: identifier.toLowerCase() }],
    },
  });

  if (!user) return jsonError("Incorrect email/username or password", 401);
  if (user.status === "banned") return jsonError("This account has been banned.", 403);
  if (user.status === "suspended") return jsonError("This account is suspended.", 403);

  if (!user.passwordHash) {
    return jsonError("This account uses Google or Apple sign-in. Use that instead, or reset your password to add one.", 401);
  }

  const valid = await verifyPassword(password, user.passwordHash);
  if (!valid) return jsonError("Incorrect email/username or password", 401);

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
    if (mobile) supabase = await softly("sign in", () => signInWithSupabase(user.email, password));
  }

  const safeUser = await prisma.user.findUnique({
    where: { id: user.id },
    select: { ...PUBLIC_USER_SELECT, email: true, emailVerified: true, interests: true, usernameChangedAt: true },
  });

  // The phone app keeps the token itself (it has no browser cookies).
  return jsonOk({ user: safeUser, ...(mobile ? { token, ...(supabase ? { supabase } : {}) } : {}) });
});
