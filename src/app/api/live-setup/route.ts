import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { isAgoraConfigured } from "@/lib/agora";

// What the phone app needs to show the host their own camera before the LIVE
// starts. The App ID isn't a secret: every room pass carries it.
export const GET = withAuth(async () => {
  if (!isAgoraConfigured()) return jsonError("Live rooms aren't set up yet", 503);
  return jsonOk({ appId: process.env.AGORA_APP_ID });
});
