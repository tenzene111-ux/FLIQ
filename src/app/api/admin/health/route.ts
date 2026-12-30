import { withAdmin, jsonOk } from "@/lib/api";
import { hostingHealth } from "@/lib/hosting";

export const GET = withAdmin(async () => jsonOk(await hostingHealth()));
