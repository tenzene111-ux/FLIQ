import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { getStripe, canUseStripe } from "@/lib/stripe";
import { CURRENCY, PROMOTE_PACKAGES } from "@/lib/creator-money";

export const GET = withAuth(async (_req, { user }) => {
  const [promotions, videos] = await Promise.all([
    prisma.promotion.findMany({
      where: { userId: user.id, status: { not: "pending" } },
      orderBy: { createdAt: "desc" },
      take: 20,
      include: { video: { select: { id: true, caption: true, thumbnailUrl: true } } },
    }),
    prisma.video.findMany({
      where: { userId: user.id, status: "published", privacy: "everyone" },
      orderBy: { createdAt: "desc" },
      take: 30,
      select: { id: true, caption: true, thumbnailUrl: true },
    }),
  ]);
  return jsonOk({ available: canUseStripe(), packages: PROMOTE_PACKAGES, promotions, videos });
});

const schema = z.object({ videoId: z.string().min(1), packageId: z.string().min(1) });

// Starts a card checkout for a promotion; the Stripe webhook switches it on.
export const POST = withAuth(async (req, { user }) => {
  if (!canUseStripe()) return jsonError("Promotions aren't set up yet", 503);
  const parsed = schema.safeParse(await req.json().catch(() => null));
  if (!parsed.success) return jsonError("Pick a video and a budget", 422);
  const pkg = PROMOTE_PACKAGES.find((p) => p.id === parsed.data.packageId);
  if (!pkg) return jsonError("Unknown budget", 422);
  const video = await prisma.video.findUnique({ where: { id: parsed.data.videoId } });
  if (!video || video.userId !== user.id || video.status !== "published" || video.privacy !== "everyone") {
    return jsonError("Only your own public videos can be promoted", 403);
  }

  const origin = req.nextUrl.origin;
  const session = await getStripe().checkout.sessions.create({
    mode: "payment",
    customer_email: user.email,
    line_items: [
      {
        quantity: 1,
        price_data: {
          currency: CURRENCY,
          unit_amount: pkg.budgetCents,
          product_data: { name: `Promote video — about ${pkg.targetViews.toLocaleString()} extra views` },
        },
      },
    ],
    metadata: { kind: "promotion", userId: user.id, videoId: video.id, packageId: pkg.id },
    success_url: `${origin}/settings/promote?promotion=success`,
    cancel_url: `${origin}/settings/promote?promotion=cancelled`,
  });
  if (!session.url) return jsonError("Couldn't start checkout", 500);

  await prisma.promotion.create({
    data: {
      userId: user.id,
      videoId: video.id,
      budgetCents: pkg.budgetCents,
      currency: CURRENCY,
      targetViews: pkg.targetViews,
      stripeCheckoutSessionId: session.id,
    },
  });
  return jsonOk({ url: session.url });
});
