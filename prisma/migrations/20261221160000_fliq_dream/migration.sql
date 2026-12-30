-- CreateTable
CREATE TABLE "Dream" (
    "id" TEXT NOT NULL,
    "code" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "prompt" TEXT NOT NULL,
    "style" TEXT NOT NULL DEFAULT 'cinematic',
    "media" TEXT NOT NULL DEFAULT 'images',
    "title" TEXT,
    "logline" TEXT,
    "status" TEXT NOT NULL DEFAULT 'queued',
    "error" TEXT,
    "visibility" TEXT NOT NULL DEFAULT 'private',
    "shareKey" TEXT NOT NULL,
    "coinsCharged" INTEGER NOT NULL DEFAULT 0,
    "coinsRefunded" INTEGER NOT NULL DEFAULT 0,
    "costMicros" INTEGER NOT NULL DEFAULT 0,
    "reports" INTEGER NOT NULL DEFAULT 0,
    "hidden" BOOLEAN NOT NULL DEFAULT false,
    "plays" INTEGER NOT NULL DEFAULT 0,
    "startScene" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Dream_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "DreamScene" (
    "id" TEXT NOT NULL,
    "dreamId" TEXT NOT NULL,
    "key" TEXT NOT NULL,
    "position" INTEGER NOT NULL,
    "title" TEXT NOT NULL,
    "narration" TEXT NOT NULL,
    "imagePrompt" TEXT NOT NULL,
    "choices" JSONB NOT NULL DEFAULT '[]',
    "ending" TEXT,
    "imageStatus" TEXT NOT NULL DEFAULT 'none',
    "imageUrl" TEXT,
    "videoStatus" TEXT NOT NULL DEFAULT 'none',
    "videoUrl" TEXT,
    "videoCoins" INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT "DreamScene_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "DreamJob" (
    "id" TEXT NOT NULL,
    "dreamId" TEXT NOT NULL,
    "sceneKey" TEXT,
    "kind" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'queued',
    "attempts" INTEGER NOT NULL DEFAULT 0,
    "error" TEXT,
    "costMicros" INTEGER NOT NULL DEFAULT 0,
    "runAfter" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "startedAt" TIMESTAMP(3),
    "finishedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "DreamJob_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "DreamProgress" (
    "userId" TEXT NOT NULL,
    "dreamId" TEXT NOT NULL,
    "path" TEXT[],
    "finished" BOOLEAN NOT NULL DEFAULT false,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "DreamProgress_pkey" PRIMARY KEY ("userId","dreamId")
);

-- CreateIndex
CREATE UNIQUE INDEX "Dream_code_key" ON "Dream"("code");

-- CreateIndex
CREATE INDEX "Dream_userId_createdAt_idx" ON "Dream"("userId", "createdAt");

-- CreateIndex
CREATE INDEX "Dream_visibility_hidden_createdAt_idx" ON "Dream"("visibility", "hidden", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "DreamScene_dreamId_key_key" ON "DreamScene"("dreamId", "key");

-- CreateIndex
CREATE INDEX "DreamJob_status_runAfter_idx" ON "DreamJob"("status", "runAfter");

-- CreateIndex
CREATE INDEX "DreamJob_dreamId_idx" ON "DreamJob"("dreamId");

-- AddForeignKey
ALTER TABLE "Dream" ADD CONSTRAINT "Dream_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "DreamScene" ADD CONSTRAINT "DreamScene_dreamId_fkey" FOREIGN KEY ("dreamId") REFERENCES "Dream"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "DreamJob" ADD CONSTRAINT "DreamJob_dreamId_fkey" FOREIGN KEY ("dreamId") REFERENCES "Dream"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "DreamProgress" ADD CONSTRAINT "DreamProgress_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "DreamProgress" ADD CONSTRAINT "DreamProgress_dreamId_fkey" FOREIGN KEY ("dreamId") REFERENCES "Dream"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Server-only access, like the other FLIQ tables.
ALTER TABLE "Dream" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "DreamScene" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "DreamJob" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "DreamProgress" ENABLE ROW LEVEL SECURITY;
