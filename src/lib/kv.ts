/**
 * Shared fast storage for short-lived state: LIVE chat, online presence,
 * typing indicators and rate limits.
 *
 * On Vercel every request can land on a different server instance, so state
 * kept in one instance's memory is invisible to the others (LIVE chat
 * messages vanish, rate limits don't hold). With Redis configured, all
 * instances share it. Uses Upstash's REST API, which works from serverless
 * functions with no connection management.
 *
 * Env (either pair; the Vercel Marketplace "Upstash for Redis" integration
 * adds the KV_* names automatically):
 *   UPSTASH_REDIS_REST_URL / UPSTASH_REDIS_REST_TOKEN
 *   KV_REST_API_URL / KV_REST_API_TOKEN
 *
 * Without them, an in-memory store with the same behavior is used — fine for
 * local development and a single server.
 */

type Cmd = (string | number)[];

export interface KV {
  get(key: string): Promise<string | null>;
  mget(keys: string[]): Promise<(string | null)[]>;
  /** SET with optional expiry (ms) and NX; returns false if NX and the key existed */
  set(key: string, value: string, opts?: { px?: number; nx?: boolean }): Promise<boolean>;
  del(key: string): Promise<void>;
  getdel(key: string): Promise<string | null>;
  /** INCR; sets the expiry when the key is new. Returns the new value. */
  incr(key: string, pxIfNew?: number): Promise<number>;
  /** RPUSH then keep only the newest `max` items; refreshes expiry */
  pushCapped(key: string, value: string, max: number, px: number): Promise<void>;
  lrange(key: string): Promise<string[]>;
  sadd(key: string, member: string, px: number): Promise<void>;
  smembers(key: string): Promise<string[]>;
  /** ZADD member with score; refreshes expiry */
  zadd(key: string, score: number, member: string, px: number): Promise<void>;
  /** members with score >= min */
  zrangeFrom(key: string, min: number): Promise<string[]>;
}

export function isSharedKvConfigured() {
  return Boolean(
    (process.env.UPSTASH_REDIS_REST_URL && process.env.UPSTASH_REDIS_REST_TOKEN) ||
      (process.env.KV_REST_API_URL && process.env.KV_REST_API_TOKEN)
  );
}

class UpstashKV implements KV {
  constructor(
    private url: string,
    private token: string
  ) {}

  private async pipeline(cmds: Cmd[]): Promise<unknown[]> {
    const res = await fetch(`${this.url}/pipeline`, {
      method: "POST",
      headers: { Authorization: `Bearer ${this.token}`, "Content-Type": "application/json" },
      body: JSON.stringify(cmds),
      cache: "no-store",
    });
    if (!res.ok) throw new Error(`Redis error ${res.status}`);
    const out = (await res.json()) as { result?: unknown; error?: string }[];
    const err = out.find((r) => r.error);
    if (err) throw new Error(`Redis error: ${err.error}`);
    return out.map((r) => r.result);
  }
  private async one<T>(cmd: Cmd) {
    return (await this.pipeline([cmd]))[0] as T;
  }

  get(key: string) {
    return this.one<string | null>(["GET", key]);
  }
  async mget(keys: string[]) {
    if (keys.length === 0) return [];
    return this.one<(string | null)[]>(["MGET", ...keys]);
  }
  async set(key: string, value: string, opts?: { px?: number; nx?: boolean }) {
    const cmd: Cmd = ["SET", key, value];
    if (opts?.px) cmd.push("PX", Math.ceil(opts.px));
    if (opts?.nx) cmd.push("NX");
    return (await this.one<string | null>(cmd)) === "OK";
  }
  async del(key: string) {
    await this.one(["DEL", key]);
  }
  getdel(key: string) {
    return this.one<string | null>(["GETDEL", key]);
  }
  async incr(key: string, pxIfNew?: number) {
    const cmds: Cmd[] = [["INCR", key]];
    if (pxIfNew) cmds.push(["PEXPIRE", key, Math.ceil(pxIfNew), "NX"]);
    return Number((await this.pipeline(cmds))[0]);
  }
  async pushCapped(key: string, value: string, max: number, px: number) {
    await this.pipeline([
      ["RPUSH", key, value],
      ["LTRIM", key, -max, -1],
      ["PEXPIRE", key, Math.ceil(px)],
    ]);
  }
  async lrange(key: string) {
    return (await this.one<string[]>(["LRANGE", key, 0, -1])) ?? [];
  }
  async sadd(key: string, member: string, px: number) {
    await this.pipeline([
      ["SADD", key, member],
      ["PEXPIRE", key, Math.ceil(px)],
    ]);
  }
  async smembers(key: string) {
    return (await this.one<string[]>(["SMEMBERS", key])) ?? [];
  }
  async zadd(key: string, score: number, member: string, px: number) {
    await this.pipeline([
      ["ZADD", key, score, member],
      ["PEXPIRE", key, Math.ceil(px)],
    ]);
  }
  async zrangeFrom(key: string, min: number) {
    return (await this.one<string[]>(["ZRANGE", key, min, "+inf", "BYSCORE"])) ?? [];
  }
}

