import { clearSession } from "@/lib/auth";
import { jsonOk, withErrorHandling } from "@/lib/api";

export const POST = withErrorHandling(async () => {
  await clearSession();
  const res = jsonOk({ ok: true });
  // Drop the live-updates session too (see /api/realtime/session).
  res.cookies.set("fliq_rt", "", { path: "/api/realtime", maxAge: 0 });
  return res;
});
