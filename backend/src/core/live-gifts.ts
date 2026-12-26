import { prisma } from "../prisma/client.js";

// What a host has received in one LIVE: the running total on their screen and
// the list behind it (who sent what, for how many coins). Read from the gift
// records, not from chat, so it's complete even if the host's phone missed a
// moment. Shared with the API (backend/src/core/live-gifts.ts).

const BRIEF_USER = { id: true, username: true, displayName: true, avatarUrl: true, isVerified: true } as const;
const RECENT = 100;
const TOP = 10;

export async function liveGiftSummary(liveStreamId: string) {
  const where = { liveStreamId };
  const [total, bySender, recent] = await Promise.all([
    prisma.giftTransaction.aggregate({ where, _sum: { coinAmount: true, diamondAmount: true, quantity: true } }),
    prisma.giftTransaction.groupBy({
      by: ["senderId"],
      where,
      _sum: { coinAmount: true },
      orderBy: [{ _sum: { coinAmount: "desc" } }, { senderId: "asc" }],
      take: TOP,
    }),
    prisma.giftTransaction.findMany({
      where,
      orderBy: [{ createdAt: "desc" }, { id: "desc" }],
      take: RECENT,
      include: { sender: { select: BRIEF_USER }, gift: { select: { name: true, emoji: true, iconUrl: true } } },
    }),
  ]);
  const users = await prisma.user.findMany({ where: { id: { in: bySender.map((s) => s.senderId) } }, select: BRIEF_USER });
  return {
    coins: total._sum.coinAmount ?? 0,
    diamonds: total._sum.diamondAmount ?? 0,
    giftCount: total._sum.quantity ?? 0,
    topGifters: bySender.flatMap((s) => {
      const user = users.find((u) => u.id === s.senderId);
      return user ? [{ user, coins: s._sum.coinAmount ?? 0 }] : [];
    }),
    gifts: recent.map((g) => ({
      id: g.id,
      user: g.sender,
      gift: g.gift,
      quantity: g.quantity,
      coins: g.coinAmount,
      diamonds: g.diamondAmount,
      createdAt: g.createdAt,
    })),
  };
}
