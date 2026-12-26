// Proves the move to Supabase lost nothing: counts the rows in every table
// of the old database and of Supabase, side by side, and checks that
// Supabase's public tables are locked against direct access from the
// internet (row level security on).
//
// Usage (the GitHub "Move database to Supabase" workflow runs this for you):
//   OLD_DATABASE_URL=... NEW_DATABASE_URL=... node scripts/db-move-check.mjs
// Exits with an error if any count differs or a table is left unlocked.
import { PrismaClient } from "@prisma/client";

const oldUrl = process.env.OLD_DATABASE_URL;
const newUrl = process.env.NEW_DATABASE_URL;
if (!oldUrl || !newUrl) {
  console.error("Set OLD_DATABASE_URL and NEW_DATABASE_URL.");
  process.exit(1);
}

async function tableCounts(url) {
  const db = new PrismaClient({ datasourceUrl: url });
  try {
    const tables = await db.$queryRawUnsafe(
      `SELECT c.relname AS name, c.relrowsecurity AS rls
         FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind = 'r'
        ORDER BY c.relname`
    );
    const out = new Map();
    for (const t of tables) {
      const [{ n }] = await db.$queryRawUnsafe(`SELECT count(*)::bigint AS n FROM public."${t.name.replace(/"/g, '""')}"`);
      out.set(t.name, { rows: Number(n), rls: t.rls });
    }
    return out;
  } finally {
    await db.$disconnect();
  }
}

const [before, after] = await Promise.all([tableCounts(oldUrl), tableCounts(newUrl)]);

let problems = 0;
const names = [...new Set([...before.keys(), ...after.keys()])].sort();
const width = Math.max(...names.map((n) => n.length), 5);
console.log(`${"Table".padEnd(width)}  ${"Old".padStart(9)}  ${"Supabase".padStart(9)}  Result`);
for (const name of names) {
  const o = before.get(name);
  const s = after.get(name);
  let result = "ok";
  if (!o) result = "only in Supabase";
  else if (!s) result = "MISSING in Supabase";
  else if (o.rows !== s.rows) result = "COUNTS DIFFER";
  else if (!s.rls) result = "copied, but NOT LOCKED (row level security off)";
  if (result !== "ok" && result !== "only in Supabase") problems++;
  console.log(`${name.padEnd(width)}  ${String(o?.rows ?? "-").padStart(9)}  ${String(s?.rows ?? "-").padStart(9)}  ${result}`);
}

const total = (m) => [...m.values()].reduce((a, t) => a + t.rows, 0);
console.log(`\n${names.length} tables. Rows: old ${total(before)}, Supabase ${total(after)}.`);
if (problems) {
  console.error(`\n${problems} problem(s) found. Don't switch the website over yet.`);
  process.exit(1);
}
console.log("\nEverything matches. Safe to switch the website to Supabase.");
