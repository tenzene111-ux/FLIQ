import { prisma } from "@/lib/db";
import { withAuth, jsonOk } from "@/lib/api";
import { canUseStripe } from "@/lib/stripe";
import {
  getEligibility,
  refreshPayoutStatus,
  cashableDiamonds,
  diamondsToCents,
  CREATOR_SHARE,
  MIN_PAYOUT_CENTS,
  payoutBreakdown,
} from "@/lib/creator-money";

// Everything the Monetization and Payouts screens show.
export const GET = withAuth(async (_req, { user }) => {
  const since30 = new Date(Date.now() - 30 * 86_400_000);
  const [eligibility, account, wallet, gifts30, giftsAll, payouts] = await Promise.all([
    getEligibility(user.id),
    refreshPayoutStatus(user.id).catch(() => prisma.creatorAccount.findUnique({ where: { userId: user.id } })),
    prisma.userWallet.findUnique({ where: { userId: user.id } }),
    prisma.giftTransaction.aggregate({ where: { recipientId: user.id, createdAt: { gte: since30 } }, _sum: { diamondAmount: true } }),
    prisma.giftTransaction.aggregate({ where: { recipientId: user.id }, _sum: { diamondAmount: true } }),
    prisma.payout.findMany({ where: { userId: user.id }, orderBy: { createdAt: "desc" }, take: 20 }),
  ]);
  const cashable = cashableDiamonds(wallet);
  return jsonOk({
    joined: Boolean(account && account.status === "active"),
    eligibility,
    creatorSharePercent: Math.round(CREATOR_SHARE * 100),
    earnings: {
      cashableDiamonds: cashable,
      cashableCents: diamondsToCents(cashable),
      last30DaysDiamonds: gifts30._sum.diamondAmount ?? 0,
      lifetimeDiamonds: giftsAll._sum.diamondAmount ?? 0,
      lifetimeCents: diamondsToCents(giftsAll._sum.diamondAmount ?? 0),
    },
    payouts: {
      available: canUseStripe(),
      connected: Boolean(account?.stripeAccountId),
      enabled: Boolean(account?.payoutsEnabled),
      minCents: MIN_PAYOUT_CENTS,
      breakdown: payoutBreakdown(diamondsToCents(cashable)),
      history: payouts.map((p) => ({ id: p.id, amountCents: p.amountCents, currency: p.currency, bankFeeCents: p.bankFeeCents, taxCents: p.taxCents, status: p.status, createdAt: p.createdAt })),
    },
  });
});
