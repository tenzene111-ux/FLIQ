import { prisma } from "@/lib/db";
import { withAdmin, jsonError, jsonOk } from "@/lib/api";
import { giftTier } from "@/lib/gift-tiers";
import { giftSchema } from "@/lib/gift-schema";

// Gifts are never deleted (past gift transactions point at them); switch one
// off with `active: false` to take it out of the gift menu.
export const PATCH = withAdmin<{ id: string }>(async (req, { params }) => {
  const parsed = giftSchema.partial().safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Check the gift's details", 422);
  const existing = await prisma.gift.findUnique({ where: { id: params.id } });
  if (!existing) return jsonError("Gift not found", 404);
  const gift = await prisma.gift.update({ where: { id: params.id }, data: parsed.data });
  return jsonOk({ gift: { ...gift, effectiveTier: giftTier(gift) } });
});
