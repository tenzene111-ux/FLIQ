import { kv } from "@/lib/kv";

// Live chat, reactions and gifts for a LIVE, kept in the shared store (see
// kv.ts) so every server instance sees the same chat. Live chat is
// transient by nature: it's kept for a day at most and cleared when the
// LIVE ends.

export interface LiveEvent {
  id: string;
  type: "chat" | "reaction" | "join" | "gift" | "fan" | "goal"; // fan: joined or levelled up; goal: the LIVE goal was reached
  userId: string;
  username: string;
  avatarUrl: string | null;
  text?: string;
  emoji?: string;
  giftId?: string;
  giftName?: string;
  giftEmoji?: string;
  giftTier?: number;
  giftAnimationUrl?: string;
  giftSoundUrl?: string;
  giftIconUrl?: string;
  quantity?: number;
  giftCoins?: number; // what the sender paid for the whole gift
  fanLevel?: number; // the sender's level in the host's Fan Club
  fanClub?: string; // that club's name, shown on the badge
  deleted?: boolean;
  createdAt: number;
}

const DAY = 86_400_000;
const MAX_EVENTS = 300;
const k = {
  events: (s: string) => `live:${s}:events`,
  deleted: (s: string) => `live:${s}:deleted`,
  pinned: (s: string) => `live:${s}:pinned`,
  slow: (s: string, u: string) => `live:${s}:slow:${u}`,
  reactions: (s: string) => `live:${s}:reactions`,
  flushLock: (s: string) => `live:${s}:reactions:lock`,
};

export async function pushLiveEvent(streamId: string, event: Omit<LiveEvent, "id" | "createdAt"> & { id?: string }) {
  const now = Date.now();
  const full: LiveEvent = { ...event, id: event.id ?? `${now}-${Math.random().toString(36).slice(2, 8)}`, createdAt: now };
  await kv().pushCapped(k.events(streamId), JSON.stringify(full), MAX_EVENTS, DAY);
  return full;
}

async function readEvents(streamId: string): Promise<LiveEvent[]> {
  const [raw, deleted] = await Promise.all([kv().lrange(k.events(streamId)), kv().smembers(k.deleted(streamId))]);
  const gone = new Set(deleted);
  return raw.map((r) => {
    const e = JSON.parse(r) as LiveEvent;
    return gone.has(e.id) ? { ...e, deleted: true, text: undefined } : e;
  });
}

/**
 * What happened in the room after `sinceId`. `paidGifts` are the latest gifts
 * from the database: any that the shared store doesn't have (it was down when
 * the gift was paid, or is down now) are added, so a gift always shows. The
 * app and the website skip events they already have, by id.
 */
export async function getLiveEventsSince(streamId: string, sinceId?: string | null, paidGifts: LiveEvent[] = []): Promise<LiveEvent[]> {
  const list = await readEvents(streamId).catch((err) => {
    console.error("LIVE chat store is unreachable", err);
    return [] as LiveEvent[];
  });
  const known = new Set(list.map((e) => e.id));
  const missing = paidGifts.filter((g) => !known.has(g.id) && g.id !== sinceId);
  const idx = sinceId ? list.findIndex((e) => e.id === sinceId) : -1;
  return [...(idx === -1 ? list.slice(-50) : list.slice(idx + 1)), ...missing];
}

export async function deleteLiveEvent(streamId: string, eventId: string): Promise<boolean> {
  const list = await readEvents(streamId);
  if (!list.some((e) => e.id === eventId)) return false;
  await kv().sadd(k.deleted(streamId), eventId, DAY);
  const pinned = await getPinnedMessage(streamId);
  if (pinned?.id === eventId) await clearPinnedMessage(streamId);
  return true;
}

export async function setPinnedMessage(streamId: string, eventId: string): Promise<LiveEvent | null> {
  const list = await readEvents(streamId);
  const event = list.find((e) => e.id === eventId && e.type === "chat" && !e.deleted);
  if (!event) return null;
  await kv().set(k.pinned(streamId), JSON.stringify(event), { px: DAY });
  return event;
}

export async function clearPinnedMessage(streamId: string) {
  await kv().del(k.pinned(streamId));
}

export async function getPinnedMessage(streamId: string): Promise<LiveEvent | null> {
  const raw = await kv().get(k.pinned(streamId));
  return raw ? (JSON.parse(raw) as LiveEvent) : null;
}

/** Ids of messages the host or a moderator took down, for screens that already show them. */
export async function deletedEventIds(streamId: string): Promise<string[]> {
  return kv().smembers(k.deleted(streamId));
}

/** Slow-mode check: true if the user may post now, given the stream's configured cooldown. */
export async function canPostMessage(streamId: string, userId: string, slowModeSeconds: number): Promise<boolean> {
  if (slowModeSeconds <= 0) return true;
  return kv().set(k.slow(streamId, userId), "1", { px: slowModeSeconds * 1000, nx: true });
}

export async function clearLiveEvents(streamId: string) {
  await Promise.all([kv().del(k.events(streamId)), kv().del(k.deleted(streamId)), kv().del(k.pinned(streamId))]);
}

// Reactions can arrive many times a second, so instead of one database write
// per tap they're counted in the shared store and added to
// LiveStream.reactionCount at most every few seconds, by whichever request
// gets there first.
export async function bumpPendingReactionCount(streamId: string) {
  await kv().incr(k.reactions(streamId), DAY);
}

export async function flushReactionCount(streamId: string, apply: (count: number) => Promise<unknown>, force = false) {
  if (!force && !(await kv().set(k.flushLock(streamId), "1", { px: 3000, nx: true }))) return;
  const count = Number((await kv().getdel(k.reactions(streamId))) ?? 0);
  if (count > 0) await apply(count);
}
