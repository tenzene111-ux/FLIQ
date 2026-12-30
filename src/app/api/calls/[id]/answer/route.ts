import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { callForMember, callPass, serializeCall, setCallStatus } from "@/lib/calls";

/** Picks up a ringing call. */
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const call = await callForMember(params.id, user.id);
  if (!call) return jsonError("Call not found", 404);
  if (call.callerId === user.id) return jsonError("You started this call", 422);
  if (call.status !== "ringing") return jsonError("This call has ended", 410);
  const active = await setCallStatus(call.id, "active");
  return jsonOk({ call: serializeCall(active), pass: callPass(call.id, user.id) });
});
