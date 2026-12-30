/**
 * Creator money rules, in one place so they're easy to change. No database or
 * Stripe code here: the FLIQ API on AWS uses an exact copy of this file
 * (backend/src/core/money-rules.ts), so gifts pay the same on both servers.
 *
 * All money is in Bhutanese ngultrum (Nu.). Amounts are whole numbers of
 * chhertum (100 chhertum = Nu. 1), which is what the "Cents" names hold.
 *
 * A recharge: the bank's fee and FLIQ's 5% come off first, and the rest
 * becomes coins (Nu. 100 = 91 coins). A coin is worth Nu. 1 in a gift.
 *
 * A gift: the host receives HOST_PERCENT of its coins as diamonds, each worth
 * Nu. 1 at cash-out. FLIQ's part pays for LIVE video, servers and tax.
 * Promotions are paid separately. Every coin and diamond change is in the
 * ledger (see ledger.ts).
 *
 * These numbers assume coins are paid for through a Bhutanese bank. An app
 * store takes 15-30% instead of 3.5%, so work them out again before selling
 * coins through one.
 */
export const CURRENCY = "btn";
export const BANK_FEE_PERCENT = 3.5; // Bank of Bhutan's payment gateway fee
export const RECHARGE_FEE_PERCENT = 5; // FLIQ's part of a recharge
export const HOST_PERCENT = 80; // the host's part of a gift or event ticket
export const COIN_VALUE_CENTS = 100; // 1 coin is worth Nu. 1 in a gift
export const DIAMOND_VALUE_CENTS = 100; // 1 diamond = Nu. 1 at cash-out
export const CREATOR_SHARE = HOST_PERCENT / 100; // share of a gift's value a host keeps
export const MIN_PAYOUT_CENTS = 100_000; // Nu. 1,000 minimum cash-out
export const WITHHOLDING_TAX_PERCENT = 2; // Bhutan's tax on service fees paid to residents (Income Tax Rules 2025, rule 155)
export const WITHHOLDING_FROM_CENTS = 2_000_000; // not taken from payments under Nu. 20,000 (rule 158)
export const ELIGIBILITY = { minFollowers: 100, minAccountAgeDays: 7, minPublicVideos: 3 };

/** Diamonds a host earns from a gift that cost `coins`. */
export function coinsToDiamonds(coins: number) {
  return Math.floor((coins * HOST_PERCENT) / 100);
}
/** Coins someone gets for a recharge, after the bank's and FLIQ's fees. */
export function coinsForRecharge(cents: number) {
  return Math.floor((cents * (100 - BANK_FEE_PERCENT - RECHARGE_FEE_PERCENT)) / (100 * COIN_VALUE_CENTS));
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

/** Bank to bank transfer fee, from the RMA's fee list. */
function transferFee(cents: number) {
  if (cents <= 10_000_000) return 3_500; // up to Nu. 100,000: Nu. 35
  if (cents <= 100_000_000) return Math.min(200_000, Math.ceil(cents * 0.002)); // Nu. 2 per 1,000
  return Math.min(1_500_000, Math.max(200_000, Math.ceil(cents * 0.00175)));
}

/** What reaches a host's bank: they pay the bank's fee and the tax themselves. */
export function payoutBreakdown(cents: number) {
  if (cents <= 0) return { grossCents: 0, bankFeeCents: 0, taxCents: 0, netCents: 0 };
  const taxCents = cents >= WITHHOLDING_FROM_CENTS ? Math.ceil((cents * WITHHOLDING_TAX_PERCENT) / 100) : 0;
  const bankFeeCents = Math.min(cents, transferFee(cents));
  return { grossCents: cents, bankFeeCents, taxCents, netCents: Math.max(0, cents - bankFeeCents - taxCents) };
}