type Entry = { v: unknown; exp: number | null };

/** Single-process stand-in with the same semantics (including expiry). */
class MemoryKV implements KV {
  private m = new Map<string, Entry>();

  constructor() {
    setInterval(() => {
      const now = Date.now();
      for (const [k, e] of this.m) if (e.exp !== null && e.exp <= now) this.m.delete(k);
    }, 60_000).unref?.();
  }
  private read<T>(key: string): T | undefined {
    const e = this.m.get(key);
    if (!e) return undefined;
    if (e.exp !== null && e.exp <= Date.now()) {
      this.m.delete(key);
      return undefined;
    }
    return e.v as T;
  }
  private write(key: string, v: unknown, px?: number | null, keepTtl = false) {
    const prev = this.m.get(key);
    const exp = px ? Date.now() + px : keepTtl && prev ? prev.exp : null;
    this.m.set(key, { v, exp });
  }

  async get(key: string) {
    return this.read<string>(key) ?? null;
  }
  async mget(keys: string[]) {
    return keys.map((k) => this.read<string>(k) ?? null);
  }
  async set(key: string, value: string, opts?: { px?: number; nx?: boolean }) {
    if (opts?.nx && this.read(key) !== undefined) return false;
    this.write(key, value, opts?.px);
    return true;
  }
  async del(key: string) {
    this.m.delete(key);
  }
  async getdel(key: string) {
    const v = this.read<string>(key) ?? null;
    this.m.delete(key);
    return v;
  }
  async incr(key: string, pxIfNew?: number) {
    const cur = this.read<string>(key);
    const next = Number(cur ?? 0) + 1;
    this.write(key, String(next), cur === undefined ? pxIfNew : null, true);
    return next;
  }
  async pushCapped(key: string, value: string, max: number, px: number) {
    const list = [...(this.read<string[]>(key) ?? []), value];
    this.write(key, list.slice(-max), px);
  }
  async lrange(key: string) {
    return [...(this.read<string[]>(key) ?? [])];
  }
  async sadd(key: string, member: string, px: number) {
    const s = new Set(this.read<Set<string>>(key) ?? []);
    s.add(member);
    this.write(key, s, px);
  }
  async smembers(key: string) {
    return [...(this.read<Set<string>>(key) ?? [])];
  }
  async zadd(key: string, score: number, member: string, px: number) {
    const z = new Map(this.read<Map<string, number>>(key) ?? []);
    z.set(member, score);
    this.write(key, z, px);
  }
  async zrangeFrom(key: string, min: number) {
    const z = this.read<Map<string, number>>(key);
    if (!z) return [];
    return [...z.entries()].filter(([, s]) => s >= min).sort((a, b) => a[1] - b[1]).map(([m]) => m);
  }
}

declare global {
  var __fliqKv: KV | undefined;
}

export function kv(): KV {
  if (globalThis.__fliqKv) return globalThis.__fliqKv;
  const url = process.env.UPSTASH_REDIS_REST_URL || process.env.KV_REST_API_URL;
  const token = process.env.UPSTASH_REDIS_REST_TOKEN || process.env.KV_REST_API_TOKEN;
  globalThis.__fliqKv = url && token ? new UpstashKV(url.replace(/\/$/, ""), token) : new MemoryKV();
  return globalThis.__fliqKv;
}
