import { z } from "zod";
import { prisma } from "../prisma/client.js";
import { fanClubInRoom, DEFAULT_CLUB_NAME } from "./fan-club.js";
import { serializeGift } from "./gift-tiers.js";
import { deletedEventIds, getPinnedMessage, pushLiveEvent } from "./live-chat.js";
import { topGivers } from "./live-gifts.js";
import { blockedMessage, moderateText } from "./moderation.js";
import { type Reply, fail, ok } from "./route-reply.js";

// LIVE goals, like TikTok's: the host picks up to 3 gifts and how many of each
// they hope for, viewers see the progress and tap it to send one, and the room
// is told when the goal is reached. Progress is counted from the gift records.

export const MAX_GOAL_GIFTS = 3;

const goalSchema = z.object({
  description: z.string().trim().max(60).default(""),
  gifts: z
    .array(z.object({ giftId: z.string().min(1).max(40), target: z.number().int().min(1).max(9999) }))
    .min(1)
    .max(MAX_GOAL_GIFTS)
    .refine((g) => new Set(g.map((x) => x.giftId)).size === g.length),
});
type Item = { giftId: string; target: number };

export async function goalView(liveStreamId: string) {
  const goal = await prisma.liveGoal.findUnique({ where: { liveStreamId } });
  if (!goal) return null;
  const items = JSON.parse(goal.items) as Item[];
  const ids = items.map((i) => i.giftId);
  const [gifts, sent] = await Promise.all([
    prisma.gift.findMany({ where: { id: { in: ids } }, select: { id: true, name: true, emoji: true, iconUrl: true, coinCost: true, tier: true, animationUrl: true } }),
    prisma.giftTransaction.groupBy({
      by: ["giftId"],
      where: { liveStreamId, giftId: { in: ids }, createdAt: { gte: goal.startedAt } },
      _sum: { quantity: true },
    }),
  ]);
  const list = items.flatMap((i) => {
    const gift = gifts.find((g) => g.id === i.giftId);
    return gift ? [{ gift: serializeGift(gift), target: i.target, count: sent.find((s) => s.giftId === i.giftId)?._sum.quantity ?? 0 }] : [];
  });
  return { description: goal.description, items: list, reached: list.length > 0 && list.every((i) => i.count >= i.target) };
}

/** After a gift: tells the room, once, when the goal is complete. */
export async function checkGoal(liveStreamId: string, host: { id: string; username: string; avatarUrl: string | null }) {
  const open = await prisma.liveGoal.findFirst({ where: { liveStreamId, reachedAt: null }, select: { id: true } });
  if (!open || !(await goalView(liveStreamId))?.reached) return;
  const { count } = await prisma.liveGoal.updateMany({ where: { id: open.id, reachedAt: null }, data: { reachedAt: new Date() } });
  if (count) {
    await pushLiveEvent(liveStreamId, { type: "goal", userId: host.id, username: host.username, avatarUrl: host.avatarUrl, text: "reached the LIVE goal! 🎉" });
  }
}

