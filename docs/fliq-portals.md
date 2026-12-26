# FLIQ PORTALS

Portals are reusable cards that take someone from where they are to another
FLIQ experience; journeys are ordered paths of portals a creator builds. They
sit on top of the existing navigation (tabs and screens are unchanged).

## What a portal can open

| Kind | Opens | Rules kept from the target |
| --- | --- | --- |
| video | the video | its privacy (everyone / followers / only me) |
| profile | a creator profile | blocks |
| chat | a group chat (asks to join) | only while the portal owner runs the group |
| community | a channel (asks to join) | channel rules |
| live | a LIVE room | waits while scheduled, falls back to host profile once ended |
| event | a scheduled LIVE | same as live, needs a start time |
| interactive | a CHOICE story | needs story edges |
| capsule | a time capsule | capsule permissions, own capsules only |
| world | not yet | arrives with FLIQ REALM (shown disabled) |

A portal never grants more than the target already allows.

## Access

`everyone`, `followers`, `mutuals`, `invited` (named people) or `link` (secret
key in the link). Invited and link portals answer 404 to everyone else;
follower and mutual portals answer 403 with `need: "follow"`. Blocked users
get 404. Owners can switch a portal off or make a new link (old links stop).
A journey's access also opens the portals inside it, only from the journey.

## Journeys

Up to 12 steps. Viewers see "Step 2 of 5", Next / Back, and progress is saved
(`JourneyProgress`). Counts: starts and finishes for the creator.

## Navigation history and context

The app keeps a trail (`PortalTrail`) and wraps the opened screen in a slim
portal bar: back to where you came from, where you are in a journey, history
and next step. Visits are saved (`PortalVisit`, with where you came from) for
"Recently opened" and deleted after 90 days or when you clear history. History
rechecks access, so a revoked portal disappears.

## Where it shows

- Settings → Portals & journeys, Create → Portals & journeys
- Video ⋯ → Make a portal; up to 3 portal cards on a video
- Up to 6 portal cards on a profile
- Chat links to fliqapp.app/p/… and /j/… show an Open button
- fliqapp.app/p/CODE and /j/CODE open the app (Android App Links) or show a
  public preview

## Server

Shared `src/lib/portals.ts` + `src/lib/portals-handlers.ts`; the AWS API owns
`/api/portals` (`backend/src/future/portals.controller.ts`) and purges old
visits every minute. Checks: `scripts/test/portals-check.mjs` (CI runs it on
the website and the API).
