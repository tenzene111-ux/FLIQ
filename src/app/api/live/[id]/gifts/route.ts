import { z } from "zod";
import { Prisma } from "@prisma/client";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { getOrCreateWallet } from "@/lib/wallet";
import { pushLiveEvent } from "@/lib/live-chat";
import { giftEventId, liveGiftSummary } from "@/lib/live-gifts";
import { logLiveEvent } from "@/lib/live-events";
import { moveAll, InsufficientFundsError } from "@/lib/ledger";
import { coinsToDiamonds } from "@/lib/money-rules";
import { addGiftToBattle } from "@/lib/pk";
import { giftEventFields } from "@/lib/gift-tiers";
import { announceFan, giftToFanClub } from "@/lib/fan-club";
import { checkGoal, forgetRoom } from "@/lib/live-goals";

// The host's own view of what this LIVE has earned: totals, top gifters and
// the latest gifts with who sent them.
export const GET = withAuth<{ id: string }>(async (_req, { user, params }) => {
  const stream = await prisma.liveStream.findUnique({ where: { id: params.id }, select: { userId: true } });
  if (!stream) return jsonError("Live stream not found", 404);
  if (stream.userId !== user.id) return jsonError("Only the host can see this", 403);
  return jsonOk(await liveGiftSummary(params.id));
});

// requestId: a random id the app makes once per tap. If the same request
// arrives twice (a retry after a dropped connection, a double tap), the
// second one returns the first gift instead of charging again.
const schema = z.object({
  giftId: z.string().min(1),
  quantity: z.number().int().min(1).max(99).default(1),
  requestId: z.string().min(8).max(64).optional(),
});

export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  if (!(await checkRateLimit(req, "live-gift", 30, 60_000))) return jsonError("Too many gifts sent — slow down a moment", 429);

  const stream = await prisma.liveStream.findUnique({
    where: { id: params.id },
    include: { user: { select: { id: true, username: true, avatarUrl: true } } },
  });
  if (!stream) return jsonError("Live stream not found", 404);
  if (stream.status !== "live") return jsonError("This live has ended", 400);
  if (!stream.giftsEnabled) return jsonError("Gifts are turned off for this live", 403);
  if (stream.userId === user.id) return jsonError("You can't gift your own live", 400);

  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError("Invalid gift", 422);

  const requestId = parsed.data.requestId ? `${user.id}:${parsed.data.requestId}` : undefined;
  if (requestId) {
    const already = await prisma.giftTransaction.findUnique({ where: { requestId } });
    if (already) return jsonOk({ transaction: already, duplicate: true }, 200);
  }

  const gift = await prisma.gift.findUnique({ where: { id: parsed.data.giftId } });
  if (!gift || !gift.active) return jsonError("This gift isn't available", 404);

  const totalCost = gift.coinCost * parsed.data.quantity;
  const diamonds = coinsToDiamonds(totalCost);
  await getOrCreateWallet(user.id);
  await getOrCreateWallet(stream.userId);

  try {
    const { transaction, fan } = await prisma.$transaction(async (tx) => {
      const created = await tx.giftTransaction.create({
        data: {
          senderId: user.id,
          recipientId: stream.userId,
          liveStreamId: stream.id,
          giftId: gift.id,
          quantity: parsed.data.quantity,
          coinAmount: totalCost,
          diamondAmount: diamonds,
          requestId,
        },
      });
      // Never trust a client-sent balance: the ledger only debits if the
      // server's own row covers it, atomically, inside this transaction.
      await moveAll(tx, [
        { userId: user.id, currency: "coins", amount: -totalCost, kind: "gift_sent", refId: created.id },
        ...(diamonds > 0 ? [{ userId: stream.userId, currency: "diamonds" as const, amount: diamonds, kind: "gift_received" as const, refId: created.id }] : []),
      ]);
      await tx.liveStream.update({ where: { id: stream.id }, data: { coinsEarned: { increment: totalCost } } });
      await addGiftToBattle(tx, stream.id, totalCost);
      const fan = await giftToFanClub(tx, stream.userId, user.id, gift.id, totalCost);
      return { transaction: created, fan };
    });

    // Paid from here on. If the shared store is down, the room still gets the
    // gift from the database (latestGiftEvents).
    await pushLiveEvent(stream.id, {
      id: giftEventId(transaction.id),
      type: "gift",
      userId: user.id,
      username: user.username,
      avatarUrl: user.avatarUrl,
      ...giftEventFields(gift),
      quantity: parsed.data.quantity,
      giftCoins: totalCost,
      fanLevel: fan?.level,
      fanClub: fan?.club,
    }).catch((err) => console.error("LIVE gift not announced", err));
    forgetRoom(stream.id);
    // The gift is paid and shown; these only tell the room more about it.
    await announceFan(stream.id, user, fan).catch(() => {});
    await checkGoal(stream.id, stream.user).catch(() => {});
    logLiveEvent(stream.id, "LIVE_GIFT", user.id, { giftId: gift.id, quantity: parsed.data.quantity, coinAmount: totalCost });

    return jsonOk({ transaction, fanClub: fan }, 201);
  } catch (err) {
    if (err instanceof InsufficientFundsError) return jsonError("Not enough coins for this gift", 402);
    // The same requestId raced in twice; return the one that won.
    if (requestId && err instanceof Prisma.PrismaClientKnownRequestError && err.code === "P2002") {
      const already = await prisma.giftTransaction.findUnique({ where: { requestId } });
      if (already) return jsonOk({ transaction: already, duplicate: true }, 200);
    }
    throw err;
  }
});
