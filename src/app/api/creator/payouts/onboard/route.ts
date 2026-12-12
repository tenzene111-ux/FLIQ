import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { getStripe, isStripeConfigured } from "@/lib/stripe";

// Sends the creator to Stripe's hosted onboarding to add their bank details
// and identity — Fliq never sees or stores bank details.
export const POST = withAuth(async (req, { user }) => {
  if (!isStripeConfigured()) return jsonError("Payouts aren't set up yet", 503);
  const account = await prisma.creatorAccount.findUnique({ where: { userId: user.id } });
  if (!account || account.status !== "active") return jsonError("Join monetization first", 403);

  const stripe = getStripe();
  let stripeAccountId = account.stripeAccountId;
  if (!stripeAccountId) {
    const created = await stripe.accounts.create({
      type: "express",
      email: user.email,
      capabilities: { transfers: { requested: true } },
      business_type: "individual",
      metadata: { userId: user.id },
    });
    stripeAccountId = created.id;
    await prisma.creatorAccount.update({ where: { userId: user.id }, data: { stripeAccountId } });
  }

  const origin = req.nextUrl.origin;
  const link = await stripe.accountLinks.create({
    account: stripeAccountId,
    type: "account_onboarding",
    refresh_url: `${origin}/settings/payouts?onboarding=retry`,
    return_url: `${origin}/settings/payouts?onboarding=done`,
  });
  return jsonOk({ url: link.url });
});
