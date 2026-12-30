import { readFileSync } from 'node:fs';
import { BANK_FEE_PERCENT, coinsForRecharge, coinsToDiamonds, diamondsToCents, formatMoney, payoutBreakdown } from '../core/money-rules.js';

const RECHARGES = [10_000, 50_000, 100_000, 250_000, 500_000];

describe('coins and ngultrum', () => {
  it('gives coins for what is left after the bank and FLIQ', () => {
    expect(RECHARGES.map(coinsForRecharge)).toEqual([91, 457, 915, 2287, 4575]);
  });

  it('has the same coin packs in the migration', () => {
    const sql = readFileSync(new URL('../../../prisma/migrations/20261230153000_ngultrum/migration.sql', import.meta.url), 'utf8');
    const packs = [...sql.matchAll(/'btn-\w+', '\w+', (\d+), (\d+)/g)].map((m) => [Number(m[1]), Number(m[2])]);
    expect(packs).toEqual(RECHARGES.map((price) => [coinsForRecharge(price), price]));
  });

  it('pays a host Nu. 0.80 for each coin of a gift', () => {
    expect(formatMoney(diamondsToCents(coinsToDiamonds(10)))).toBe('Nu. 8');
    expect(formatMoney(diamondsToCents(coinsToDiamonds(10_000)))).toBe('Nu. 8,000');
  });

  it('leaves FLIQ at least 20% of every recharge once it is all gifted', () => {
    for (const price of RECHARGES) {
      const bank = (price * BANK_FEE_PERCENT) / 100;
      const host = diamondsToCents(coinsToDiamonds(coinsForRecharge(price)));
      expect(price - bank - host).toBeGreaterThan(price * 0.2);
    }
  });

  it('takes the bank fee and tax from the host at cash-out', () => {
    // Nu. 1,000: the bank's Nu. 35, no tax below Nu. 20,000.
    expect(payoutBreakdown(100_000)).toEqual({ grossCents: 100_000, bankFeeCents: 3_500, taxCents: 0, netCents: 96_500 });
    // Nu. 20,000: Nu. 35 and 2% tax.
    expect(payoutBreakdown(2_000_000)).toEqual({ grossCents: 2_000_000, bankFeeCents: 3_500, taxCents: 40_000, netCents: 1_956_500 });
    // Nu. 200,000: Nu. 2 per 1,000 for the bank.
    expect(payoutBreakdown(20_000_000)).toMatchObject({ bankFeeCents: 40_000, taxCents: 400_000 });
    expect(payoutBreakdown(0).netCents).toBe(0);
  });

  it('shows amounts in Nu., and old rows in dollars', () => {
    expect(formatMoney(50)).toBe('Nu. 0.50');
    expect(formatMoney(100_000)).toBe('Nu. 1,000');
    expect(formatMoney(99, 'usd')).toBe('$0.99');
  });
});
