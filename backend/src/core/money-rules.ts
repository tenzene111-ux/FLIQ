/**
 * Creator money rules, in one place so they're easy to change. No database or
 * Stripe code here: the FLIQ API on AWS uses an exact copy of this file
 * (backend/src/core/money-rules.ts), so gifts pay the same on both servers.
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
