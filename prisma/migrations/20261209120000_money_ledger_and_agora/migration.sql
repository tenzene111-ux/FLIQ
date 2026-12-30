-- Coins and diamonds are now separate: coins are bought and spent on gifts,
-- diamonds are what hosts earn and cash out. Every change to either is
-- recorded in LedgerEntry.

-- AlterTable
ALTER TABLE "GiftTransaction" ADD COLUMN     "diamondAmount" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN     "requestId" TEXT;

-- AlterTable
ALTER TABLE "LiveStream" ADD COLUMN     "videoProvider" TEXT NOT NULL DEFAULT 'cloudflare';

-- AlterTable
ALTER TABLE "Payout" ADD COLUMN     "diamonds" INTEGER NOT NULL DEFAULT 0,
ALTER COLUMN "coins" SET DEFAULT 0;

-- Move each host's cashable gift coins out of their coin balance into
-- diamonds at the host share (50%, 1 diamond = 1 US cent), the same cash
-- value they could withdraw before.
ALTER TABLE "UserWallet" ADD COLUMN     "diamonds" INTEGER NOT NULL DEFAULT 0;
UPDATE "UserWallet"
SET "diamonds" = FLOOR(LEAST("balance", "earnedCoins") * 0.5),
    "balance" = "balance" - LEAST("balance", "earnedCoins")
WHERE "earnedCoins" > 0 AND "balance" > 0;
ALTER TABLE "UserWallet" DROP COLUMN "earnedCoins";
ALTER TABLE "UserWallet" ALTER COLUMN "balance" SET DEFAULT 0;

-- CreateTable
CREATE TABLE "LedgerEntry" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "currency" TEXT NOT NULL,
    "amount" INTEGER NOT NULL,
    "balanceAfter" INTEGER NOT NULL,
    "kind" TEXT NOT NULL,
    "refId" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LedgerEntry_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "LedgerEntry_userId_createdAt_idx" ON "LedgerEntry"("userId", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "LedgerEntry_kind_refId_userId_currency_key" ON "LedgerEntry"("kind", "refId", "userId", "currency");

-- CreateIndex
CREATE UNIQUE INDEX "GiftTransaction_requestId_key" ON "GiftTransaction"("requestId");

-- AddForeignKey
ALTER TABLE "LedgerEntry" ADD CONSTRAINT "LedgerEntry_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Opening balances, so every wallet's ledger adds up to its balance.
INSERT INTO "LedgerEntry" ("id", "userId", "currency", "amount", "balanceAfter", "kind", "refId")
SELECT 'open-coins-' || "id", "userId", 'coins', "balance", "balance", 'opening', "id" FROM "UserWallet" WHERE "balance" <> 0;
INSERT INTO "LedgerEntry" ("id", "userId", "currency", "amount", "balanceAfter", "kind", "refId")
SELECT 'open-diamonds-' || "id", "userId", 'diamonds', "diamonds", "diamonds", 'opening', "id" FROM "UserWallet" WHERE "diamonds" <> 0;
