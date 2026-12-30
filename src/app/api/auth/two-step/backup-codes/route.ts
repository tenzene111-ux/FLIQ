import { z } from "zod";
import { jsonError, jsonOk, withAuth } from "@/lib/api";
import { confirmPassword, newBackupCodes, status } from "@/lib/two-step";

const schema = z.object({ password: z.string().min(1) });

/** New backup codes; the old ones stop working. */
export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Enter your password", 422);
  const wrong = await confirmPassword(user.id, parsed.data.password);
  if (wrong) return jsonError(wrong.error, wrong.status);
  if (!(await status(user.id)).on) return jsonError("2-step verification is off", 400);
  return jsonOk({ backupCodes: await newBackupCodes(user.id) });
});
