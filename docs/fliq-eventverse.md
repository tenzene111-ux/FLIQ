# FLIQ EVENTVERSE

Interactive digital events built on FLIQ LIVE and messaging. An event has a
page, sign-up, up to 6 rooms (each room is a normal FLIQ LIVE when it opens),
a crew (moderators, speakers, camera people), polls, questions, an event group
chat, replays and numbers for the host. The AWS API owns `/api/eventverse`;
the website answers the same routes through the shared handlers.

## Data (migration 20261221090000_fliq_eventverse)

Event, EventRoom (links to LiveStream), EventCrew, EventRegistration,
EventPoll / EventPollVote, EventQuestion / EventQuestionVote, EventAttendance.
All tables have RLS on (server-only access, like the other FLIQ tables).

## Who sees and who watches

- Visibility: `public`, `followers`, `invite` (named people), `link`
  (secret `k` in the link, can be replaced). Hidden events answer 404.
- Registration: `none` (anyone who can see it joins rooms), `open`,
  `approval` (host approves). Capacity is optional.
- The LIVE routes (`rtc`, `join`, `stage`, `chat`) refuse anyone the event
  does not let in, so a room can't be entered around the event's rules.
  Event rooms only show in the public LIVE list for public, free, no-sign-up
  events.

## Tickets

Tickets are paid in FLIQ coins only (no card payments). Coins are taken when
registering (ledger `event_ticket`), refunded when the person leaves, is
removed or the event is cancelled (`event_refund`), and the host gets half as
diamonds once the event has ended (`event_ticket_sale`, paid once).
Set `EVENT_TICKETS=off` on both servers where paid events aren't allowed.

## Rooms and cameras

The room's host taps Open room (up to 1 hour before the start). That starts a
LIVE with the room's speakers and camera people already on stage and the
event's moderators as LIVE moderators. Viewers in the app see the event's
cameras (Main plus each camera person's label) and can switch camera or room,
open Polls & Q&A, and their watch time is counted every 30 seconds.

## Polls and questions

Moderators start, close and reopen polls (2-6 answers, one vote each).
Anyone who can watch asks questions (optionally anonymous to other viewers),
upvotes, and moderators answer or hide them. With "review questions" on,
questions wait for a moderator first.

## Replays and numbers

Recording isn't automatic: after the event the host picks one of their posted
videos as each room's replay (who can watch it: attendees, everyone, or off).
Numbers: registrations, attendees per room, average watch time, poll votes,
questions, replay views and ticket coins.

## Timers (AWS API, every 60 s)

Reminders 15 minutes before the start, auto-end 12 hours after the start (or
at the end time), and the ticket payout.

## Tests

`scripts/test/eventverse-check.mjs` (107 checks, run in CI against the
website and the API) and `mobile/test/features/events/events_test.dart`.
