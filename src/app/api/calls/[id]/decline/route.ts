import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { callForMember, serializeCall, setCallStatus } from "@/lib/calls";

export const POST = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const call = await callForMember(params.id, user.id);
  if (!call) return jsonError("Call not found", 404);
  if (call.status !== "ringing") return jsonOk({ call: serializeCall(call) });
  const declined = await setCallStatus(call.id, "declined");
  return jsonOk({ call: serializeCall(declined) });
});
