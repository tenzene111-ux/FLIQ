import { z } from "zod";
import { toDataURL } from "qrcode";
import { jsonError, jsonOk, withAuth } from "@/lib/api";
import { confirmPassword, sendEmailCode, startApp } from "@/lib/two-step";

const schema = z.object({ password: z.string().min(1), method: z.enum(["app", "email"]) });

/** Starts turning on a method: gives the authenticator key, or emails a code. */
export const POST = withAuth(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Enter your password", 422);
  const wrong = await confirmPassword(user.id, parsed.data.password);
  if (wrong) return jsonError(wrong.error, wrong.status);

  if (parsed.data.method === "email") {
    const sent = await sendEmailCode(user);
    return "error" in sent ? jsonError(sent.error, sent.status) : jsonOk(sent);
  }
  const app = await startApp(user);
  if ("error" in app) return jsonError(app.error, app.status);
  return jsonOk({ ...app, qr: await toDataURL(app.link, { margin: 1, width: 360 }) });
});
