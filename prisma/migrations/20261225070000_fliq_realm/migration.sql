-- CreateTable
CREATE TABLE "Realm" (
    "id" TEXT NOT NULL,
    "code" TEXT NOT NULL,
    "ownerId" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "description" TEXT NOT NULL DEFAULT '',
    "prompt" TEXT NOT NULL DEFAULT '',
    "aiMade" BOOLEAN NOT NULL DEFAULT false,
    "template" TEXT NOT NULL DEFAULT 'meadow',
    "theme" TEXT NOT NULL DEFAULT 'forest',
    "objects" JSONB NOT NULL DEFAULT '[]',
    "status" TEXT NOT NULL DEFAULT 'draft',
    "visibility" TEXT NOT NULL DEFAULT 'public',
    "maxPlayers" INTEGER NOT NULL DEFAULT 12,
    "plays" INTEGER NOT NULL DEFAULT 0,
    "version" INTEGER NOT NULL DEFAULT 1,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    "publishedAt" TIMESTAMP(3),

    CONSTRAINT "Realm_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "RealmMember" (
    "realmId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "role" TEXT NOT NULL DEFAULT 'editor',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RealmMember_pkey" PRIMARY KEY ("realmId","userId")
);

-- CreateTable
CREATE TABLE "RealmPlayer" (
    "realmId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "x" DOUBLE PRECISION NOT NULL DEFAULT 0,
    "z" DOUBLE PRECISION NOT NULL DEFAULT 0,
    "yaw" DOUBLE PRECISION NOT NULL DEFAULT 0,
    "joinedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastSeen" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "finishMs" INTEGER,
    "raceAt" TIMESTAMP(3),
    "raceNext" INTEGER NOT NULL DEFAULT 1,

    CONSTRAINT "RealmPlayer_pkey" PRIMARY KEY ("realmId","userId")
);

-- CreateTable
CREATE TABLE "RealmScore" (
    "realmId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "objectId" TEXT NOT NULL,
    "points" INTEGER NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RealmScore_pkey" PRIMARY KEY ("realmId","userId","objectId")
);

-- CreateTable
CREATE TABLE "RealmEvent" (
    "id" TEXT NOT NULL,
    "realmId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "text" TEXT NOT NULL DEFAULT '',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RealmEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "RealmReport" (
    "realmId" TEXT NOT NULL,
    "reporterId" TEXT NOT NULL,
    "reason" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RealmReport_pkey" PRIMARY KEY ("realmId","reporterId")
);

-- CreateTable
CREATE TABLE "RealmGen" (
    "userId" TEXT NOT NULL,
    "day" TEXT NOT NULL,
    "count" INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT "RealmGen_pkey" PRIMARY KEY ("userId","day")
);

-- CreateIndex
CREATE UNIQUE INDEX "Realm_code_key" ON "Realm"("code");

-- CreateIndex
CREATE INDEX "Realm_status_visibility_publishedAt_idx" ON "Realm"("status", "visibility", "publishedAt");

-- CreateIndex
CREATE INDEX "Realm_ownerId_idx" ON "Realm"("ownerId");

-- CreateIndex
CREATE INDEX "RealmMember_userId_idx" ON "RealmMember"("userId");

-- CreateIndex
CREATE INDEX "RealmPlayer_realmId_lastSeen_idx" ON "RealmPlayer"("realmId", "lastSeen");

-- CreateIndex
CREATE INDEX "RealmScore_realmId_idx" ON "RealmScore"("realmId");

-- CreateIndex
CREATE INDEX "RealmEvent_realmId_createdAt_idx" ON "RealmEvent"("realmId", "createdAt");

-- AddForeignKey
ALTER TABLE "Realm" ADD CONSTRAINT "Realm_ownerId_fkey" FOREIGN KEY ("ownerId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmMember" ADD CONSTRAINT "RealmMember_realmId_fkey" FOREIGN KEY ("realmId") REFERENCES "Realm"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmMember" ADD CONSTRAINT "RealmMember_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmPlayer" ADD CONSTRAINT "RealmPlayer_realmId_fkey" FOREIGN KEY ("realmId") REFERENCES "Realm"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmPlayer" ADD CONSTRAINT "RealmPlayer_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmScore" ADD CONSTRAINT "RealmScore_realmId_fkey" FOREIGN KEY ("realmId") REFERENCES "Realm"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmScore" ADD CONSTRAINT "RealmScore_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmEvent" ADD CONSTRAINT "RealmEvent_realmId_fkey" FOREIGN KEY ("realmId") REFERENCES "Realm"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmEvent" ADD CONSTRAINT "RealmEvent_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmReport" ADD CONSTRAINT "RealmReport_realmId_fkey" FOREIGN KEY ("realmId") REFERENCES "Realm"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RealmReport" ADD CONSTRAINT "RealmReport_reporterId_fkey" FOREIGN KEY ("reporterId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Only the servers read and write these tables.
ALTER TABLE "Realm" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RealmMember" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RealmPlayer" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RealmScore" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RealmEvent" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RealmReport" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RealmGen" ENABLE ROW LEVEL SECURITY;
