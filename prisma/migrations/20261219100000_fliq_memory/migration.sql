-- CreateTable
CREATE TABLE "MemoryItem" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "source" TEXT NOT NULL,
    "refId" TEXT NOT NULL,
    "videoId" TEXT,
    "conversationId" TEXT,
    "personId" TEXT,
    "text" TEXT NOT NULL,
    "happenedAt" TIMESTAMP(3) NOT NULL,
    "embedding" BYTEA,
    "forgotten" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "MemoryItem_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "MemorySettings" (
    "userId" TEXT NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT false,
    "sources" TEXT[] DEFAULT ARRAY['liked', 'saved', 'watched', 'posted', 'comment']::TEXT[],
    "paused" BOOLEAN NOT NULL DEFAULT false,
    "lastIndexedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "MemorySettings_pkey" PRIMARY KEY ("userId")
);

-- CreateIndex
CREATE INDEX "MemoryItem_userId_happenedAt_idx" ON "MemoryItem"("userId", "happenedAt");

-- CreateIndex
CREATE UNIQUE INDEX "MemoryItem_userId_source_refId_key" ON "MemoryItem"("userId", "source", "refId");

-- AddForeignKey
ALTER TABLE "MemoryItem" ADD CONSTRAINT "MemoryItem_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "MemorySettings" ADD CONSTRAINT "MemorySettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


ALTER TABLE "MemoryItem" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "MemorySettings" ENABLE ROW LEVEL SECURITY;
