-- Repairs databases that got the FIRST version of 20261218000000_time_capsules
-- (TimeCapsule with note/mediaUrl + CapsuleRecipient). A preview build ran
-- that version against the live database before the migration was rewritten,
-- so Prisma counted it as applied and never made the new tables. That made
-- every /api/capsules request fail. On databases that already have the new
-- shape (CapsuleMember exists) this does nothing.
--
-- The old tables are kept, renamed to old_TimeCapsule / old_CapsuleRecipient,
-- not dropped.
DO $$
BEGIN
  IF to_regclass('"CapsuleRecipient"') IS NULL OR to_regclass('"CapsuleMember"') IS NOT NULL THEN
    RETURN;
  END IF;

  ALTER TABLE "Notification" DROP CONSTRAINT IF EXISTS "Notification_capsuleId_fkey";
  UPDATE "Notification" SET "capsuleId" = NULL WHERE "capsuleId" IS NOT NULL;

  ALTER TABLE "CapsuleRecipient" RENAME TO "old_CapsuleRecipient";
  ALTER TABLE "TimeCapsule" RENAME TO "old_TimeCapsule";
  ALTER INDEX IF EXISTS "CapsuleRecipient_pkey" RENAME TO "old_CapsuleRecipient_pkey";
  ALTER INDEX IF EXISTS "CapsuleRecipient_userId_idx" RENAME TO "old_CapsuleRecipient_userId_idx";
  ALTER INDEX IF EXISTS "TimeCapsule_pkey" RENAME TO "old_TimeCapsule_pkey";
  ALTER INDEX IF EXISTS "TimeCapsule_ownerId_idx" RENAME TO "old_TimeCapsule_ownerId_idx";
  ALTER INDEX IF EXISTS "TimeCapsule_unlockAt_unlockedAt_idx" RENAME TO "old_TimeCapsule_unlockAt_unlockedAt_idx";
  ALTER INDEX IF EXISTS "TimeCapsule_audience_unlockAt_idx" RENAME TO "old_TimeCapsule_audience_unlockAt_idx";

  ALTER TABLE "Message" ADD COLUMN IF NOT EXISTS "capsuleId" TEXT;
  CREATE TABLE "TimeCapsule" (
      "id" TEXT NOT NULL,
      "ownerId" TEXT NOT NULL,
      "title" TEXT NOT NULL,
      "occasion" TEXT,
      "audience" TEXT NOT NULL DEFAULT 'self',
      "unlockAt" TIMESTAMP(3) NOT NULL,
      "unlockedAt" TIMESTAMP(3),
      "deliveryDoneAt" TIMESTAMP(3),
      "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
      "updatedAt" TIMESTAMP(3) NOT NULL,
      CONSTRAINT "TimeCapsule_pkey" PRIMARY KEY ("id")
  );
  CREATE TABLE "CapsuleMember" (
      "capsuleId" TEXT NOT NULL,
      "userId" TEXT NOT NULL,
      "role" TEXT NOT NULL DEFAULT 'recipient',
      "invitedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
      "openedAt" TIMESTAMP(3),
      "deliveredAt" TIMESTAMP(3),
      "deliveryAttempts" INTEGER NOT NULL DEFAULT 0,
      "deliveryError" TEXT,
      CONSTRAINT "CapsuleMember_pkey" PRIMARY KEY ("capsuleId","userId")
  );
  CREATE TABLE "CapsuleItem" (
      "id" TEXT NOT NULL,
      "capsuleId" TEXT NOT NULL,
      "addedById" TEXT NOT NULL,
      "kind" TEXT NOT NULL,
      "bodyEnc" TEXT NOT NULL,
      "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
      CONSTRAINT "CapsuleItem_pkey" PRIMARY KEY ("id")
  );
  CREATE INDEX "TimeCapsule_ownerId_idx" ON "TimeCapsule"("ownerId");
  CREATE INDEX "TimeCapsule_unlockAt_unlockedAt_idx" ON "TimeCapsule"("unlockAt", "unlockedAt");
  CREATE INDEX "TimeCapsule_unlockedAt_deliveryDoneAt_idx" ON "TimeCapsule"("unlockedAt", "deliveryDoneAt");
  CREATE INDEX "TimeCapsule_audience_unlockAt_idx" ON "TimeCapsule"("audience", "unlockAt");
  CREATE INDEX "CapsuleMember_userId_idx" ON "CapsuleMember"("userId");
  CREATE INDEX "CapsuleItem_capsuleId_idx" ON "CapsuleItem"("capsuleId");
  CREATE INDEX "CapsuleItem_addedById_idx" ON "CapsuleItem"("addedById");
  ALTER TABLE "Message" ADD CONSTRAINT "Message_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE SET NULL ON UPDATE CASCADE;
  ALTER TABLE "Notification" ADD CONSTRAINT "Notification_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  ALTER TABLE "TimeCapsule" ADD CONSTRAINT "TimeCapsule_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  ALTER TABLE "CapsuleMember" ADD CONSTRAINT "CapsuleMember_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  ALTER TABLE "CapsuleMember" ADD CONSTRAINT "CapsuleMember_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  ALTER TABLE "CapsuleItem" ADD CONSTRAINT "CapsuleItem_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  ALTER TABLE "CapsuleItem" ADD CONSTRAINT "CapsuleItem_addedById_fkey" FOREIGN KEY ("addedById") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
  ALTER TABLE "TimeCapsule" ENABLE ROW LEVEL SECURITY;
  ALTER TABLE "CapsuleMember" ENABLE ROW LEVEL SECURITY;
  ALTER TABLE "CapsuleItem" ENABLE ROW LEVEL SECURITY;
END
$$;
