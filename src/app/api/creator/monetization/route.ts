import { prisma } from "@/lib/db";
import { withAuth, jsonOk } from "@/lib/api";
import { isStripeConfigured } from "@/lib/stripe";
import {
  getEligibility,
  refreshPayoutStatus,
  cashableCoins,
  coinsToCents,
  CREATOR_SHARE,
  MIN_PAYOUT_CENTS,
} from "@/lib/creator-money";

// Everything the Monetization and Payouts screens show.
export const GET = withAuth(async (_req, { user }) => {
  const since30 = new Date(Date.now() - 30 * 86_400_000);
  const [eligibility, account, wallet, gifts30, giftsAll, payouts] = await Promise.all([
    getEligibility(user.id),
    refreshPayoutStatus(user.id).catch(() => prisma.creatorAccount.findUnique({ where: { userId: user.id } })),
    prisma.userWallet.findUnique({ where: { userId: user.id } }),
    prisma.giftTransaction.aggregate({ where: { recipientId: user.id, createdAt: { gte: since30 } }, _sum: { coinAmount: true } }),
    prisma.giftTransaction.aggregate({ where: { recipientId: user.id }, _sum: { coinAmount: true } }),
    prisma.payout.findMany({ where: { userId: user.id }, orderBy: { createdAt: "desc" }, take: 20 }),
  ]);
  const cashable = cashableCoins(wallet);
  return jsonOk({
    joined: Boolean(account && account.status === "active"),
    eligibility,
    creatorSharePercent: Math.round(CREATOR_SHARE * 100),
    earnings: {
      cashableCoins: cashable,
      cashableCents: coinsToCents(cashable),
      last30DaysCoins: gifts30._sum.coinAmount ?? 0,
      lifetimeCoins: giftsAll._sum.coinAmount ?? 0,
      lifetimeCents: coinsToCents(giftsAll._sum.coinAmount ?? 0),
    },
    payouts: {
      available: isStripeConfigured(),
      connected: Boolean(account?.stripeAccountId),
      enabled: Boolean(account?.payoutsEnabled),
      minCents: MIN_PAYOUT_CENTS,
      history: payouts.map((p) => ({ id: p.id, amountCents: p.amountCents, status: p.status, createdAt: p.createdAt })),
    },
  });
});
