import { z } from "zod";
import { jsonError, jsonOk, withAuth } from "@/lib/api";
import { turnOn } from "@/lib/two-step";

const schema = z.object({ method: z.enum(["app", "email"]), code: z.string().min(1).max(40) });

/** Finishes turning on a method with its first code. */
export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Enter the code", 422);
  const done = await turnOn(user.id, parsed.data.method, parsed.data.code);
  return "error" in done ? jsonError(done.error, done.status) : jsonOk(done);
});
