-- FLIQ CHOICE: branching video stories (choices, scene settings, picks, viewer progress).

-- CreateTable
CREATE TABLE "ChoiceEdge" (
    "id" TEXT NOT NULL,
    "rootVideoId" TEXT NOT NULL,
    "fromVideoId" TEXT NOT NULL,
    "toVideoId" TEXT NOT NULL,
    "label" TEXT NOT NULL,
    "order" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ChoiceEdge_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ChoicePick" (
    "edgeId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "ChoicePick_pkey" PRIMARY KEY ("edgeId","userId")
);

-- CreateTable
CREATE TABLE "ChoiceScene" (
    "id" TEXT NOT NULL,
    "rootVideoId" TEXT NOT NULL,
    "videoId" TEXT NOT NULL,
    "showAt" INTEGER,
    "countdown" INTEGER,
    "defaultToVideoId" TEXT,
    "endingTitle" TEXT,

    CONSTRAINT "ChoiceScene_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "ChoiceProgress" (
    "rootVideoId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "currentVideoId" TEXT NOT NULL,
    "path" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "restarts" INTEGER NOT NULL DEFAULT 0,
    "startedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    "completedAt" TIMESTAMP(3),
    "endingVideoId" TEXT,

    CONSTRAINT "ChoiceProgress_pkey" PRIMARY KEY ("rootVideoId","userId")
);

-- CreateIndex
CREATE INDEX "ChoiceEdge_fromVideoId_idx" ON "ChoiceEdge"("fromVideoId");

-- CreateIndex
CREATE INDEX "ChoiceEdge_toVideoId_idx" ON "ChoiceEdge"("toVideoId");

-- CreateIndex
CREATE UNIQUE INDEX "ChoiceEdge_rootVideoId_toVideoId_key" ON "ChoiceEdge"("rootVideoId", "toVideoId");

-- CreateIndex
CREATE INDEX "ChoicePick_userId_idx" ON "ChoicePick"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "ChoiceScene_rootVideoId_videoId_key" ON "ChoiceScene"("rootVideoId", "videoId");

-- CreateIndex
CREATE INDEX "ChoiceProgress_userId_idx" ON "ChoiceProgress"("userId");

-- AddForeignKey
ALTER TABLE "ChoiceEdge" ADD CONSTRAINT "ChoiceEdge_rootVideoId_fkey" FOREIGN KEY ("rootVideoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoiceEdge" ADD CONSTRAINT "ChoiceEdge_fromVideoId_fkey" FOREIGN KEY ("fromVideoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoiceEdge" ADD CONSTRAINT "ChoiceEdge_toVideoId_fkey" FOREIGN KEY ("toVideoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoicePick" ADD CONSTRAINT "ChoicePick_edgeId_fkey" FOREIGN KEY ("edgeId") REFERENCES "ChoiceEdge"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoicePick" ADD CONSTRAINT "ChoicePick_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoiceScene" ADD CONSTRAINT "ChoiceScene_rootVideoId_fkey" FOREIGN KEY ("rootVideoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoiceScene" ADD CONSTRAINT "ChoiceScene_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoiceProgress" ADD CONSTRAINT "ChoiceProgress_rootVideoId_fkey" FOREIGN KEY ("rootVideoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ChoiceProgress" ADD CONSTRAINT "ChoiceProgress_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Every table has row level security on (only the server reads it).
ALTER TABLE "ChoiceEdge" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ChoicePick" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ChoiceScene" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ChoiceProgress" ENABLE ROW LEVEL SECURITY;
