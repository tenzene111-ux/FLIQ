-- Telegram-style inbox, round 3: calls, channels, auto-delete timers and
-- scheduled messages.
ALTER TABLE "Conversation" ADD COLUMN "isChannel" BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE "Conversation" ADD COLUMN "description" TEXT;
ALTER TABLE "Conversation" ADD COLUMN "autoDeleteSeconds" INTEGER;
ALTER TABLE "Message" ADD COLUMN "callId" TEXT;
ALTER TABLE "Message" ADD COLUMN "expiresAt" TIMESTAMP(3);
CREATE INDEX "Message_expiresAt_idx" ON "Message"("expiresAt") WHERE "expiresAt" IS NOT NULL;

CREATE TABLE "Call" (
    "id" TEXT NOT NULL,
    "conversationId" TEXT NOT NULL,
    "callerId" TEXT NOT NULL,
    "type" TEXT NOT NULL,
    "status" TEXT NOT NULL DEFAULT 'ringing',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "answeredAt" TIMESTAMP(3),
    "endedAt" TIMESTAMP(3),
    CONSTRAINT "Call_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "Call_conversationId_idx" ON "Call"("conversationId");
ALTER TABLE "Call" ADD CONSTRAINT "Call_conversationId_fkey" FOREIGN KEY ("conversationId") REFERENCES "Conversation"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "ScheduledMessage" (
    "id" TEXT NOT NULL,
    "conversationId" TEXT NOT NULL,
    "senderId" TEXT NOT NULL,
    "text" TEXT NOT NULL,
    "sendAt" TIMESTAMP(3) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "ScheduledMessage_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "ScheduledMessage_sendAt_idx" ON "ScheduledMessage"("sendAt");
CREATE INDEX "ScheduledMessage_conversationId_senderId_idx" ON "ScheduledMessage"("conversationId", "senderId");
ALTER TABLE "ScheduledMessage" ADD CONSTRAINT "ScheduledMessage_conversationId_fkey" FOREIGN KEY ("conversationId") REFERENCES "Conversation"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- Ringing, answering and hanging up reach both phones live.
CREATE OR REPLACE FUNCTION fliq_call_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE p RECORD;
BEGIN
  FOR p IN SELECT "userId" FROM "ConversationParticipant" WHERE "conversationId" = NEW."conversationId" LOOP
    PERFORM fliq_realtime_signal(p."userId", 'call', jsonb_build_object(
      'conversationId', NEW."conversationId",
      'callId', NEW.id,
      'status', NEW.status,
      'type', NEW.type,
      'callerId', NEW."callerId"
    ));
  END LOOP;
  RETURN NEW;
END $$;

CREATE TRIGGER fliq_call_signal AFTER INSERT OR UPDATE OF "status" ON "Call"
  FOR EACH ROW EXECUTE FUNCTION fliq_call_signal();
