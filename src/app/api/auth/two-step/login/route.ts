import { NextRequest } from "next/server";
import { z } from "zod";
import { checkRateLimit, jsonError, jsonOk, withErrorHandling } from "@/lib/api";
import { finishSignIn, signInBlock } from "@/lib/sign-in";
import { sendEmailCode, spendCode, status, userForTicket } from "@/lib/two-step";

const schema = z.object({
  ticket: z.string().min(1).max(2000),
  method: z.enum(["app", "email", "backup"]),
  code: z.string().max(40).optional(), // left out with "email": send me a code
});

/** The second step of signing in: a code for the ticket /api/auth/login gave. */
export const POST = withErrorHandling(async (req: NextRequest) => {
  if (!(await checkRateLimit(req, "two-step-login", 20, 60_000))) {
    return jsonError("Too many attempts. Try again in a minute.", 429);
  }
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Enter the code", 422);
  const { ticket, method, code } = parsed.data;

  const user = await userForTicket(ticket);
  if (!user) return jsonError("That took too long. Enter your password again.", 410);
  const block = signInBlock(user);
  if (block) return jsonError(block, 403);

  if (!code) {
    if (method !== "email") return jsonError("Enter the code", 422);
    if (!(await status(user.id)).methods.includes("email")) return jsonError("Email codes aren't on for this account", 400);
    const sent = await sendEmailCode(user);
    return "error" in sent ? jsonError(sent.error, sent.status) : jsonOk({ sent: true, devCode: sent.devCode });
  }

  const problem = await spendCode(user.id, method, code);
  return problem ? jsonError(problem.error, problem.status) : finishSignIn(user);
});
