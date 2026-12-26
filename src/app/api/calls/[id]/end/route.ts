import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { callForMember, serializeCall, setCallStatus } from "@/lib/calls";

/** Hangs up: a call nobody answered counts as missed. */
export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const call = await callForMember(params.id, user.id);
  if (!call) return jsonError("Call not found", 404);
  if (call.status !== "ringing" && call.status !== "active") return jsonOk({ call: serializeCall(call) });
  const ended = await setCallStatus(call.id, call.status === "ringing" ? "missed" : "ended");
  return jsonOk({ call: serializeCall(ended) });
});
