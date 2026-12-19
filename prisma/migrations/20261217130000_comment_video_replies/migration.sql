-- A video can answer a comment (TikTok-style "reply with video").
ALTER TABLE "Video" ADD COLUMN "replyToCommentId" TEXT;
ALTER TABLE "Video" ADD CONSTRAINT "Video_replyToCommentId_fkey" FOREIGN KEY ("replyToCommentId") REFERENCES "Comment"("id") ON DELETE SET NULL ON UPDATE CASCADE;
CREATE INDEX "Video_replyToCommentId_idx" ON "Video"("replyToCommentId");
