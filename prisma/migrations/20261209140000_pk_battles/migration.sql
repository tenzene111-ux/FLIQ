-- PK battles between two live rooms.
-- CreateTable
CREATE TABLE "PkBattle" (
    "id" TEXT NOT NULL,
    "roomAId" TEXT NOT NULL,
    "roomBId" TEXT NOT NULL,
    "hostAId" TEXT NOT NULL,
    "hostBId" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'invited',
    "durationSec" INTEGER NOT NULL DEFAULT 300,
    "scoreA" INTEGER NOT NULL DEFAULT 0,
    "scoreB" INTEGER NOT NULL DEFAULT 0,
    "winnerId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "startedAt" TIMESTAMP(3),
    "endsAt" TIMESTAMP(3),
    "endedAt" TIMESTAMP(3),

    CONSTRAINT "PkBattle_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "PkBattle_roomAId_status_idx" ON "PkBattle"("roomAId", "status");

-- CreateIndex
CREATE INDEX "PkBattle_roomBId_status_idx" ON "PkBattle"("roomBId", "status");

-- AddForeignKey
ALTER TABLE "PkBattle" ADD CONSTRAINT "PkBattle_roomAId_fkey" FOREIGN KEY ("roomAId") REFERENCES "LiveStream"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "PkBattle" ADD CONSTRAINT "PkBattle_roomBId_fkey" FOREIGN KEY ("roomBId") REFERENCES "LiveStream"("id") ON DELETE CASCADE ON UPDATE CASCADE;

