import type { Prisma, PkBattle } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { agoraUid } from "./agora.js";
import { pushLiveEvent } from "./live-chat.js";

/**
 * PK battles: two hosts who are LIVE face off for a few minutes. Each
 * host's camera is relayed into the other room (Agora media relay), so both
 * audiences see both hosts side by side. Coins gifted in a room while the
 * battle runs count toward that room's host. Highest score wins.
 *
 * Battles end on their own: whoever looks at a battle after its end time
 * (a stage poll, a gift) settles it, exactly once.
 */
export const PK_DURATIONS = [180, 300, 600] as const; // 3, 5 or 10 minutes
export const PK_INVITE_TTL_MS = 30_000; // an unanswered invite lapses after 30 seconds
export const PK_RESULT_SHOW_MS = 20_000; // rooms keep showing the result this long

const BRIEF_USER = { id: true, username: true, displayName: true, avatarUrl: true } as const;

/** Settles a battle whose time is up, or lapses an unanswered invite. Returns the fresh row. */
export async function settle(battle: PkBattle): Promise<PkBattle> {
  const now = Date.now();
  if (battle.status === "invited" && now - battle.createdAt.getTime() > PK_INVITE_TTL_MS) {
    await prisma.pkBattle.updateMany({ where: { id: battle.id, status: "invited" }, data: { status: "cancelled", endedAt: new Date() } });
    return prisma.pkBattle.findUniqueOrThrow({ where: { id: battle.id } });
  }
  if (battle.status === "active" && battle.endsAt && battle.endsAt.getTime() <= now) {
    const fresh = await prisma.pkBattle.findUniqueOrThrow({ where: { id: battle.id } });
    const winnerId = fresh.scoreA === fresh.scoreB ? null : fresh.scoreA > fresh.scoreB ? fresh.hostAId : fresh.hostBId;
    // Only one request gets to settle it (and announce the result).
    const won = await prisma.pkBattle.updateMany({
      where: { id: battle.id, status: "active" },
      data: { status: "ended", endedAt: new Date(), winnerId },
    });
    if (won.count === 1) await announceResult(fresh, winnerId);
    return prisma.pkBattle.findUniqueOrThrow({ where: { id: battle.id } });
  }
  return battle;
}

async function announceResult(b: PkBattle, winnerId: string | null) {
  const winner = winnerId ? await prisma.user.findUnique({ where: { id: winnerId }, select: BRIEF_USER }) : null;
  const text = winner ? `won the PK ${Math.max(b.scoreA, b.scoreB)} to ${Math.min(b.scoreA, b.scoreB)}` : `PK ended in a draw, ${b.scoreA} to ${b.scoreB}`;
  for (const room of [b.roomAId, b.roomBId]) {
    await pushLiveEvent(room, {
      type: "join",
      userId: winner?.id ?? b.hostAId,
      username: winner?.username ?? "PK",
      avatarUrl: winner?.avatarUrl ?? null,
      text,
    }).catch(() => {});
  }
}

/** The battle a room is in now (or just finished), settled if due. */
export async function currentBattle(roomId: string): Promise<PkBattle | null> {
  const recent = new Date(Date.now() - PK_RESULT_SHOW_MS);
  const battle = await prisma.pkBattle.findFirst({
    where: {
      OR: [{ roomAId: roomId }, { roomBId: roomId }],
      AND: [{ OR: [{ status: { in: ["invited", "active"] } }, { status: "ended", endedAt: { gte: recent } }] }],
    },
    orderBy: { createdAt: "desc" },
  });
  if (!battle) return null;
  const settled = await settle(battle);
  if (settled.status === "cancelled" || settled.status === "declined") return null;
  return settled;
}

/** Whether a room is busy with a battle (inviting, invited or fighting). */
export async function isInBattle(roomId: string) {
  const b = await currentBattle(roomId);
  return Boolean(b && (b.status === "invited" || b.status === "active"));
}

