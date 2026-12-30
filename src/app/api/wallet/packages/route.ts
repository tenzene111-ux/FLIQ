import { jsonOk, withErrorHandling } from "@/lib/api";
import { getCoinPackages } from "@/lib/wallet";
import { canUseStripe } from "@/lib/stripe";

export const GET = withErrorHandling(async () => {
  const packages = await getCoinPackages();
  return jsonOk({ packages, purchasesEnabled: canUseStripe() });
});
