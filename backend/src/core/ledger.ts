import type { Prisma } from "@prisma/client";

/**
 * The money ledger. Every change to a wallet's coins or diamonds goes through
 * `move`, inside a database transaction, and leaves a LedgerEntry row behind.
 *
 * - Coins: bought (Stripe on the web, app stores on phones), spent on gifts.
 * - Diamonds: earned by hosts from gifts, cashed out through payouts.
 *
 * A debit only happens if the balance covers it (checked by the database
 * itself, so two requests at once can't overspend), and the
 * (kind, refId, user, currency) unique key means the same gift, purchase or
 * payout can never be recorded twice.
 */
export type Currency = "coins" | "diamonds";
export type LedgerKind =
  | "starter"
  | "purchase"
  | "gift_sent"
  | "gift_received"
  | "payout"
  | "payout_reversal"
  | "adjustment"
  | "ai_question"
  | "ai_translation"
  | "event_ticket"
  | "event_refund"
  | "event_ticket_sale"
  | "deal_escrow"
  | "deal_payment"
  | "deal_refund"
  | "dream_charge"
  | "dream_refund"
  | "realm_ai"
  | "realm_ai_refund";

export class InsufficientFundsError extends Error {
  constructor(public currency: Currency) {
    super(`INSUFFICIENT_${currency.toUpperCase()}`);
  }
}

export type Move = { userId: string; currency: Currency; amount: number; kind: LedgerKind; refId?: string };

/** Applies one change to a wallet and records it. The wallet must already exist. */
export async function move(tx: Prisma.TransactionClient, m: Move) {
  if (!Number.isInteger(m.amount) || m.amount === 0) throw new Error(`Invalid ledger amount ${m.amount}`);
  const field = m.currency === "coins" ? "balance" : "diamonds";

  if (m.amount < 0) {
    const debited = await tx.userWallet.updateMany({
      where: { userId: m.userId, [field]: { gte: -m.amount } },
      data: { [field]: { increment: m.amount } },
    });
    if (debited.count === 0) throw new InsufficientFundsError(m.currency);
  } else {
    await tx.userWallet.update({ where: { userId: m.userId }, data: { [field]: { increment: m.amount } } });
  }

  const wallet = await tx.userWallet.findUniqueOrThrow({ where: { userId: m.userId }, select: { balance: true, diamonds: true } });
  return tx.ledgerEntry.create({
    data: {
      userId: m.userId,
      currency: m.currency,
      amount: m.amount,
      balanceAfter: m.currency === "coins" ? wallet.balance : wallet.diamonds,
      kind: m.kind,
      refId: m.refId,
    },
  });
}

/** Applies several changes in order (e.g. both sides of a gift). */
export async function moveAll(tx: Prisma.TransactionClient, moves: Move[]) {
  for (const m of moves) await move(tx, m);
}
