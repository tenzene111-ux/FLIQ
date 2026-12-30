-- Money is in Bhutanese ngultrum (Nu.) from here. Amounts are chhertum (Nu. x 100).
ALTER TABLE "CoinPackage" ALTER COLUMN "currency" SET DEFAULT 'btn';
ALTER TABLE "Payout" ALTER COLUMN "currency" SET DEFAULT 'btn';
ALTER TABLE "Promotion" ALTER COLUMN "currency" SET DEFAULT 'btn';

-- The host pays the bank fee and tax on a cash-out; keep both on record.
ALTER TABLE "Payout" ADD COLUMN "bankFeeCents" INTEGER NOT NULL DEFAULT 0;
ALTER TABLE "Payout" ADD COLUMN "taxCents" INTEGER NOT NULL DEFAULT 0;

-- The dollar packs are retired, not deleted: old purchases point at them.
UPDATE "CoinPackage" SET "active" = false WHERE "currency" = 'usd';

INSERT INTO "CoinPackage" ("id", "name", "coinAmount", "priceCents", "currency", "active", "sortOrder") VALUES
  ('btn-starter', 'Starter', 91, 10000, 'btn', true, 0),
  ('btn-popular', 'Popular', 457, 50000, 'btn', true, 1),
  ('btn-value', 'Value', 915, 100000, 'btn', true, 2),
  ('btn-plus', 'Plus', 2287, 250000, 'btn', true, 3),
  ('btn-mega', 'Mega', 4575, 500000, 'btn', true, 4)
ON CONFLICT ("id") DO NOTHING;
