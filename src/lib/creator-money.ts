import { prisma } from "@/lib/db";
import { getStripe, isStripeConfigured } from "@/lib/stripe";

/**
 * Creator money rules, in one place so they're easy to change.
 *
 * Fans buy coins (100 coins ≈ $0.99) and send them as LIVE gifts. Creators
 * in the program can cash out the coins they received: they keep
 * CREATOR_SHARE of each coin's value, paid to their bank through Stripe
 * Connect. Promotions are paid separately by card.
 */
export const COIN_VALUE_CENTS = 1; // what fans pay per coin, roughly
export const CREATOR_SHARE = 0.5; // creators keep 50% of the value of gifts they receive (TikTok-style)
export const MIN_PAYOUT_CENTS = 1000; // $10 minimum cash-out
export const ELIGIBILITY = { minFollowers: 100, minAccountAgeDays: 7, minPublicVideos: 3 };

export function coinsToCents(coins: number) {
  return Math.floor(coins * COIN_VALUE_CENTS * CREATOR_SHARE);
}
export function centsToCoins(cents: number) {
  return Math.ceil(cents / (COIN_VALUE_CENTS * CREATOR_SHARE));
}

/** Paid promotion packages: price → estimated extra views delivered in For You. */
export const PROMOTE_PACKAGES = [
  { id: "p5", budgetCents: 500, targetViews: 500 },
  { id: "p10", budgetCents: 1000, targetViews: 1100 },
  { id: "p25", budgetCents: 2500, targetViews: 3000 },
  { id: "p50", budgetCents: 5000, targetViews: 6500 },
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

/** Coins a creator can cash out right now: gift earnings, but never more than they still hold. */
export function cashableCoins(wallet: { balance: number; earnedCoins: number } | null) {
  if (!wallet) return 0;
  return Math.max(0, Math.min(wallet.balance, wallet.earnedCoins));
}
