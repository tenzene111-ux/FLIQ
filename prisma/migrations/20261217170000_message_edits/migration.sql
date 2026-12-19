-- Telegram-style chat: edited messages, and live updates when a message is
-- edited, deleted or gets a reaction (new messages already send one).
ALTER TABLE "Message" ADD COLUMN "editedAt" TIMESTAMP(3);

CREATE OR REPLACE FUNCTION fliq_message_change_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  member RECORD;
  conv TEXT;
  msg TEXT;
BEGIN
  IF TG_TABLE_NAME = 'Message' THEN
    IF NEW."text" IS NOT DISTINCT FROM OLD."text"
       AND NEW."isDeleted" IS NOT DISTINCT FROM OLD."isDeleted" THEN
      RETURN NULL;
    END IF;
    conv := NEW."conversationId";
    msg := NEW.id;
  ELSE
    msg := COALESCE(NEW."messageId", OLD."messageId");
    SELECT "conversationId" INTO conv FROM "Message" WHERE id = msg;
    IF conv IS NULL THEN
      RETURN NULL;
    END IF;
  END IF;
  FOR member IN
    SELECT "userId" FROM "ConversationParticipant" WHERE "conversationId" = conv
  LOOP
    PERFORM fliq_realtime_signal(member."userId", 'message',
      jsonb_build_object('conversationId', conv, 'messageId', msg, 'changed', true));
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_message_change_signal ON "Message";
CREATE TRIGGER fliq_message_change_signal AFTER UPDATE OF "text", "isDeleted" ON "Message"
  FOR EACH ROW EXECUTE FUNCTION fliq_message_change_signal();

DROP TRIGGER IF EXISTS fliq_reaction_signal ON "MessageReaction";
CREATE TRIGGER fliq_reaction_signal AFTER INSERT OR DELETE ON "MessageReaction"
  FOR EACH ROW EXECUTE FUNCTION fliq_message_change_signal();
