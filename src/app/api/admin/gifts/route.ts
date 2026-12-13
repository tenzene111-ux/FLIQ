import { prisma } from "@/lib/db";
import { withAdmin, jsonError, jsonOk } from "@/lib/api";
import { giftTier } from "@/lib/gift-tiers";
import { giftSchema } from "@/lib/gift-schema";

// Admin → Gifts: every gift, including switched-off ones, with its tier and files.

export const GET = withAdmin(async () => {
  const gifts = await prisma.gift.findMany({
    orderBy: { coinCost: "asc" },
    include: { _count: { select: { transactions: true } } },
  });
  return jsonOk({
    gifts: gifts.map(({ _count, ...g }) => ({ ...g, effectiveTier: giftTier(g), timesSent: _count.transactions })),
  });
});

export const POST = withAdmin(async (req) => {
  const parsed = giftSchema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Give the gift a name, an emoji and a price", 422);
  const gift = await prisma.gift.create({ data: parsed.data });
  return jsonOk({ gift: { ...gift, effectiveTier: giftTier(gift), timesSent: 0 } }, 201);
});
