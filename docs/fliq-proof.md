# FLIQ PROOF

Credentials people control. There is no score: each credential is one fact.

| Kind | How it's given |
| --- | --- |
| Skill | The holder lists it and asks up to 5 people they **really worked with** (same CO-CREATE project, or an accepted FLIQ DNA credit). Verified at 2 vouches. Expires after 3 years. |
| Project | FLIQ gives it when a CO-CREATE project is published, or when a video credits you (accepted). Revoked if that video or credit goes. |
| Achievement | FLIQ gives it from real activity (first video, first LIVE, 100 / 1,000 followers, story maker, team player, time traveller), or the FLIQ team gives one (Admin → Proof). |

## Checking a credential
Every active credential is signed (HMAC-SHA256, key from `PROOF_SIGNING_KEY`, else derived from `JWT_SECRET`, which both servers share). Its public page is `/proof/v/<code>` and shows **Real and valid**, revoked (with why), expired, on hold, or "doesn't match FLIQ's records" if anything was edited in the database.

## Sharing and privacy
- Each credential: Only me (default for FLIQ-given ones), Followers, or Everyone.
- Profile: shows only active credentials the viewer may see; can be switched off.
- "Worked with" list: Only me by default.
- Share links (`/proof/s/<token>`): only the picked credentials (and optionally collaborations), with an end date or none; the owner sees views and can turn a link off.
- Blocked people can't see each other's credentials. Only public profile fields are ever shown.

## Fraud rules
- Accounts under 7 days old can't vouch.
- Only people asked, who still have a real collaboration, can vouch; nobody vouches for themselves.
- More than 10 vouches a day from one person is refused.
- Vouching back within 30 days for someone who vouched for you puts the skill on hold.
- Reports from 3 different people put any credential on hold.
- On hold → the FLIQ team clears it or revokes it (Admin → Proof).

## Where it lives
- Shared rules and handlers: `src/lib/proof.ts`, `src/lib/proof-handlers.ts` (copied to `backend/src/core`); the AWS API owns `/api/proof/*`.
- Website: `/proof/v/[code]`, `/proof/s/[token]`, `/admin/proof`.
- App: Settings → Credentials (FLIQ PROOF), and a chip on profiles.
- Checks: `scripts/test/proof-check.mjs` (runs in CI against both servers).
