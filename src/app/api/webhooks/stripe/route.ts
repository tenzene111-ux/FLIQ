import { NextRequest, NextResponse } from "next/server";
import Stripe from "stripe";
import { prisma } from "@/lib/db";
import { getStripe } from "@/lib/stripe";
import { getOrCreateWallet } from "@/lib/wallet";
import { move } from "@/lib/ledger";

// Stripe webhooks are the only source of truth for a completed payment — a
// client-side "success" redirect can be skipped, replayed, or spoofed, so
// coins are only ever credited here, verified against Stripe's signature,
// and guarded by the purchase's own status for idempotency (a redelivered
// webhook must not double-credit).
export async function POST(req: NextRequest) {
  const signature = req.headers.get("stripe-signature");
  const webhookSecret = process.env.STRIPE_WEBHOOK_SECRET;
  if (!signature || !webhookSecret) {
    return NextResponse.json({ error: "Webhook not configured" }, { status: 400 });
  }

  const rawBody = await req.text();
  let event: Stripe.Event;
  try {
    event = getStripe().webhooks.constructEvent(rawBody, signature, webhookSecret);
  } catch (err) {
    console.error("Stripe webhook signature verification failed", err);
    return NextResponse.json({ error: "Invalid signature" }, { status: 400 });
  }

  if (event.type === "checkout.session.completed" || event.type === "checkout.session.async_payment_succeeded") {
    const session = event.data.object as Stripe.Checkout.Session;
    if (session.metadata?.kind === "promotion") await activatePromotion(session);
    else await creditPurchase(session);
  } else if (event.type === "checkout.session.expired" || event.type === "checkout.session.async_payment_failed") {
    const session = event.data.object as Stripe.Checkout.Session;
    await prisma.coinPurchase
      .updateMany({ where: { stripeCheckoutSessionId: session.id, status: "pending" }, data: { status: "failed" } })
      .catch(() => {});
    await prisma.promotion
      .updateMany({ where: { stripeCheckoutSessionId: session.id, status: "pending" }, data: { status: "failed" } })
      .catch(() => {});
  }

  return NextResponse.json({ received: true });
}

async function creditPurchase(session: Stripe.Checkout.Session) {
  if (session.payment_status !== "paid") return;

  const pending = await prisma.coinPurchase.findUnique({ where: { stripeCheckoutSessionId: session.id }, select: { userId: true } });
  if (!pending) return;
  await getOrCreateWallet(pending.userId);

  await prisma.$transaction(async (tx) => {
    const purchase = await tx.coinPurchase.findUnique({ where: { stripeCheckoutSessionId: session.id } });
    if (!purchase || purchase.status === "completed") return; // already credited — redelivered webhook

    await tx.coinPurchase.update({
      where: { id: purchase.id },
      data: {
        status: "completed",
        completedAt: new Date(),
        stripePaymentIntentId: typeof session.payment_intent === "string" ? session.payment_intent : undefined,
      },
    });

    await move(tx, { userId: purchase.userId, currency: "coins", amount: purchase.coinAmount, kind: "purchase", refId: purchase.id });
  });
}

// A paid promotion starts delivering in For You. The status guard makes a
// redelivered webhook a no-op.
async function activatePromotion(session: Stripe.Checkout.Session) {
  if (session.payment_status !== "paid") return;
  await prisma.promotion.updateMany({
    where: { stripeCheckoutSessionId: session.id, status: "pending" },
    data: { status: "active", activatedAt: new Date() },
  });
}
