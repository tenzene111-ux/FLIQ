import { prisma } from "@/lib/db";
import { kv, isSharedKvConfigured } from "@/lib/kv";

// Closest Vercel function region for common cloud database regions.
const NEAREST_VERCEL_REGION: Record<string, string> = {
  "us-east-1": "iad1 (Washington, D.C.)",
  "us-east-2": "cle1 (Cleveland)",
  "us-west-1": "sfo1 (San Francisco)",
  "us-west-2": "pdx1 (Portland)",
  "eu-central-1": "fra1 (Frankfurt)",
  "eu-west-1": "dub1 (Dublin)",
  "eu-west-2": "lhr1 (London)",
  "eu-west-3": "cdg1 (Paris)",
  "eu-north-1": "arn1 (Stockholm)",
  "ap-south-1": "bom1 (Mumbai)",
  "ap-southeast-1": "sin1 (Singapore)",
  "ap-southeast-2": "syd1 (Sydney)",
  "ap-northeast-1": "hnd1 (Tokyo)",
  "ap-northeast-2": "icn1 (Seoul)",
  "sa-east-1": "gru1 (São Paulo)",
};

/** Only the region part of the database host — never credentials. */
function databaseRegion() {
  try {
    const host = new URL(process.env.DATABASE_URL ?? "").hostname;
    return host.match(/\b(?:us|eu|ap|sa|ca|me|af)-(?:east|west|central|north|south|southeast|northeast)-\d\b/)?.[0] ?? null;
  } catch {
    return null;
  }
}

function usesPooledConnection() {
  const url = process.env.DATABASE_URL ?? "";
  return /pooler|pgbouncer=true|-pooler\.|prisma\+postgres|accelerate/.test(url);
}

async function timeIt(fn: () => Promise<unknown>, runs = 5) {
  await fn(); // warm the connection first
  const times: number[] = [];
  for (let i = 0; i < runs; i++) {
    const t = performance.now();
    await fn();
    times.push(performance.now() - t);
  }
  times.sort((a, b) => a - b);
  return Math.round(times[Math.floor(times.length / 2)] * 10) / 10; // median ms
}

/**
 * Checks what matters for speed at scale: how far the server is from the
 * database (every page makes several database round trips, so 80ms away
 * means a slow app), connection pooling, and the shared store.
 */
export async function hostingHealth() {
  const dbMs = await timeIt(() => prisma.$queryRaw`SELECT 1`).catch(() => null);
  const kvMs = isSharedKvConfigured() ? await timeIt(() => kv().get("health:ping")).catch(() => null) : null;
  const dbRegion = databaseRegion();
  const serverRegion = process.env.VERCEL_REGION ?? null;
  const advice: string[] = [];
  if (dbMs !== null && dbMs > 15) {
    advice.push(
      `Each database trip takes ${dbMs}ms, so the server and database are far apart. In Vercel → Settings → Functions, set the region to ${
        dbRegion && NEAREST_VERCEL_REGION[dbRegion] ? NEAREST_VERCEL_REGION[dbRegion] : "the one closest to your database"
      }.`
    );
  }
  if (process.env.VERCEL && !usesPooledConnection()) {
    advice.push("Use your database's pooled connection string for DATABASE_URL (it usually has \"pooler\" in the address) so traffic spikes don't run out of connections.");
  }
  if (!isSharedKvConfigured()) {
    advice.push("Add Redis (Vercel → Storage → Upstash for Redis, free tier) so LIVE chat, online status and spam limits work across all servers.");
  }
  return {
    serverRegion,
    dbRegion,
    suggestedRegion: dbRegion ? NEAREST_VERCEL_REGION[dbRegion] ?? null : null,
    dbMs,
    pooled: usesPooledConnection(),
    sharedStore: isSharedKvConfigured(),
    kvMs,
    advice,
  };
}
