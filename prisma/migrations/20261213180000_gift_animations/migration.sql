-- Gift animations: tier, Lottie file, sound and icon per gift.
ALTER TABLE "Gift" ADD COLUMN "tier" INTEGER;
ALTER TABLE "Gift" ADD COLUMN "animationUrl" TEXT;
ALTER TABLE "Gift" ADD COLUMN "soundUrl" TEXT;
ALTER TABLE "Gift" ADD COLUMN "iconUrl" TEXT;
ALTER TABLE "Gift" ADD COLUMN "active" BOOLEAN NOT NULL DEFAULT true;
