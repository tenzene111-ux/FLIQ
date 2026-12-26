import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { callForMember, serializeCall } from "@/lib/calls";

export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const call = await callForMember(params.id, user.id);
  if (!call) return jsonError("Call not found", 404);
  return jsonOk({ call: serializeCall(call) });
});
