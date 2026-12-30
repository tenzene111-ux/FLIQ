-- Telegram-style inbox, round 2: pinned/archived chats, a pinned message,
-- Saved Messages and forwarded messages.
ALTER TABLE "Conversation" ADD COLUMN "isSaved" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "Conversation" ADD COLUMN "pinnedMessageId" TEXT;
ALTER TABLE "ConversationParticipant" ADD COLUMN "pinnedAt" TIMESTAMP(3);
ALTER TABLE "ConversationParticipant" ADD COLUMN "archived" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "Message" ADD COLUMN "forwardedFrom" TEXT;
