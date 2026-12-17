-- FLIQ FUTURE: time capsules that stay locked until a chosen date.
CREATE TABLE "TimeCapsule" (
    "id" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "note" TEXT,
    "mediaUrl" TEXT,
    "mediaType" TEXT,
    "audience" TEXT NOT NULL DEFAULT 'self',
    "unlockAt" TIMESTAMP(3) NOT NULL,
    "unlockedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "TimeCapsule_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "CapsuleRecipient" (
    "capsuleId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "openedAt" TIMESTAMP(3),
    CONSTRAINT "CapsuleRecipient_pkey" PRIMARY KEY ("capsuleId","userId")
);

ALTER TABLE "Notification" ADD COLUMN "capsuleId" TEXT;

CREATE INDEX "TimeCapsule_ownerId_idx" ON "TimeCapsule"("ownerId");
CREATE INDEX "TimeCapsule_unlockAt_unlockedAt_idx" ON "TimeCapsule"("unlockAt", "unlockedAt");
CREATE INDEX "TimeCapsule_audience_unlockAt_idx" ON "TimeCapsule"("audience", "unlockAt");
CREATE INDEX "CapsuleRecipient_userId_idx" ON "CapsuleRecipient"("userId");

ALTER TABLE "TimeCapsule" ADD CONSTRAINT "TimeCapsule_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CapsuleRecipient" ADD CONSTRAINT "CapsuleRecipient_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "CapsuleRecipient" ADD CONSTRAINT "CapsuleRecipient_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;
ALTER TABLE "Notification" ADD CONSTRAINT "Notification_capsuleId_fkey" FOREIGN KEY ("capsuleId") REFERENCES "TimeCapsule"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Every table in this database has row level security on (only the server's
-- own connection reads it), as the move to Supabase set up.
ALTER TABLE "TimeCapsule" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CapsuleRecipient" ENABLE ROW LEVEL SECURITY;
