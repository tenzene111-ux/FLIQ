# Live updates (Phase 5, part 1)

New messages, notifications and "Seen" now show up straight away instead of on
the next poll. It uses Supabase Realtime and needs no new settings: it switches
on by itself wherever Supabase sign-in is on (Phase 3).

## How it works

1. **The database sends the signal.** Triggers on `Message`, `Notification`
   and `ConversationParticipant.lastReadAt` (migration
   `20261212150000_realtime_events`) call `realtime.send()` with a short signal
   on each affected person's private channel `user:<authUserId>`:
   - `message` → `{ conversationId, messageId, senderId }` to every member
   - `notification` → `{ id, type }` to the recipient
   - `read` → `{ conversationId, userId }` to the other members

   Because it happens in the database, it covers every writer (website, the API
   on AWS, scripts). Signals carry no message text or names: apps reload the
   details through the normal API, which applies all the privacy rules. A
   Realtime problem never stops the row from saving.
2. **Only the owner can listen.** The migration adds a rule on
   `realtime.messages`: a signed-in Supabase user may only join
   `user:<their own id>`. There is no rule for sending, so apps can't post
   fake signals; `fliq_realtime_signal()` is not callable from apps either.
3. **Apps listen.** `GET /api/realtime/session` returns the Realtime address,
   the public key and the person's topic. The website also gets a short-lived
   Supabase access token (made with the admin API, no password needed; the
   renewal token stays in the httpOnly `fliq_rt` cookie). The phone app passes
   `?token=none` and uses its own Supabase session.
   In the browser, `src/lib/realtime-client.ts` keeps one connection;
   `useRealtime()` refreshes the inbox, the open chat, Activity and the unread
   badges. Polling stays as a safety net and slows down while live.

## Checking it

- Locally/CI: `scripts/test/realtime-check.mjs` installs a stand-in
  `realtime.send()` that records calls, then sends a message, reads it and
  follows someone (through the website and the API) and checks who was told.
- Production: open the inbox in two browsers signed in as two people and send
  a message; it should appear on the other side within a second. Supabase
  dashboard → Realtime → Inspector shows the channels.

Outside Supabase (local Postgres) the `realtime` schema doesn't exist and the
triggers do nothing.
