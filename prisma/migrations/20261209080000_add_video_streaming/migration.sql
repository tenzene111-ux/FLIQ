-- AlterTable
ALTER TABLE "Video" ADD COLUMN "streamUid" TEXT;
ALTER TABLE "Video" ADD COLUMN "hlsUrl" TEXT;

-- CreateIndex
CREATE UNIQUE INDEX "Video_streamUid_key" ON "Video"("streamUid");
