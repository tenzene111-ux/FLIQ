import { NextRequest } from "next/server";
import { z } from "zod";
import { prisma } from "@/lib/db";
import { verifyPassword } from "@/lib/auth";
import { jsonError, jsonOk, checkRateLimit, withErrorHandling } from "@/lib/api";
import { finishSignIn, signInBlock } from "@/lib/sign-in";
import { challenge } from "@/lib/two-step";

const schema = z.object({
  identifier: z.string().min(1), // email or username
  password: z.string().min(1),
  twoStep: z.boolean().optional(), // this app can ask for a 2-step code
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
  const block = signInBlock(user);
  if (block) return jsonError(block, 403);

  if (!user.passwordHash) {
    return jsonError("This account uses Google or Apple sign-in. Use that instead, or reset your password to add one.", 401);
  }

  const valid = await verifyPassword(password, user.passwordHash);
  if (!valid) return jsonError("Incorrect email/username or password", 401);

  const twoStep = await challenge(user);
  if (twoStep) {
    // App versions from before 2-step would take any answer for a sign-in.
    if (!parsed.data.twoStep) return jsonError("This account uses 2-step verification. Update the FLIQ app to sign in.", 403);
    return jsonOk({ twoStep });
  }

  return finishSignIn(user, password);
});
