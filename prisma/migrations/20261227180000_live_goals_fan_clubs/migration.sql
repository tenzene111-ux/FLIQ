-- CreateTable
CREATE TABLE "LiveGoal" (
    "id" TEXT NOT NULL,
    "liveStreamId" TEXT NOT NULL,
    "description" TEXT NOT NULL DEFAULT '',
    "items" TEXT NOT NULL,
    "startedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "reachedAt" TIMESTAMP(3),

    CONSTRAINT "LiveGoal_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "FanClub" (
    "id" TEXT NOT NULL,
    "hostId" TEXT NOT NULL,
    "name" TEXT NOT NULL DEFAULT 'Fan Club',
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "FanClub_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "FanClubMember" (
    "id" TEXT NOT NULL,
    "clubId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "points" INTEGER NOT NULL DEFAULT 0,
    "lastPointsAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastWatchAt" TIMESTAMP(3),
    "dayKey" TEXT NOT NULL DEFAULT '',
    "dayWatch" INTEGER NOT NULL DEFAULT 0,
    "dayChat" INTEGER NOT NULL DEFAULT 0,
    "joinedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "FanClubMember_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "LiveGoal_liveStreamId_key" ON "LiveGoal"("liveStreamId");

-- CreateIndex
CREATE UNIQUE INDEX "FanClub_hostId_key" ON "FanClub"("hostId");

-- CreateIndex
CREATE INDEX "FanClubMember_userId_idx" ON "FanClubMember"("userId");

-- CreateIndex
CREATE INDEX "FanClubMember_clubId_points_idx" ON "FanClubMember"("clubId", "points");

-- CreateIndex
CREATE UNIQUE INDEX "FanClubMember_clubId_userId_key" ON "FanClubMember"("clubId", "userId");

-- AddForeignKey
ALTER TABLE "LiveGoal" ADD CONSTRAINT "LiveGoal_liveStreamId_fkey" FOREIGN KEY ("liveStreamId") REFERENCES "LiveStream"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "FanClub" ADD CONSTRAINT "FanClub_hostId_fkey" FOREIGN KEY ("hostId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "FanClubMember" ADD CONSTRAINT "FanClubMember_clubId_fkey" FOREIGN KEY ("clubId") REFERENCES "FanClub"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "FanClubMember" ADD CONSTRAINT "FanClubMember_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Only the servers read and write these tables.
ALTER TABLE "LiveGoal" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "FanClub" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "FanClubMember" ENABLE ROW LEVEL SECURITY;