/** PUT sets the goal, DELETE takes it down (/api/live/:id/goal). Host only. */
export async function liveGoal(method: string, liveStreamId: string, me: string, body: unknown): Promise<Reply> {
  const stream = await prisma.liveStream.findUnique({ where: { id: liveStreamId }, select: { userId: true, status: true, giftsEnabled: true } });
  if (!stream) return fail("Live stream not found", 404);
  if (stream.userId !== me) return fail("Only the host can set the goal", 403);
  if (method === "DELETE") {
    await prisma.liveGoal.deleteMany({ where: { liveStreamId } });
    forgetRoom(liveStreamId);
    return ok({ goal: null });
  }
  if (stream.status !== "live") return fail("This live has ended", 400);
  if (!stream.giftsEnabled) return fail("Turn on gifts to set a goal", 400);
  const parsed = goalSchema.safeParse(body);
  if (!parsed.success) return fail(`Pick 1 to ${MAX_GOAL_GIFTS} different gifts and how many of each`, 422);
  const { description, gifts } = parsed.data;
  const ids = gifts.map((g) => g.giftId);
  if ((await prisma.gift.count({ where: { id: { in: ids }, active: true } })) !== ids.length) return fail("One of these gifts isn't available", 404);
  if (description) {
    const verdict = await moderateText(description);
    if (verdict.verdict === "block") return fail(blockedMessage(verdict), 422);
  }
  const items = JSON.stringify(gifts);
  const before = await prisma.liveGoal.findUnique({ where: { liveStreamId }, select: { items: true } });
  const sameGifts = before && (JSON.parse(before.items) as Item[]).map((i) => i.giftId).sort().join() === [...ids].sort().join();
  if (sameGifts) {
    // Only the numbers or words changed: gifts already sent still count.
    await prisma.liveGoal.update({ where: { liveStreamId }, data: { description, items, reachedAt: (await reachedWith(liveStreamId, gifts)) ? new Date() : null } });
  } else {
    // Made anew so the database's own clock says when counting starts.
    await prisma.$transaction([
      prisma.liveGoal.deleteMany({ where: { liveStreamId } }),
      prisma.liveGoal.create({ data: { liveStreamId, description, items } }),
    ]);
  }
  forgetRoom(liveStreamId);
  return ok({ goal: await goalView(liveStreamId) });
}

async function reachedWith(liveStreamId: string, gifts: Item[]) {
  const now = await goalView(liveStreamId);
  return Boolean(now && gifts.every((g) => (now.items.find((i) => i.gift.id === g.giftId)?.count ?? 0) >= g.target));
}

// What everyone in a room sees the same is asked for by every viewer every few
// seconds, so each server keeps it for a moment.
const KEEP_MS = 1500;
const rooms = new Map<string, { at: number; value: ReturnType<typeof loadRoom> }>();

async function loadRoom(stream: { id: string; userId: string }) {
  const [goal, topGifters, club, moderators, pinned, removed] = await Promise.all([
    goalView(stream.id),
    topGivers({ liveStreamId: stream.id }, 3),
    prisma.fanClub.findUnique({ where: { hostId: stream.userId }, select: { name: true, enabled: true } }),
    prisma.liveModerator.findMany({ where: { liveStreamId: stream.id }, select: { userId: true } }),
    // The shared store may be down; the room still works without these.
    getPinnedMessage(stream.id).catch(() => null),
    deletedEventIds(stream.id).catch(() => [] as string[]),
  ]);
  return { goal, topGifters, club, moderators: new Set(moderators.map((m) => m.userId)), pinned, removed };
}

export function forgetRoom(liveStreamId: string) {
  rooms.delete(liveStreamId);
}

/** The goal, the top 3 gifters, the Fan Club, the pinned comment and what was taken down, for the room's regular update. */
export async function roomExtras(stream: { id: string; userId: string; status: string }, viewer: { id: string; username: string; avatarUrl: string | null }) {
  const now = Date.now();
  let kept = rooms.get(stream.id);
  if (!kept || now - kept.at > KEEP_MS) {
    if (rooms.size > 500) rooms.clear();
    kept = { at: now, value: loadRoom(stream) };
    rooms.set(stream.id, kept);
    kept.value.catch(() => rooms.delete(stream.id));
  }
  const { goal, topGifters, club, moderators, pinned, removed } = await kept.value;
  return {
    goal,
    topGifters,
    pinned: pinned && !removed.includes(pinned.id) ? { id: pinned.id, username: pinned.username, text: pinned.text ?? "" } : null,
    removed,
    canModerate: stream.userId === viewer.id || moderators.has(viewer.id),
    fanClub: club && !club.enabled ? null : { name: club?.name ?? DEFAULT_CLUB_NAME, me: club ? await fanClubInRoom(stream, viewer) : null },
  };
}
