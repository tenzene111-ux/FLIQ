-- FLIQ VOICE BRIDGE: translated subtitles (and an optional AI voice) in calls,
-- and translated chat messages.
-- CreateTable
CREATE TABLE "VoiceSettings" (
    "userId" TEXT NOT NULL,
    "speak" TEXT NOT NULL DEFAULT 'en',
    "hear" TEXT NOT NULL DEFAULT 'en',
    "audio" BOOLEAN NOT NULL DEFAULT false,
    "voice" TEXT NOT NULL DEFAULT 'nova',
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "VoiceSettings_pkey" PRIMARY KEY ("userId")
);

-- CreateTable
CREATE TABLE "CallTranslation" (
    "id" TEXT NOT NULL,
    "callId" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "shareVoice" BOOLEAN NOT NULL DEFAULT false,
    "subtitles" BOOLEAN NOT NULL DEFAULT false,
    "audio" BOOLEAN NOT NULL DEFAULT false,
    "speak" TEXT NOT NULL DEFAULT 'en',
    "hear" TEXT NOT NULL DEFAULT 'en',
    "paid" BOOLEAN NOT NULL DEFAULT false,
    "counted" BOOLEAN NOT NULL DEFAULT false,
    "secondsUsed" DOUBLE PRECISION NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "CallTranslation_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CallCaption" (
    "id" TEXT NOT NULL,
    "callId" TEXT NOT NULL,
    "speakerId" TEXT NOT NULL,
    "listenerId" TEXT NOT NULL,
    "fromLang" TEXT NOT NULL,
    "toLang" TEXT NOT NULL,
    "text" TEXT NOT NULL,
    "translated" TEXT NOT NULL,
    "seconds" DOUBLE PRECISION NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CallCaption_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "MessageTranslation" (
    "id" TEXT NOT NULL,
    "messageId" TEXT NOT NULL,
    "lang" TEXT NOT NULL,
    "transcript" TEXT,
    "text" TEXT NOT NULL,
    "fromLang" TEXT,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "MessageTranslation_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "MessageTranslationUse" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "messageId" TEXT NOT NULL,
    "paid" BOOLEAN NOT NULL DEFAULT false,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "MessageTranslationUse_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "CallTranslation_userId_createdAt_idx" ON "CallTranslation"("userId", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "CallTranslation_callId_userId_key" ON "CallTranslation"("callId", "userId");

-- CreateIndex
CREATE INDEX "CallCaption_callId_createdAt_idx" ON "CallCaption"("callId", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "MessageTranslation_messageId_lang_key" ON "MessageTranslation"("messageId", "lang");

-- CreateIndex
CREATE INDEX "MessageTranslationUse_userId_createdAt_idx" ON "MessageTranslationUse"("userId", "createdAt");

-- AddForeignKey
ALTER TABLE "VoiceSettings" ADD CONSTRAINT "VoiceSettings_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CallTranslation" ADD CONSTRAINT "CallTranslation_callId_fkey" FOREIGN KEY ("callId") REFERENCES "Call"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CallCaption" ADD CONSTRAINT "CallCaption_callId_fkey" FOREIGN KEY ("callId") REFERENCES "Call"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "MessageTranslation" ADD CONSTRAINT "MessageTranslation_messageId_fkey" FOREIGN KEY ("messageId") REFERENCES "Message"("id") ON DELETE CASCADE ON UPDATE CASCADE;


-- Only the server reads these tables (row level security on, no policies).
ALTER TABLE "VoiceSettings" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CallTranslation" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "CallCaption" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "MessageTranslation" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "MessageTranslationUse" ENABLE ROW LEVEL SECURITY;

-- A new translated line reaches the listener's phone (and the speaker's own)
-- at once, so subtitles keep up with the conversation.
CREATE OR REPLACE FUNCTION fliq_caption_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE body JSONB;
BEGIN
  body := jsonb_build_object(
    'callId', NEW."callId", 'id', NEW.id, 'speakerId', NEW."speakerId",
    'listenerId', NEW."listenerId", 'fromLang', NEW."fromLang", 'toLang', NEW."toLang",
    'text', NEW.text, 'translated', NEW.translated, 'seconds', NEW.seconds,
    'createdAt', NEW."createdAt"
  );
  PERFORM fliq_realtime_signal(NEW."listenerId", 'call_caption', body);
  PERFORM fliq_realtime_signal(NEW."speakerId", 'call_caption', body);
  RETURN NEW;
END $$;
CREATE TRIGGER fliq_caption_signal AFTER INSERT ON "CallCaption"
  FOR EACH ROW EXECUTE FUNCTION fliq_caption_signal();

-- Turning subtitles or voice sharing on or off shows on both phones.
CREATE OR REPLACE FUNCTION fliq_call_translation_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE p RECORD;
BEGIN
  FOR p IN SELECT cp."userId" FROM "ConversationParticipant" cp JOIN "Call" c ON c."conversationId" = cp."conversationId"
           WHERE c.id = NEW."callId" LOOP
    PERFORM fliq_realtime_signal(p."userId", 'call_translation', jsonb_build_object(
      'callId', NEW."callId", 'userId', NEW."userId",
      'shareVoice', NEW."shareVoice", 'subtitles', NEW.subtitles
    ));
  END LOOP;
  RETURN NEW;
END $$;
CREATE TRIGGER fliq_call_translation_signal AFTER INSERT OR UPDATE OF "shareVoice", "subtitles" ON "CallTranslation"
  FOR EACH ROW EXECUTE FUNCTION fliq_call_translation_signal();
