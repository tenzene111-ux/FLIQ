// Phase 3: gives every FLIQ account a matching Supabase Auth user with the
// same password hash (nobody has to reset their password), and records the
// link in User.authUserId. Safe to run again: linked accounts are skipped.
//   SUPABASE_URL=… SUPABASE_PUBLISHABLE_KEY=… SUPABASE_SECRET_KEY=… \
//   SUPABASE_DB_URL=… npx tsx scripts/supabase-auth-import.ts [--dry-run]
// GitHub: Actions → "Copy accounts to Supabase sign-in".
import { prisma } from "@/lib/db";
import { ensureAuthUser, supabaseAuthEnabled, type EnsureResult } from "@/lib/supabase-auth";

const dryRun = process.argv.includes("--dry-run");

async function main() {
  if (!supabaseAuthEnabled()) {
    console.error("Set SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY and SUPABASE_SECRET_KEY first.");
    process.exit(1);
  }
  const total = await prisma.user.count();
  const waiting = await prisma.user.count({ where: { authUserId: null } });
  console.log(`${total} accounts, ${total - waiting} already linked, ${waiting} to copy.`);
  if (dryRun) return;

  const counts: Record<EnsureResult | "failed", number> = { created: 0, exists: 0, linked: 0, conflict: 0, off: 0, failed: 0 };
  const conflicts: string[] = [];
  let cursor: string | undefined;
  for (;;) {
    const batch = await prisma.user.findMany({
      where: { authUserId: null },
      select: { id: true, email: true, username: true, passwordHash: true, emailVerified: true, authUserId: true },
      orderBy: { id: "asc" },
      take: 100,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
    });
    if (batch.length === 0) break;
    for (const user of batch) {
      try {
        const result = await ensureAuthUser(user);
        counts[result]++;
        if (result === "conflict") conflicts.push(user.username);
      } catch (err) {
        counts.failed++;
        console.error(`@${user.username}: ${err instanceof Error ? err.message : err}`);
      }
    }
    cursor = batch[batch.length - 1].id;
  }
  console.log(
    `Copied ${counts.created}, already in Supabase ${counts.exists}, email taken by another Supabase user ${counts.conflict}, failed ${counts.failed}.`,
  );
  if (conflicts.length) console.log(`Email taken: ${conflicts.map((u) => "@" + u).join(", ")}`);
  const left = await prisma.user.count({ where: { authUserId: null } });
  console.log(`${total - left} of ${total} accounts are linked to Supabase sign-in.`);
  if (counts.failed) process.exit(1);
}

main()
  .catch((err) => {
    console.error(err);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());
