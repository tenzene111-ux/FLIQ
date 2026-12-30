-- CreateTable
CREATE TABLE "Portal" (
    "id" TEXT NOT NULL,
    "code" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "targetId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "note" TEXT,
    "access" TEXT NOT NULL DEFAULT 'everyone',
    "invitedIds" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "linkKey" TEXT,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "onVideoId" TEXT,
    "onProfile" BOOLEAN NOT NULL DEFAULT false,
    "opens" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Portal_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "Journey" (
    "id" TEXT NOT NULL,
    "code" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "description" TEXT,
    "access" TEXT NOT NULL DEFAULT 'everyone',
    "invitedIds" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "linkKey" TEXT,
    "enabled" BOOLEAN NOT NULL DEFAULT true,
    "onProfile" BOOLEAN NOT NULL DEFAULT false,
    "starts" INTEGER NOT NULL DEFAULT 0,
    "finishes" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Journey_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "JourneyStep" (
    "id" TEXT NOT NULL,
    "journeyId" TEXT NOT NULL,
    "position" INTEGER NOT NULL,
    "portalId" TEXT NOT NULL,
    "label" TEXT,

    CONSTRAINT "JourneyStep_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "JourneyProgress" (
    "userId" TEXT NOT NULL,
    "journeyId" TEXT NOT NULL,
    "step" INTEGER NOT NULL DEFAULT 0,
    "done" BOOLEAN NOT NULL DEFAULT false,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "JourneyProgress_pkey" PRIMARY KEY ("userId","journeyId")
);

-- CreateTable
CREATE TABLE "PortalVisit" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "portalId" TEXT NOT NULL,
    "journeyId" TEXT,
    "step" INTEGER,
    "fromKind" TEXT,
    "fromId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "PortalVisit_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "Portal_code_key" ON "Portal"("code");

-- CreateIndex
CREATE INDEX "Portal_ownerId_idx" ON "Portal"("ownerId");

-- CreateIndex
CREATE INDEX "Portal_onVideoId_idx" ON "Portal"("onVideoId");

-- CreateIndex
CREATE INDEX "Portal_kind_targetId_idx" ON "Portal"("kind", "targetId");

-- CreateIndex
CREATE UNIQUE INDEX "Journey_code_key" ON "Journey"("code");

-- CreateIndex
CREATE INDEX "Journey_ownerId_idx" ON "Journey"("ownerId");

-- CreateIndex
CREATE INDEX "JourneyStep_portalId_idx" ON "JourneyStep"("portalId");

-- CreateIndex
CREATE UNIQUE INDEX "JourneyStep_journeyId_position_key" ON "JourneyStep"("journeyId", "position");

-- CreateIndex
CREATE INDEX "PortalVisit_userId_createdAt_idx" ON "PortalVisit"("userId", "createdAt");

-- CreateIndex
CREATE INDEX "PortalVisit_createdAt_idx" ON "PortalVisit"("createdAt");

-- AddForeignKey
ALTER TABLE "Portal" ADD CONSTRAINT "Portal_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "Journey" ADD CONSTRAINT "Journey_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "JourneyStep" ADD CONSTRAINT "JourneyStep_journeyId_fkey" FOREIGN KEY ("journeyId") REFERENCES "Journey"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "JourneyStep" ADD CONSTRAINT "JourneyStep_portalId_fkey" FOREIGN KEY ("portalId") REFERENCES "Portal"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "JourneyProgress" ADD CONSTRAINT "JourneyProgress_journeyId_fkey" FOREIGN KEY ("journeyId") REFERENCES "Journey"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Only the server reads these tables (through Prisma); keep Supabase's
-- public API out of them.
ALTER TABLE "Portal" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "Journey" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "JourneyStep" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "JourneyProgress" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "PortalVisit" ENABLE ROW LEVEL SECURITY;
