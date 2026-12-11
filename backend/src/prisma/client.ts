import { PrismaClient } from '@prisma/client';

/**
 * The database address: Supabase's transaction pooler when set, otherwise
 * DATABASE_URL. Same rules as the website's src/lib/db.ts.
 */
export function databaseUrl() {
  return withPoolerSettings(process.env.SUPABASE_DB_URL || process.env.DATABASE_URL || '');
}

/** Supabase's transaction pooler (port 6543) needs pgbouncer=true for Prisma. */
export function withPoolerSettings(url: string) {
  if (!/:6543\//.test(url)) return url;
  try {
    const u = new URL(url);
    if (!u.searchParams.has('pgbouncer')) u.searchParams.set('pgbouncer', 'true');
    return u.toString();
  } catch {
    return url;
  }
}

/** One database client for the whole server. */
export const prisma = new PrismaClient({
  datasourceUrl: databaseUrl() || undefined,
  log: ['error'],
});
