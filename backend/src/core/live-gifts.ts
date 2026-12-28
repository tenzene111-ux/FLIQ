import { prisma } from "../prisma/client.js";
import { giftEventFields } from "./gift-tiers.js";
import type { LiveEvent } from "./live-chat.js";

// What a host has received in one LIVE: the running total on their screen and
// the list behind it (who sent what, for how many coins). Read from the gift
// records, not from chat, so it's complete even if the host's phone missed a
// moment. Shared with the API (backend/src/core/live-gifts.ts).

const BRIEF_USER = { id: true, username: true, displayName: true, avatarUrl: true, isVerified: true } as const;
const RECENT = 100;
const TOP = 10;
const RANKING = 50;

/** Who gave the most in this LIVE, most first. */
export async function topGivers(where: { liveStreamId: string } | { recipientId: string; liveStreamId: { not: null }; createdAt: { gte: Date } }, take: number) {
  const rows = await prisma.giftTransaction.groupBy({
    by: ["senderId"],
    where,
    _sum: { coinAmount: true },
    orderBy: [{ _sum: { coinAmount: "desc" } }, { senderId: "asc" }],
    take,
  });
  const users = await prisma.user.findMany({ where: { id: { in: rows.map((r) => r.senderId) } }, select: BRIEF_USER });
  return rows.flatMap((r) => {
    const user = users.find((u) => u.id === r.senderId);
    return user ? [{ user, coins: r._sum.coinAmount ?? 0 }] : [];
  });
}

/**
 * The gift ranking anyone in the LIVE can open: this LIVE, or the host's last
 * 7 days, with where the viewer stands and what they need to move up.
 */
export async function giftRanking(stream: { id: string; userId: string }, viewerId: string, period: "live" | "week") {
  const where =
    period === "week"
      ? { recipientId: stream.userId, liveStreamId: { not: null }, createdAt: { gte: new Date(Date.now() - 7 * 86_400_000) } }
      : { liveStreamId: stream.id };
  const [top, mine] = await Promise.all([
    topGivers(where, RANKING),
    prisma.giftTransaction.aggregate({ where: { ...where, senderId: viewerId }, _sum: { coinAmount: true } }),
  ]);
  const coins = mine._sum.coinAmount ?? 0;
  let rank: number | null = null;
  let toNext: number | null = null;
  if (viewerId !== stream.userId) {
    const at = top.findIndex((t) => t.user.id === viewerId);
    if (at >= 0) rank = at + 1;
    const above = at > 0 ? top[at - 1] : at === -1 ? top[top.length - 1] : null;
    if (above) toNext = above.coins - coins + 1;
  }
  return { period, top, me: { rank, coins, toNext } };
}

export async function liveGiftSummary(liveStreamId: string) {
  const where = { liveStreamId };
  const [total, topGifters, recent] = await Promise.all([
    prisma.giftTransaction.aggregate({ where, _sum: { coinAmount: true, diamondAmount: true, quantity: true } }),
    topGivers(where, TOP),
    prisma.giftTransaction.findMany({
      where,
      orderBy: [{ createdAt: "desc" }, { id: "desc" }],
      take: RECENT,
      include: { sender: { select: BRIEF_USER }, gift: { select: { name: true, emoji: true, iconUrl: true } } },
    }),
  ]);
  return {
    coins: total._sum.coinAmount ?? 0,
    diamonds: total._sum.diamondAmount ?? 0,
    giftCount: total._sum.quantity ?? 0,
    topGifters,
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

// Every phone in a LIVE asks for new events every 2 seconds, so the latest
// gifts are read from the database at most once a second per room.
const LATEST_MS = 60_000;
const latest = new Map<string, { at: number; gifts: Promise<LiveEvent[]> }>();

/** The id a gift's event has in the room, wherever the event is read from. */
export const giftEventId = (transactionId: string) => `gift-${transactionId}`;

/** The last minute's gifts in a LIVE as room events, oldest first. */
export function latestGiftEvents(liveStreamId: string): Promise<LiveEvent[]> {
  const now = Date.now();
  const hit = latest.get(liveStreamId);
  if (hit && now - hit.at < 1000) return hit.gifts;
  if (latest.size > 500) latest.clear();
  const gifts = loadLatest(liveStreamId, new Date(now - LATEST_MS)).catch((err) => {
    console.error("Could not read the latest LIVE gifts", err);
    return [];
  });
  latest.set(liveStreamId, { at: now, gifts });
  return gifts;
}

async function loadLatest(liveStreamId: string, from: Date): Promise<LiveEvent[]> {
  const rows = await prisma.giftTransaction.findMany({
    where: { liveStreamId, createdAt: { gte: from } },
    orderBy: [{ createdAt: "desc" }, { id: "desc" }],
    take: 30,
    include: { sender: { select: BRIEF_USER }, gift: true },
  });
  return rows.reverse().map((r) => ({
    id: giftEventId(r.id),
    type: "gift",
    userId: r.senderId,
    username: r.sender.username,
    avatarUrl: r.sender.avatarUrl,
    ...giftEventFields(r.gift),
    quantity: r.quantity,
    giftCoins: r.coinAmount,
    createdAt: r.createdAt.getTime(),
  }));
}
