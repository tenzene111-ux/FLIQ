import { readFileSync } from 'node:fs';
import { coinsToDiamonds, diamondsToCents, formatMoney } from '../core/money-rules.js';

describe('coins and ngultrum', () => {
  it('pays a host Nu. 0.50 for each coin of a gift', () => {
    expect(formatMoney(diamondsToCents(coinsToDiamonds(100)))).toBe('Nu. 50');
    expect(formatMoney(diamondsToCents(coinsToDiamonds(10_000)))).toBe('Nu. 5,000');
  });

  it('shows amounts in Nu., and old rows in dollars', () => {
    expect(formatMoney(50)).toBe('Nu. 0.50');
    expect(formatMoney(100_000)).toBe('Nu. 1,000');
    expect(formatMoney(99, 'usd')).toBe('$0.99');
  });

  it('never sells a pack for less than the host and a 30% store fee need', () => {
    const source = readFileSync(new URL('../core/wallet.ts', import.meta.url), 'utf8');
    const packs = [...source.matchAll(/coinAmount: (\d+), priceCents: ([\d_]+)/g)].map((m) => [Number(m[1]), Number(m[2].replaceAll('_', ''))]);
    expect(packs).toHaveLength(5);
    for (const [coins, price] of packs) {
      expect(price * 0.7).toBeGreaterThan(diamondsToCents(coinsToDiamonds(coins)));
    }
  });
});
