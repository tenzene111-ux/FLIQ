import { NextRequest } from "next/server";
import { z } from "zod";
import { prisma } from "@/lib/db";
import { PUBLIC_USER_SELECT, signSessionToken } from "@/lib/auth";
import { jsonError, jsonOk, checkRateLimit, withErrorHandling } from "@/lib/api";
import { verifyMobileCode } from "@/lib/mobile-oauth";
import { ensureAuthUser, sessionForUser, softly, supabaseAuthEnabled } from "@/lib/supabase-auth";

const schema = z.object({ code: z.string().min(10), verifier: z.string().min(43).max(128) });

/** The phone app swaps its Google/Apple sign-in code for a session (see src/lib/mobile-oauth.ts). */
export const POST = withErrorHandling(async (req: NextRequest) => {
  if (!(await checkRateLimit(req, "mobile-exchange", 20, 60_000))) {
    return jsonError("Too many attempts. Try again in a minute.", 429);
  }
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Sign-in link is missing", 422);

  const who = verifyMobileCode(parsed.data.code, parsed.data.verifier);
  if (!who) return jsonError("That sign-in expired. Please try again.", 401);

  const user = await prisma.user.findUnique({ where: { id: who.userId } });
  if (!user) return jsonError("That sign-in expired. Please try again.", 401);
  if (user.status === "banned") return jsonError("This account has been banned.", 403);
  if (user.status === "suspended") return jsonError("This account is suspended.", 403);
  if (user.status === "deactivated") {
    await prisma.user.update({ where: { id: user.id }, data: { status: "active" } });
  }

  let supabase = null;
  if (supabaseAuthEnabled()) {
    await softly("link account", () => ensureAuthUser(user));
    // Accounts with 2-step verification use the FLIQ token only.
    const twoStep = await prisma.twoStep.findUnique({ where: { userId: user.id }, select: { enabledAt: true } });
    if (!twoStep?.enabledAt) supabase = await softly("sign in", () => sessionForUser(user.email));
  }

  const safeUser = await prisma.user.findUnique({
    where: { id: user.id },
    select: { ...PUBLIC_USER_SELECT, email: true, emailVerified: true, interests: true, usernameChangedAt: true },
  });
  return jsonOk({ user: safeUser, token: signSessionToken(user.id), isNew: who.isNew, ...(supabase ? { supabase } : {}) });
});
