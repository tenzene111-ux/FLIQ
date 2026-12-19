-- FLIQ FUTURE: time capsules that stay locked until a chosen date. Notes and
-- file addresses in CapsuleItem.bodyEnc are encrypted by the server.

-- AlterTable
ALTER TABLE "Message" ADD COLUMN     "capsuleId" TEXT;

-- AlterTable
ALTER TABLE "Notification" ADD COLUMN     "capsuleId" TEXT;

-- CreateTable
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

-- CreateTable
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

-- CreateTable
CREATE TABLE "CapsuleItem" (
    "id" TEXT NOT NULL,
    "capsuleId" TEXT NOT NULL,
    "addedById" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "bodyEnc" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "CapsuleItem_pkey" PRIMARY KEY ("id")
);
-- CreateIndex
CREATE INDEX "TimeCapsule_ownerId_idx" ON "TimeCapsule"("ownerId");
-- CreateIndex
CREATE INDEX "TimeCapsule_unlockAt_unlockedAt_idx" ON "TimeCapsule"("unlockAt", "unlockedAt");
-- CreateIndex
CREATE INDEX "TimeCapsule_unlockedAt_deliveryDoneAt_idx" ON "TimeCapsule"("unlockedAt", "deliveryDoneAt");
-- CreateIndex
CREATE INDEX "TimeCapsule_audience_unlockAt_idx" ON "TimeCapsule"("audience", "unlockAt");
-- CreateIndex
CREATE INDEX "CapsuleMember_userId_idx" ON "CapsuleMember"("userId");
-- CreateIndex
CREATE INDEX "CapsuleItem_capsuleId_idx" ON "CapsuleItem"("capsuleId");
-- CreateIndex
CREATE INDEX "CapsuleItem_addedById_idx" ON "CapsuleItem"("addedById");
-- AddForeignKey
ALTER TABLE "Message" ADD CONSTRAINT "Message_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE SET NULL ON UPDATE CASCADE;
-- AddForeignKey
ALTER TABLE "Notification" ADD CONSTRAINT "Notification_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
-- AddForeignKey
ALTER TABLE "TimeCapsule" ADD CONSTRAINT "TimeCapsule_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
-- AddForeignKey
ALTER TABLE "CapsuleMember" ADD CONSTRAINT "CapsuleMember_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
-- AddForeignKey
ALTER TABLE "CapsuleMember" ADD CONSTRAINT "CapsuleMember_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
-- AddForeignKey
ALTER TABLE "CapsuleItem" ADD CONSTRAINT "CapsuleItem_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
-- AddForeignKey
ALTER TABLE "CapsuleItem" ADD CONSTRAINT "CapsuleItem_addedById_fkey" FOREIGN KEY ("addedById") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Every table has row level security on (only the server's own connection
-- reads it), as the move to Supabase set up.
ALTER TABLE "TimeCapsule" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CapsuleMember" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CapsuleItem" ENABLE ROW LEVEL SECURITY;
