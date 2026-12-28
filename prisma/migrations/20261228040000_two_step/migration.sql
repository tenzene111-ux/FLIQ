-- 2-step verification (src/lib/two-step.ts).
CREATE TABLE "TwoStep" (
    "userId" TEXT NOT NULL,
    "appSecret" TEXT,
    "appOn" BOOLEAN NOT NULL DEFAULT false,
    "lastAppStep" INTEGER NOT NULL DEFAULT 0,
    "emailOn" BOOLEAN NOT NULL DEFAULT false,
    "emailCodeHash" TEXT,
    "emailCodeUntil" TIMESTAMP(3),
    "backupCodes" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "tries" INTEGER NOT NULL DEFAULT 0,
    "triesResetAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "enabledAt" TIMESTAMP(3),

    CONSTRAINT "TwoStep_pkey" PRIMARY KEY ("userId")
);

ALTER TABLE "TwoStep" ADD CONSTRAINT "TwoStep_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Only the server reads this table.
ALTER TABLE "TwoStep" ENABLE ROW LEVEL SECURITY;
