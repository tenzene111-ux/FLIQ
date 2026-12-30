import { prisma } from "@/lib/db";
import { getStripe, isStripeConfigured } from "@/lib/stripe";

export {
  CURRENCY,
  formatMoney,
  COIN_VALUE_CENTS,
  DIAMONDS_PER_COIN,
  DIAMOND_VALUE_CENTS,
  CREATOR_SHARE,
  MIN_PAYOUT_CENTS,
  ELIGIBILITY,
  coinsToDiamonds,
  diamondsToCents,
} from "@/lib/money-rules";
import { ELIGIBILITY } from "@/lib/money-rules";

/** Paid promotion packages: price (chhertum) → estimated extra views delivered in For You. */
export const PROMOTE_PACKAGES = [
  { id: "p5", budgetCents: 50_000, targetViews: 500 },
  { id: "p10", budgetCents: 100_000, targetViews: 1100 },
  { id: "p25", budgetCents: 250_000, targetViews: 3000 },
  { id: "p50", budgetCents: 500_000, targetViews: 6500 },
] as const;

export async function getEligibility(userId: string) {
  const [user, followers, videos] = await Promise.all([
    prisma.user.findUniqueOrThrow({ where: { id: userId }, select: { createdAt: true } }),
    prisma.follow.count({ where: { followingId: userId, status: "accepted" } }),
    prisma.video.count({ where: { userId, status: "published", privacy: "everyone" } }),
  ]);
  const accountAgeDays = Math.floor((Date.now() - user.createdAt.getTime()) / 86_400_000);
  const checks = [
    { id: "followers", label: `${ELIGIBILITY.minFollowers}+ followers`, have: followers, need: ELIGIBILITY.minFollowers },
    { id: "age", label: `Account at least ${ELIGIBILITY.minAccountAgeDays} days old`, have: accountAgeDays, need: ELIGIBILITY.minAccountAgeDays },
    { id: "videos", label: `${ELIGIBILITY.minPublicVideos}+ public videos`, have: videos, need: ELIGIBILITY.minPublicVideos },
  ].map((c) => ({ ...c, met: c.have >= c.need }));
  return { eligible: checks.every((c) => c.met), checks };
}

/**
 * Brings a creator's Stripe payout status up to date (they may have just
 * finished Stripe's onboarding in another tab).
 */
export async function refreshPayoutStatus(userId: string) {
  const account = await prisma.creatorAccount.findUnique({ where: { userId } });
  if (!account?.stripeAccountId || account.payoutsEnabled || !isStripeConfigured()) return account;
  const stripeAccount = await getStripe().accounts.retrieve(account.stripeAccountId);
  const enabled = Boolean(stripeAccount.payouts_enabled && stripeAccount.capabilities?.transfers === "active");
  if (!enabled) return account;
  return prisma.creatorAccount.update({ where: { userId }, data: { payoutsEnabled: true } });
}

/** Diamonds a creator can cash out right now. */
export function cashableDiamonds(wallet: { diamonds: number } | null) {
  return Math.max(0, wallet?.diamonds ?? 0);
}
