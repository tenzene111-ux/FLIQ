import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { callForMember, callPass } from "@/lib/calls";

/** A fresh Agora pass for a call that's still going. */
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const call = await callForMember(params.id, user.id);
  if (!call || (call.status !== "active" && call.status !== "ringing")) return jsonError("Call not found", 404);
  return jsonOk({ pass: callPass(call.id, user.id) });
});
