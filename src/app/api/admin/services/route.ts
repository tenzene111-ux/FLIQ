import { withAdmin, jsonOk } from "@/lib/api";
import { SERVICES, serviceStatus } from "@/lib/services";

export const GET = withAdmin(async () => {
  return jsonOk({ services: SERVICES.map((def) => ({ ...def, status: serviceStatus(def) })) });
});
