-- Phase 5: live updates through Supabase Realtime.
--
-- When a notification or a direct message is saved, Postgres itself sends a
-- small "something changed" signal to each person it concerns, on their own
-- private channel `user:<authUserId>`. Apps then fetch the details through the
-- normal API, so the signal never carries private content. Because this runs in
-- the database, it covers every writer: the website, the API on AWS and scripts.
--
-- Outside Supabase (local dev, CI) the `realtime` schema doesn't exist; the
-- functions then do nothing, and the channel rule below is skipped.

CREATE OR REPLACE FUNCTION fliq_realtime_signal(target_user TEXT, event TEXT, payload JSONB)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  auth_id UUID;
BEGIN
  IF to_regprocedure('realtime.send(jsonb,text,text,boolean)') IS NULL THEN
    RETURN;
  END IF;
  SELECT "authUserId" INTO auth_id FROM "User" WHERE id = target_user;
  IF auth_id IS NULL THEN
    RETURN;
  END IF;
  PERFORM realtime.send(payload, event, 'user:' || auth_id::text, true);
EXCEPTION WHEN OTHERS THEN
  -- A live update must never stop the like, comment or message from saving.
  RAISE WARNING 'fliq realtime signal skipped: %', SQLERRM;
END;
$$;

CREATE OR REPLACE FUNCTION fliq_notification_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM fliq_realtime_signal(NEW."recipientId", 'notification',
    jsonb_build_object('id', NEW.id, 'type', NEW.type));
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_notification_signal ON "Notification";
CREATE TRIGGER fliq_notification_signal AFTER INSERT ON "Notification"
  FOR EACH ROW EXECUTE FUNCTION fliq_notification_signal();

CREATE OR REPLACE FUNCTION fliq_message_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  member RECORD;
BEGIN
  FOR member IN
    SELECT "userId" FROM "ConversationParticipant" WHERE "conversationId" = NEW."conversationId"
  LOOP
    PERFORM fliq_realtime_signal(member."userId", 'message',
      jsonb_build_object('conversationId', NEW."conversationId", 'messageId', NEW.id, 'senderId', NEW."senderId"));
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_message_signal ON "Message";
CREATE TRIGGER fliq_message_signal AFTER INSERT ON "Message"
  FOR EACH ROW EXECUTE FUNCTION fliq_message_signal();

-- "Seen": tell the other members when someone reads a conversation.
CREATE OR REPLACE FUNCTION fliq_read_signal() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  member RECORD;
BEGIN
  IF NEW."lastReadAt" IS NOT DISTINCT FROM OLD."lastReadAt" THEN
    RETURN NULL;
  END IF;
  FOR member IN
    SELECT "userId" FROM "ConversationParticipant"
    WHERE "conversationId" = NEW."conversationId" AND "userId" <> NEW."userId"
  LOOP
    PERFORM fliq_realtime_signal(member."userId", 'read',
      jsonb_build_object('conversationId', NEW."conversationId", 'userId', NEW."userId"));
  END LOOP;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_read_signal ON "ConversationParticipant";
CREATE TRIGGER fliq_read_signal AFTER UPDATE OF "lastReadAt" ON "ConversationParticipant"
  FOR EACH ROW EXECUTE FUNCTION fliq_read_signal();

-- Only the owner of `user:<id>` may listen on it (and nobody may send on it
-- from an app: there is no insert rule, so only the database can).
DO $$
BEGIN
  IF to_regclass('realtime.messages') IS NOT NULL
     AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated')
     AND NOT EXISTS (
       SELECT 1 FROM pg_policies
       WHERE schemaname = 'realtime' AND tablename = 'messages' AND policyname = 'fliq users read their own channel'
     ) THEN
    EXECUTE $p$
      CREATE POLICY "fliq users read their own channel" ON realtime.messages
      FOR SELECT TO authenticated
      USING (
        realtime.messages.extension = 'broadcast'
        AND (SELECT realtime.topic()) = 'user:' || (SELECT auth.uid())::text
      )
    $p$;
  END IF;
END;
$$;

-- Supabase would otherwise let apps call the signal function directly (RPC).
REVOKE ALL ON FUNCTION fliq_realtime_signal(TEXT, TEXT, JSONB) FROM PUBLIC;
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION fliq_realtime_signal(TEXT, TEXT, JSONB) FROM anon';
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'REVOKE ALL ON FUNCTION fliq_realtime_signal(TEXT, TEXT, JSONB) FROM authenticated';
  END IF;
END;
$$;
