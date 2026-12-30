// Applies database migrations during the build (npm run build).
//
// Prisma uses two addresses for the database:
// - the everyday one the website uses. On Supabase this is the "transaction
//   pooler" address (port 6543), which shares a few connections between
//   many visitors.
// - a direct one that migrations need, because they can't run through that
//   pool. On Supabase this is the "session pooler" address (port 5432).
//
// While FLIQ moves to Supabase (docs/move-database-to-supabase.md):
// - before the move only DATABASE_URL is set, and it is used for both, so
//   nothing changes for the live site;
// - after the move SUPABASE_DB_URL and SUPABASE_DIRECT_URL are set in Vercel
//   and take over. Deleting them switches the site back.
import { spawnSync } from "node:child_process";

const env = { ...process.env };

if (env.SUPABASE_DB_URL) {
  if (!env.SUPABASE_DIRECT_URL) {
    console.error(
      "SUPABASE_DB_URL is set but SUPABASE_DIRECT_URL is missing. Add the Supabase " +
        "\"Session pooler\" address as SUPABASE_DIRECT_URL in Vercel, then redeploy. " +
        "(The live site keeps running the previous version until this build succeeds.)"
    );
    process.exit(1);
  }
  env.DATABASE_URL = env.SUPABASE_DB_URL;
  env.DIRECT_URL = env.SUPABASE_DIRECT_URL;
  console.log("Database: Supabase");
} else {
  env.DIRECT_URL = env.DIRECT_URL || env.DATABASE_URL || "";
}

// Preview builds (one per pull request push) share the live database, so they
// must not change it: an unmerged migration that is later rewritten would be
// counted as applied on the live database and never run again. Only the
// production build migrates. Set MIGRATE_PREVIEW=1 for a preview that has its
// own database.
if (env.VERCEL_ENV === "preview" && env.MIGRATE_PREVIEW !== "1") {
  console.log("Preview build: skipping database migrations (only production migrates).");
  process.exit(0);
}

const result = spawnSync("npx", ["prisma", "migrate", "deploy"], { stdio: "inherit", env });
process.exit(result.status ?? 1);
