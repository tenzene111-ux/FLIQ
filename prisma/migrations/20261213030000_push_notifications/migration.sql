-- Phase 5: push notifications through Firebase Cloud Messaging.
--
-- Phones register their push token in "PushDevice". When a notification or a
-- direct message is saved, Postgres asks the website to push it (an HTTP call
-- through Supabase's pg_net, so every writer is covered: website, AWS API,
-- scripts). The call carries only the row's id and a shared secret; the website
-- looks up the details and sends the push with its own Firebase key.
--
-- Outside Supabase (local dev, CI) pg_net doesn't exist and nothing is sent.

CREATE TABLE "PushDevice" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "token" TEXT NOT NULL,
    "platform" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "lastSeenAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "PushDevice_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "PushDevice_token_key" ON "PushDevice"("token");
CREATE INDEX "PushDevice_userId_idx" ON "PushDevice"("userId");
ALTER TABLE "PushDevice" ADD CONSTRAINT "PushDevice_userId_fkey"
  FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

CREATE TABLE "PushHook" (
    "id" TEXT NOT NULL,
    "url" TEXT NOT NULL,
    "secret" TEXT NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,
    CONSTRAINT "PushHook_pkey" PRIMARY KEY ("id")
);

-- Like every other table: no access through Supabase's public API.
ALTER TABLE "PushDevice" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "PushHook" ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_net') THEN
    CREATE EXTENSION IF NOT EXISTS pg_net;
  END IF;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'pg_net not enabled: %', SQLERRM;
END;
$$;

CREATE OR REPLACE FUNCTION fliq_push_request(kind TEXT, row_id TEXT, target_users TEXT[])
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  hook RECORD;
BEGIN
  IF to_regnamespace('net') IS NULL THEN
    RETURN;
  END IF;
  -- Only bother the website when someone concerned has a phone registered.
  IF NOT EXISTS (SELECT 1 FROM "PushDevice" WHERE "userId" = ANY(target_users)) THEN
    RETURN;
  END IF;
  SELECT url, secret INTO hook FROM "PushHook" WHERE id = 'default';
  IF hook IS NULL THEN
    RETURN;
  END IF;
  EXECUTE 'SELECT net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 5000)'
    USING hook.url,
          jsonb_build_object('kind', kind, 'id', row_id),
          jsonb_build_object('Content-Type', 'application/json', 'x-fliq-push-secret', hook.secret);
EXCEPTION WHEN OTHERS THEN
  -- A push must never stop the like, comment or message from saving.
  RAISE WARNING 'fliq push skipped: %', SQLERRM;
END;
$$;

CREATE OR REPLACE FUNCTION fliq_notification_push() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM fliq_push_request('notification', NEW.id, ARRAY[NEW."recipientId"]);
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_notification_push ON "Notification";
CREATE TRIGGER fliq_notification_push AFTER INSERT ON "Notification"
  FOR EACH ROW EXECUTE FUNCTION fliq_notification_push();

CREATE OR REPLACE FUNCTION fliq_message_push() RETURNS TRIGGER
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  PERFORM fliq_push_request('message', NEW.id, ARRAY(
    SELECT "userId" FROM "ConversationParticipant"
    WHERE "conversationId" = NEW."conversationId" AND "userId" <> NEW."senderId" AND NOT muted
  ));
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS fliq_message_push ON "Message";
CREATE TRIGGER fliq_message_push AFTER INSERT ON "Message"
  FOR EACH ROW EXECUTE FUNCTION fliq_message_push();

DO $$
BEGIN
  REVOKE ALL ON FUNCTION fliq_push_request(TEXT, TEXT, TEXT[]) FROM PUBLIC;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    REVOKE ALL ON FUNCTION fliq_push_request(TEXT, TEXT, TEXT[]) FROM anon;
  END IF;
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    REVOKE ALL ON FUNCTION fliq_push_request(TEXT, TEXT, TEXT[]) FROM authenticated;
  END IF;
END;
$$;
