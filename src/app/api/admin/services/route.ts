import { withAdmin, jsonOk } from "@/lib/api";
import { SERVICES, serviceStatus } from "@/lib/services";

export const GET = withAdmin(async () => {
  // Cloudflare R2 (STORAGE_PROVIDER=r2) replaces Vercel Blob, so don't ask for Blob settings then.
  const usingR2 = process.env.STORAGE_PROVIDER === "r2";
  const services = SERVICES.filter((def) => !(usingR2 && def.id === "storage"));
  return jsonOk({ services: services.map((def) => ({ ...def, status: serviceStatus(def) })) });
});
