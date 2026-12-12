import { prisma } from "@/lib/db";
import { getStripe, isStripeConfigured } from "@/lib/stripe";

/**
 * Creator money rules, in one place so they're easy to change.
 *
 * Fans buy coins (100 coins ≈ $0.99) and send them as LIVE gifts. The host
 * receives diamonds: DIAMONDS_PER_COIN for every coin a gift cost (the rest
 * is FLIQ's cut). Creators in the program cash out diamonds to their bank
 * through Stripe Connect at DIAMOND_VALUE_CENTS each. Promotions are paid
 * separately by card. Every coin and diamond change is in the ledger
 * (see ledger.ts).
 */
export const COIN_VALUE_CENTS = 1; // what fans pay per coin, roughly
export const DIAMONDS_PER_COIN = 0.5; // hosts receive 50% of a gift's value as diamonds
export const DIAMOND_VALUE_CENTS = 1; // 100 diamonds = $1.00 at cash-out
export const CREATOR_SHARE = DIAMONDS_PER_COIN * (DIAMOND_VALUE_CENTS / COIN_VALUE_CENTS); // share of gift value a host keeps
export const MIN_PAYOUT_CENTS = 1000; // $10 minimum cash-out
export const ELIGIBILITY = { minFollowers: 100, minAccountAgeDays: 7, minPublicVideos: 3 };

/** Diamonds a host earns from a gift that cost `coins`. */
export function coinsToDiamonds(coins: number) {
  return Math.floor(coins * DIAMONDS_PER_COIN);
}
export function diamondsToCents(diamonds: number) {
  return Math.floor(diamonds * DIAMOND_VALUE_CENTS);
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

/** Diamonds a creator can cash out right now. */
export function cashableDiamonds(wallet: { diamonds: number } | null) {
  return Math.max(0, wallet?.diamonds ?? 0);
}
