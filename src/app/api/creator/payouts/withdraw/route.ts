import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { getStripe, isStripeConfigured } from "@/lib/stripe";
import { cashableCoins, coinsToCents, refreshPayoutStatus, MIN_PAYOUT_CENTS } from "@/lib/creator-money";

// Cashes out all available gift earnings to the creator's bank via Stripe.
// Coins are taken first, atomically, and given back if Stripe refuses the
// transfer, so a double-click or a failure can never pay out twice or lose coins.
export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, "payout", 5, 60_000))) return jsonError("Please wait a moment and try again", 429);
  if (!isStripeConfigured()) return jsonError("Payouts aren't set up yet", 503);
  const account = await refreshPayoutStatus(user.id);
  if (!account || account.status !== "active") return jsonError("Join monetization first", 403);
  if (!account.stripeAccountId || !account.payoutsEnabled) return jsonError("Finish setting up your payout account first", 403);

  const wallet = await prisma.userWallet.findUnique({ where: { userId: user.id } });
  const coins = cashableCoins(wallet);
  const amountCents = coinsToCents(coins);
  if (amountCents < MIN_PAYOUT_CENTS) return jsonError(`You need at least $${(MIN_PAYOUT_CENTS / 100).toFixed(2)} to cash out`, 400);

  const payout = await prisma.$transaction(async (tx) => {
    const taken = await tx.userWallet.updateMany({
      where: { userId: user.id, balance: { gte: coins }, earnedCoins: { gte: coins } },
      data: { balance: { decrement: coins }, earnedCoins: { decrement: coins } },
    });
    if (taken.count === 0) return null;
    return tx.payout.create({ data: { userId: user.id, coins, amountCents } });
  });
  if (!payout) return jsonError("Your balance changed, please try again", 409);

  try {
    const transfer = await getStripe().transfers.create(
      { amount: amountCents, currency: "usd", destination: account.stripeAccountId, metadata: { payoutId: payout.id, userId: user.id } },
      { idempotencyKey: `payout-${payout.id}` }
    );
    await prisma.payout.update({ where: { id: payout.id }, data: { status: "paid", stripeTransferId: transfer.id } });
    return jsonOk({ ok: true, amountCents });
  } catch (err) {
    const reason = err instanceof Error ? err.message.slice(0, 300) : "Transfer failed";
    await prisma.$transaction([
      prisma.payout.update({ where: { id: payout.id }, data: { status: "failed", failureReason: reason } }),
      prisma.userWallet.update({ where: { userId: user.id }, data: { balance: { increment: coins }, earnedCoins: { increment: coins } } }),
    ]);
    console.error("[payout] transfer failed", err);
    return jsonError("The payout couldn't be sent. Your coins are back in your balance.", 502);
  }
});
