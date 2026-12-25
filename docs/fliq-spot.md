# FLIQ SPOT

Messages and videos people leave at real places, found by going there.

## Where it is
- App: Create → **Spot**, Settings → **Spot (places & location)**, and a notification when someone leaves a spot just for you (`[s:CODE]`).
- Server: `/api/spot`, answered by the AWS API itself (`backend/src/future/spot.controller.ts`) and by the website (`src/app/api/spot/[[...path]]/route.ts`), both using `src/lib/spot.ts` + `src/lib/spot-handlers.ts`.
- Database: `Spot`, `SpotFind`, `SpotReport`, `SpotSettings`, `SpotZone` (migration `20261224200000_fliq_spot`).

## How it works
- A spot is left **exactly where you stand** (GPS accuracy must be 100 m or better), with a radius of 25–200 m, a duration (3 h, 1 day, 1 week, 30 days, or until deleted) and who can find it: everyone nearby, followers, people you follow each other with, chosen people (mutuals only) or only you.
- People see spots within 1.5 km. Content stays locked until they stand within the radius (+30 m slack) and tap Open.
- Camera view: the phone's camera with spots floating in their compass direction (GPS + compass, `sensors_plus`). Flutter's AR plugins are abandoned, so no 3D anchors; this works on every phone with a compass.

## Safety and privacy
- **Approximate mode is on by default**: searches snap to about 1 km and use a 3 km area; you can't leave or open spots until you switch to exact location. A phone that only shares an approximate or faked location also can't leave or open spots.
- Others get a **blurred position** (about 50 m) and **rounded distance**; never the exact place.
- Shared spots appear **30 minutes after** they're left (`SPOT_SHOW_DELAY_MIN`), so a spot doesn't show where someone is right now.
- Makers see **how many** found a spot, never who or when. The server keeps only a rough last position (about 1 km) to stop impossible jumps ("teleport" scans of other cities: 429).
- Blocks hide spots both ways. Spots "just for someone" need a mutual follow, max 3 active per person, and people can refuse them.
- Messages go through the safety check; anything flagged is refused (stricter than posts).
- Reports (including "someone is tracking me") go to the team's report queue; 3 reports hide a spot.
- Limits: 20 spots a day, 100 active.
- **No-spot zones** (schools, hospitals, shelters): the team adds them with `POST /api/spot/zones` (admin only). New zones take down spots inside them.
- Location is only used while a SPOT screen is open. No background location permission.

## Checks
- `scripts/test/spot-check.mjs` (48 checks), run in CI against both servers. App tests: `mobile/test/features/spot/spot_test.dart`.
