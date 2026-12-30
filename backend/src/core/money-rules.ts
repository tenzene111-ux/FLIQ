/**
 * Creator money rules, in one place so they're easy to change. No database or
 * Stripe code here: the FLIQ API on AWS uses an exact copy of this file
 * (backend/src/core/money-rules.ts), so gifts pay the same on both servers.
 *
 * All money is in Bhutanese ngultrum (Nu.). Amounts are whole numbers of
 * chhertum (100 chhertum = Nu. 1), which is what the "Cents" names hold.
 *
 * Fans buy coins (1 coin = Nu. 1, a little less in big packs) and send them as
 * LIVE gifts. The host receives diamonds: DIAMONDS_PER_COIN for every coin a
 * gift cost. The rest is FLIQ's part, which also pays the app store or bank
 * fee, servers and tax. Creators in the program cash out diamonds at
 * DIAMOND_VALUE_CENTS each. Promotions are paid separately. Every coin and
 * diamond change is in the ledger (see ledger.ts).
 *
 * Keep packs above Nu. 0.72 a coin: an app store can take 30%, and the host's
 * Nu. 0.50 has to come out of what is left.
 */
export const CURRENCY = "btn";
export const COIN_VALUE_CENTS = 100; // 1 coin = Nu. 1
export const DIAMONDS_PER_COIN = 0.5; // hosts receive 50% of a gift's value as diamonds
export const DIAMOND_VALUE_CENTS = 100; // 1 diamond = Nu. 1 at cash-out
export const CREATOR_SHARE = DIAMONDS_PER_COIN * (DIAMOND_VALUE_CENTS / COIN_VALUE_CENTS); // share of gift value a host keeps
export const MIN_PAYOUT_CENTS = 100_000; // Nu. 1,000 minimum cash-out
export const ELIGIBILITY = { minFollowers: 100, minAccountAgeDays: 7, minPublicVideos: 3 };

/** Diamonds a host earns from a gift that cost `coins`. */
export function coinsToDiamonds(coins: number) {
  return Math.floor(coins * DIAMONDS_PER_COIN);
}
export function diamondsToCents(diamonds: number) {
  return Math.floor(diamonds * DIAMOND_VALUE_CENTS);
}

/** "Nu. 1,250" or "Nu. 0.50". Rows from before the switch to ngultrum keep their own currency. */
export function formatMoney(cents: number, currency: string = CURRENCY) {
  const whole = cents % 100 === 0;
  const amount = (cents / 100).toLocaleString("en-US", { minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: 2 });
  const code = currency.toLowerCase();
  return code === "btn" ? `Nu. ${amount}` : code === "usd" ? `$${amount}` : `${code.toUpperCase()} ${amount}`;
}
