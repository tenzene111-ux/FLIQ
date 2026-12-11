import { PrismaClient } from "@prisma/client";

const globalForPrisma = globalThis as unknown as { prisma?: PrismaClient };

/**
 * The database address. While FLIQ moves to Supabase, SUPABASE_DB_URL (the
 * Supabase "transaction pooler" address) takes over from DATABASE_URL as soon
 * as it is set in Vercel, and deleting it switches back. See
 * docs/move-database-to-supabase.md.
 */
export function databaseUrl() {
  return withPoolerSettings(process.env.SUPABASE_DB_URL || process.env.DATABASE_URL || "");
}

/**
 * Supabase's transaction pooler (port 6543) can't keep Prisma's prepared
 * statements between requests, so Prisma must be told it's behind a pooler
 * (pgbouncer=true).
 * Added here so a pasted address works as copied from Supabase.
 */
export function withPoolerSettings(url: string) {
  if (!/:6543\//.test(url)) return url;
  try {
    const u = new URL(url);
    if (!u.searchParams.has("pgbouncer")) u.searchParams.set("pgbouncer", "true");
    return u.toString();
  } catch {
    return url;
  }
}

export const prisma =
  globalForPrisma.prisma ??
  new PrismaClient({
    datasourceUrl: databaseUrl() || undefined,
    log: process.env.NODE_ENV === "development" ? ["error", "warn"] : ["error"],
  });

if (process.env.NODE_ENV !== "production") globalForPrisma.prisma = prisma;