async function topGifters(roomId: string, since: Date, until: Date | null) {
  const rows = await prisma.giftTransaction.groupBy({
    by: ["senderId"],
    where: { liveStreamId: roomId, createdAt: { gte: since, ...(until ? { lte: until } : {}) } },
    _sum: { coinAmount: true },
    orderBy: { _sum: { coinAmount: "desc" } },
    take: 3,
  });
  if (rows.length === 0) return [];
  const users = await prisma.user.findMany({ where: { id: { in: rows.map((r) => r.senderId) } }, select: BRIEF_USER });
  return rows.map((r) => ({ user: users.find((u) => u.id === r.senderId)!, coins: r._sum.coinAmount ?? 0 })).filter((r) => r.user);
}

/** A battle as one room sees it: "us" is this room's host, "them" the other room's. */
export async function battleView(b: PkBattle, roomId: string, viewerId: string) {
  const weAreA = b.roomAId === roomId;
  const [hosts, ourTop, theirTop] = await Promise.all([
    prisma.user.findMany({ where: { id: { in: [b.hostAId, b.hostBId] } }, select: BRIEF_USER }),
    b.startedAt ? topGifters(roomId, b.startedAt, b.endedAt) : Promise.resolve([]),
    b.startedAt ? topGifters(weAreA ? b.roomBId : b.roomAId, b.startedAt, b.endedAt) : Promise.resolve([]),
  ]);
  const usHost = hosts.find((h) => h.id === (weAreA ? b.hostAId : b.hostBId))!;
  const themHost = hosts.find((h) => h.id === (weAreA ? b.hostBId : b.hostAId))!;
  return {
    id: b.id,
    status: b.status as "invited" | "active" | "ended",
    durationSec: b.durationSec,
    endsAt: b.endsAt,
    secondsLeft: b.endsAt ? Math.max(0, Math.ceil((b.endsAt.getTime() - Date.now()) / 1000)) : null,
    us: { host: usHost, score: weAreA ? b.scoreA : b.scoreB, topGifters: ourTop },
    them: { host: themHost, score: weAreA ? b.scoreB : b.scoreA, roomId: weAreA ? b.roomBId : b.roomAId, uid: agoraUid(themHost.id), topGifters: theirTop },
    result: b.status !== "ended" ? null : b.winnerId === null ? "draw" : b.winnerId === usHost.id ? "us" : "them",
    // Only the invited host answers an invite; only hosts end a battle early.
    canRespond: b.status === "invited" && viewerId === b.hostBId,
    canEnd: b.status === "active" && (viewerId === b.hostAId || viewerId === b.hostBId),
    waitingForAnswer: b.status === "invited" && viewerId === b.hostAId,
  };
}

/** Counts a gift's coins toward any battle its room is fighting right now. */
export async function addGiftToBattle(tx: Prisma.TransactionClient, roomId: string, coins: number) {
  const now = new Date();
  await tx.pkBattle.updateMany({ where: { roomAId: roomId, status: "active", endsAt: { gt: now } }, data: { scoreA: { increment: coins } } });
  await tx.pkBattle.updateMany({ where: { roomBId: roomId, status: "active", endsAt: { gt: now } }, data: { scoreB: { increment: coins } } });
}

/** Ends (or cancels) any battle a room is in, e.g. when its LIVE ends. */
export async function endBattlesFor(roomId: string) {
  const now = new Date();
  const where = { OR: [{ roomAId: roomId }, { roomBId: roomId }] };
  await prisma.pkBattle.updateMany({ where: { ...where, status: "invited" }, data: { status: "cancelled", endedAt: now } });
  const active = await prisma.pkBattle.findMany({ where: { ...where, status: "active" } });
  for (const b of active) {
    await prisma.pkBattle.updateMany({ where: { id: b.id, status: "active" }, data: { endsAt: now } });
    await settle({ ...b, endsAt: now });
  }
}
