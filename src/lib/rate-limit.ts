import { kv } from "@/lib/kv";

// Fixed-window rate limiter in the shared store, so limits hold across all
// server instances. If the store is unreachable, requests are allowed
// rather than locking everyone out.

export async function rateLimit(key: string, limit: number, windowMs: number): Promise<{ ok: boolean; remaining: number }> {
  try {
    const window = Math.floor(Date.now() / windowMs);
    const count = await kv().incr(`rl:${key}:${window}`, windowMs);
    return { ok: count <= limit, remaining: Math.max(0, limit - count) };
  } catch {
    return { ok: true, remaining: limit };
  }
}
