-- CreateTable
CREATE TABLE "Mirror" (
    "userId" TEXT NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "template" TEXT NOT NULL DEFAULT 'gallery',
    "theme" TEXT NOT NULL DEFAULT 'violet',
    "title" TEXT,
    "welcome" TEXT,
    "items" JSONB NOT NULL DEFAULT '[]',
    "visits" INTEGER NOT NULL DEFAULT 0,
    "taps" INTEGER NOT NULL DEFAULT 0,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Mirror_pkey" PRIMARY KEY ("userId")
);

-- CreateTable
CREATE TABLE "MirrorVisit" (
    "ownerId" TEXT NOT NULL,
    "viewerId" TEXT NOT NULL,
    "day" TEXT NOT NULL,

    CONSTRAINT "MirrorVisit_pkey" PRIMARY KEY ("ownerId","viewerId","day")
);

-- AddForeignKey
ALTER TABLE "Mirror" ADD CONSTRAINT "Mirror_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Only the servers read and write these tables.
ALTER TABLE "Mirror" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "MirrorVisit" ENABLE ROW LEVEL SECURITY;
