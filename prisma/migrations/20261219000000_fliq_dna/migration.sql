-- AlterTable
ALTER TABLE "GiftTransaction" ADD COLUMN     "videoId" TEXT;

-- AlterTable
ALTER TABLE "Video" ADD COLUMN     "remixOfId" TEXT,
ADD COLUMN     "remixRequestId" TEXT;

-- CreateTable
CREATE TABLE "VideoRights" (
    "videoId" TEXT NOT NULL,
    "remixPolicy" TEXT NOT NULL DEFAULT 'open',
    "requireCredit" BOOLEAN NOT NULL DEFAULT true,
    "remixSharePct" INTEGER NOT NULL DEFAULT 0,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "VideoRights_pkey" PRIMARY KEY ("videoId")
);

-- CreateTable
CREATE TABLE "RemixRequest" (
    "id" TEXT NOT NULL,
    "sourceVideoId" TEXT NOT NULL,
    "requesterId" TEXT NOT NULL,
    "kind" TEXT NOT NULL,
    "note" TEXT,
    "sharePct" INTEGER NOT NULL DEFAULT 0,
    "status" TEXT NOT NULL DEFAULT 'pending',
    "usedVideoId" TEXT,
    "decidedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RemixRequest_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "VideoContributor" (
    "id" TEXT NOT NULL,
    "videoId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "role" TEXT NOT NULL,
    "sharePct" INTEGER NOT NULL DEFAULT 0,
    "status" TEXT NOT NULL DEFAULT 'invited',
    "invitedById" TEXT NOT NULL,
    "respondedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "VideoContributor_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "VideoAttribution" (
    "id" TEXT NOT NULL,
    "videoId" TEXT NOT NULL,
    "label" TEXT NOT NULL,
    "url" TEXT NOT NULL,
    "addedById" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "VideoAttribution_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "RevenueShare" (
    "id" TEXT NOT NULL,
    "giftTransactionId" TEXT NOT NULL,
    "videoId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "reason" TEXT NOT NULL,
    "sharePct" INTEGER NOT NULL,
    "diamonds" INTEGER NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "RevenueShare_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CopyrightClaim" (
    "id" TEXT NOT NULL,
    "videoId" TEXT NOT NULL,
    "claimantId" TEXT NOT NULL,
    "originalVideoId" TEXT,
    "originalUrl" TEXT,
    "description" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'open',
    "counterText" TEXT,
    "counteredAt" TIMESTAMP(3),
    "resolution" TEXT,
    "resolvedById" TEXT,
    "resolvedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CopyrightClaim_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LineageEvent" (
    "id" TEXT NOT NULL,
    "videoId" TEXT NOT NULL,
    "seq" INTEGER NOT NULL DEFAULT 0,
    "type" TEXT NOT NULL,
    "actorId" TEXT,
    "data" JSONB NOT NULL,
    "prevHash" TEXT NOT NULL DEFAULT '',
    "hash" TEXT NOT NULL DEFAULT '',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LineageEvent_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "RemixRequest_sourceVideoId_status_idx" ON "RemixRequest"("sourceVideoId", "status");

-- CreateIndex
CREATE INDEX "RemixRequest_requesterId_idx" ON "RemixRequest"("requesterId");

-- CreateIndex
CREATE INDEX "VideoContributor_userId_idx" ON "VideoContributor"("userId");

-- CreateIndex
CREATE UNIQUE INDEX "VideoContributor_videoId_userId_key" ON "VideoContributor"("videoId", "userId");

-- CreateIndex
CREATE INDEX "VideoAttribution_videoId_idx" ON "VideoAttribution"("videoId");

-- CreateIndex
CREATE INDEX "RevenueShare_userId_createdAt_idx" ON "RevenueShare"("userId", "createdAt");

-- CreateIndex
CREATE INDEX "RevenueShare_videoId_idx" ON "RevenueShare"("videoId");

-- CreateIndex
CREATE UNIQUE INDEX "RevenueShare_giftTransactionId_userId_key" ON "RevenueShare"("giftTransactionId", "userId");

-- CreateIndex
CREATE INDEX "CopyrightClaim_videoId_idx" ON "CopyrightClaim"("videoId");

-- CreateIndex
CREATE INDEX "CopyrightClaim_claimantId_idx" ON "CopyrightClaim"("claimantId");

-- CreateIndex
CREATE INDEX "CopyrightClaim_status_createdAt_idx" ON "CopyrightClaim"("status", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "LineageEvent_videoId_seq_key" ON "LineageEvent"("videoId", "seq");

-- CreateIndex
CREATE INDEX "GiftTransaction_videoId_idx" ON "GiftTransaction"("videoId");

-- CreateIndex
CREATE UNIQUE INDEX "Video_remixRequestId_key" ON "Video"("remixRequestId");

-- AddForeignKey
ALTER TABLE "Video" ADD CONSTRAINT "Video_remixOfId_fkey" FOREIGN KEY ("remixOfId") REFERENCES "Video"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "GiftTransaction" ADD CONSTRAINT "GiftTransaction_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "VideoRights" ADD CONSTRAINT "VideoRights_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RemixRequest" ADD CONSTRAINT "RemixRequest_sourceVideoId_fkey" FOREIGN KEY ("sourceVideoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RemixRequest" ADD CONSTRAINT "RemixRequest_requesterId_fkey" FOREIGN KEY ("requesterId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "VideoContributor" ADD CONSTRAINT "VideoContributor_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "VideoContributor" ADD CONSTRAINT "VideoContributor_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "VideoAttribution" ADD CONSTRAINT "VideoAttribution_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RevenueShare" ADD CONSTRAINT "RevenueShare_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "RevenueShare" ADD CONSTRAINT "RevenueShare_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CopyrightClaim" ADD CONSTRAINT "CopyrightClaim_videoId_fkey" FOREIGN KEY ("videoId") REFERENCES "Video"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CopyrightClaim" ADD CONSTRAINT "CopyrightClaim_claimantId_fkey" FOREIGN KEY ("claimantId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Lineage history is append-only. The database itself numbers each row,
-- links it to the row before (prevHash) and hashes it, so the app can't
-- write a made-up chain, and changing or removing a row is refused.
CREATE OR REPLACE FUNCTION fliq_lineage_hash(prev TEXT, vid TEXT, n INTEGER, kind TEXT, actor TEXT, body JSONB, at TIMESTAMP)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS $$
  SELECT encode(sha256(convert_to(concat_ws('|', prev, vid, n::text, kind, coalesce(actor, ''), body::text,
    to_char(at, 'YYYY-MM-DD"T"HH24:MI:SS.MS')), 'UTF8')), 'hex')
$$;

CREATE OR REPLACE FUNCTION fliq_lineage_append() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  last RECORD;
BEGIN
  PERFORM pg_advisory_xact_lock(hashtext('lineage:' || NEW."videoId"));
  SELECT seq, hash INTO last FROM "LineageEvent" WHERE "videoId" = NEW."videoId" ORDER BY seq DESC LIMIT 1;
  NEW.seq := coalesce(last.seq, 0) + 1;
  NEW."prevHash" := coalesce(last.hash, 'genesis');
  NEW."createdAt" := date_trunc('milliseconds', clock_timestamp() AT TIME ZONE 'UTC');
  NEW.hash := fliq_lineage_hash(NEW."prevHash", NEW."videoId", NEW.seq, NEW.type, NEW."actorId", NEW.data::jsonb, NEW."createdAt");
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION fliq_lineage_locked() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'Lineage history can''t be changed or removed';
END;
$$;

CREATE TRIGGER lineage_append BEFORE INSERT ON "LineageEvent" FOR EACH ROW EXECUTE FUNCTION fliq_lineage_append();
CREATE TRIGGER lineage_no_change BEFORE UPDATE OR DELETE ON "LineageEvent" FOR EACH ROW EXECUTE FUNCTION fliq_lineage_locked();
CREATE TRIGGER lineage_no_truncate BEFORE TRUNCATE ON "LineageEvent" FOR EACH STATEMENT EXECUTE FUNCTION fliq_lineage_locked();

-- Not readable or writable through Supabase's public API; only the servers.
ALTER TABLE "VideoRights" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RemixRequest" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "VideoContributor" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "VideoAttribution" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "RevenueShare" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CopyrightClaim" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "LineageEvent" ENABLE ROW LEVEL SECURITY;
