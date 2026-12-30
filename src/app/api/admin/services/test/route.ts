import { z } from "zod";
import { withAdmin, jsonError, jsonOk } from "@/lib/api";
import { SERVICES, serviceStatus, testService, type ServiceId } from "@/lib/services";

const schema = z.object({ id: z.enum(SERVICES.map((s) => s.id) as [ServiceId, ...ServiceId[]]) });

export const POST = withAdmin(async (req, { user }) => {
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Unknown service", 422);
  const def = SERVICES.find((s) => s.id === parsed.data.id)!;
  const status = serviceStatus(def);
  if (status.state !== "ready") {
    return jsonOk({ ok: false, message: `Not set up yet. Missing: ${[...status.missing, ...status.wrong].join(", ")}` });
  }
  return jsonOk(await testService(def.id, user.email));
});
