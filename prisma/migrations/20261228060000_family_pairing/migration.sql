-- Family Pairing (src/lib/family.ts).
-- CreateTable
CREATE TABLE "FamilyLink" (
    "teenId" TEXT NOT NULL,
    "parentId" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "endsAt" TIMESTAMP(3),
    "dailyMinutes" INTEGER NOT NULL DEFAULT 0,
    "awayFrom" INTEGER,
    "awayTo" INTEGER,
    "openUntil" TIMESTAMP(3),
    "askedAt" TIMESTAMP(3),
    "searchOff" BOOLEAN NOT NULL DEFAULT false,
    "messagesFrom" TEXT NOT NULL DEFAULT 'everyone',
    "privateOnly" BOOLEAN NOT NULL DEFAULT false,
    "words" TEXT[] DEFAULT ARRAY[]::TEXT[],

    CONSTRAINT "FamilyLink_pkey" PRIMARY KEY ("teenId")
);

-- CreateTable
CREATE TABLE "FamilyCode" (
    "parentId" TEXT NOT NULL,
    "code" TEXT NOT NULL,
    "expiresAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "FamilyCode_pkey" PRIMARY KEY ("parentId")
);

-- CreateTable
CREATE TABLE "ScreenDay" (
    "userId" TEXT NOT NULL,
    "day" TEXT NOT NULL,
    "seconds" INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT "ScreenDay_pkey" PRIMARY KEY ("userId","day")
);

-- CreateIndex
CREATE INDEX "FamilyLink_parentId_idx" ON "FamilyLink"("parentId");

-- CreateIndex
CREATE UNIQUE INDEX "FamilyCode_code_key" ON "FamilyCode"("code");

-- AddForeignKey
ALTER TABLE "FamilyLink" ADD CONSTRAINT "FamilyLink_teenId_fkey" FOREIGN KEY ("teenId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "FamilyLink" ADD CONSTRAINT "FamilyLink_parentId_fkey" FOREIGN KEY ("parentId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "FamilyCode" ADD CONSTRAINT "FamilyCode_parentId_fkey" FOREIGN KEY ("parentId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ScreenDay" ADD CONSTRAINT "ScreenDay_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Only the server reads these tables.
ALTER TABLE "FamilyLink" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "FamilyCode" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "ScreenDay" ENABLE ROW LEVEL SECURITY;
