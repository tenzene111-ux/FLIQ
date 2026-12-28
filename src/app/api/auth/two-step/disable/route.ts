import { z } from "zod";
import { jsonError, jsonOk, withAuth } from "@/lib/api";
import { confirmPassword, status, turnOff } from "@/lib/two-step";

const schema = z.object({ password: z.string().min(1), method: z.enum(["app", "email"]).optional() });

/** Turns off one method, or all of 2-step verification. */
export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Enter your password", 422);
  const wrong = await confirmPassword(user.id, parsed.data.password);
  if (wrong) return jsonError(wrong.error, wrong.status);
  await turnOff(user.id, parsed.data.method);
  return jsonOk(await status(user.id));
});
