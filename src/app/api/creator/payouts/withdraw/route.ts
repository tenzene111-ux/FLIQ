import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { getStripe, canUseStripe } from "@/lib/stripe";
import { cashableDiamonds, CURRENCY, formatMoney, diamondsToCents, refreshPayoutStatus, MIN_PAYOUT_CENTS, payoutBreakdown } from "@/lib/creator-money";
import { move, InsufficientFundsError } from "@/lib/ledger";

// Cashes out all available diamonds to the creator's bank via Stripe.
// Diamonds are taken first, atomically, and given back if Stripe refuses the
// transfer, so a double-click or a failure can never pay out twice or lose diamonds.
export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, "payout", 5, 60_000))) return jsonError("Please wait a moment and try again", 429);
  if (!canUseStripe()) return jsonError("Payouts aren't set up yet", 503);
  const account = await refreshPayoutStatus(user.id);
  if (!account || account.status !== "active") return jsonError("Join monetization first", 403);
  if (!account.stripeAccountId || !account.payoutsEnabled) return jsonError("Finish setting up your payout account first", 403);

  const wallet = await prisma.userWallet.findUnique({ where: { userId: user.id } });
  const diamonds = cashableDiamonds(wallet);
  const amountCents = diamondsToCents(diamonds);
  const { netCents, bankFeeCents, taxCents } = payoutBreakdown(amountCents);
  if (amountCents < MIN_PAYOUT_CENTS) return jsonError(`You need at least ${formatMoney(MIN_PAYOUT_CENTS)} to cash out`, 400);

  const payout = await prisma
    .$transaction(async (tx) => {
      const created = await tx.payout.create({ data: { userId: user.id, diamonds, amountCents, bankFeeCents, taxCents, currency: CURRENCY } });
      await move(tx, { userId: user.id, currency: "diamonds", amount: -diamonds, kind: "payout", refId: created.id });
      return created;
    })
    .catch((err) => {
      if (err instanceof InsufficientFundsError) return null;
      throw err;
    });
  if (!payout) return jsonError("Your balance changed, please try again", 409);

  try {
    const transfer = await getStripe().transfers.create(
      { amount: netCents, currency: CURRENCY, destination: account.stripeAccountId, metadata: { payoutId: payout.id, userId: user.id } },
      { idempotencyKey: `payout-${payout.id}` }
    );
    await prisma.payout.update({ where: { id: payout.id }, data: { status: "paid", stripeTransferId: transfer.id } });
    return jsonOk({ ok: true, amountCents: netCents });
  } catch (err) {
    const reason = err instanceof Error ? err.message.slice(0, 300) : "Transfer failed";
    await prisma.$transaction(async (tx) => {
      await tx.payout.update({ where: { id: payout.id }, data: { status: "failed", failureReason: reason } });
      await move(tx, { userId: user.id, currency: "diamonds", amount: diamonds, kind: "payout_reversal", refId: payout.id });
    });
    console.error("[payout] transfer failed", err);
    return jsonError("The payout couldn't be sent. Your diamonds are back in your balance.", 502);
  }
});
