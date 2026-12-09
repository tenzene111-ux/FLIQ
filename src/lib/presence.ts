import { kv } from "@/lib/kv";

// Online presence: a user is "online" if one of their signed-in requests
// touched this in the last few minutes. Kept in the shared store so it's
// the same on every server instance.

const ONLINE_WINDOW_MS = 3 * 60 * 1000;
const WRITE_EVERY_MS = 30_000; // don't write on every single request
const key = (userId: string) => `presence:${userId}`;
const recentWrites = new Map<string, number>();

export function touchPresence(userId: string) {
  const now = Date.now();
  if (now - (recentWrites.get(userId) ?? 0) < WRITE_EVERY_MS) return;
  recentWrites.set(userId, now);
  // 24h expiry so "last seen" survives for a day.
  kv()
    .set(key(userId), String(now), { px: 86_400_000 })
    .catch(() => {});
}

export async function getLastSeenMany(userIds: string[]): Promise<Map<string, number>> {
  const out = new Map<string, number>();
  for (let i = 0; i < userIds.length; i += 500) {
    const batch = userIds.slice(i, i + 500);
    const vals = await kv().mget(batch.map(key)).catch(() => batch.map(() => null));
    batch.forEach((id, j) => vals[j] && out.set(id, Number(vals[j])));
  }
  return out;
}

export async function getLastSeen(userId: string): Promise<number | null> {
  return (await getLastSeenMany([userId])).get(userId) ?? null;
}

export async function isOnline(userId: string): Promise<boolean> {
  const t = await getLastSeen(userId);
  return !!t && Date.now() - t < ONLINE_WINDOW_MS;
}

export function isRecent(lastSeen: number | null | undefined) {
  return !!lastSeen && Date.now() - lastSeen < ONLINE_WINDOW_MS;
}
