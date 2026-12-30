# FLIQ DNA: lineage, credits and copyright

Every video has a **Credits & lineage** page (long-press a video → Credits & lineage).

## What it shows

- **Family tree.** From the first original down through its duets, stitches and remixes. Drag and pinch to look around, and tap a box to watch that video. Private videos stay hidden boxes; videos taken down show as "Taken down".
- **Made by.** The creator, the video it came from, the sound and its owner, and the people the creator credited (role, and their share of gifts, which only the people in the shares can see).
- **Gift shares.** Shown to the creator and the people sharing. Gifts sent to the video are split automatically by these shares.
- **Sources.** Web links to where something in the video came from.
- **Remix rights.** The creator chooses: anyone can remix, ask me first, or nobody. Plus the duet, stitch, footage remix, sound and download switches.
- **Copyright.** "This copies my work" claims, the creator's answer and FLIQ's decision.
- **History.** Every change above, with who did it and when.

## Rules

- **Credits need a yes.** A credit (and its share) counts only after the person accepts. Changing an agreed credit sends it back for a new yes. The creator can't take back an accepted credit; only that person can take it off.
- **The creator keeps at least 10%** of a video's gifts. Credits and the original's share can add up to 90%.
- **Ask first.** When a video is set to "Ask me", a duet, stitch or remix is refused until its creator approves that person's request. The creator can ask for up to 50% of the remix's gifts. Each approval is used by one video.
- **Claims.** Anyone except the creator can claim a published video copies their work. They describe what was copied, link to their original (a FLIQ link must be one of their own videos) and confirm it's theirs. The creator can answer once. FLIQ's team decides in the website's **Admin → Copyright** page: upholding takes the video down. Both sides are told. The claimant can withdraw while it's open.
- **Video gifts.** `POST /api/videos/:id/dna/gift` charges the sender's coins once (a retried request with the same id isn't charged again) and pays diamonds by the shares. Every part is recorded in `RevenueShare`.

## Why the history can't be changed

`LineageEvent` rows can only be added:

- The database numbers each row, links it to the row before it (`prevHash`) and hashes it (`fliq_lineage_hash`). The app can't choose these values.
- The database refuses any `UPDATE`, `DELETE` or `TRUNCATE` on the table.
- `GET /api/videos/:id/dna/verify` re-checks every hash and link. The app shows "History locked and checked".
- There are no foreign keys, so the history stays when a video or an account is removed.
- Row-level security is on, so Supabase's public API can't read or write any DNA table.

## Routes

The AWS API answers all of these itself, using the same handlers as the website (`src/lib/dna-handlers.ts`):

| Route | What |
| --- | --- |
| `GET /api/videos/:id/dna` | everything above, as the viewer may see it |
| `GET /api/videos/:id/dna/verify` | history check |
| `GET /api/videos/:id/dna/earnings` | gifts and who earned what (people in the shares) |
| `PUT /api/videos/:id/dna/rights` | creator: remix policy and switches |
| `POST/PATCH/DELETE /api/videos/:id/dna/contributors[/:userId]` | credits |
| `POST /api/videos/:id/dna/contributors/:userId/answer` | accept or decline |
| `POST/DELETE /api/videos/:id/dna/attributions[/:id]` | source links |
| `POST /api/videos/:id/dna/remix-requests` | ask to remix |
| `POST /api/videos/:id/dna/claims` | open a claim |
| `POST /api/videos/:id/dna/gift` | gift a video |
| `GET /api/dna/remix-requests?box=incoming\|outgoing`, `POST /api/dna/remix-requests/:id/decide\|cancel` | remix requests |
| `GET /api/dna/credits` | credits given to you |
| `GET /api/dna/claims?box=mine\|against`, `POST /api/dna/claims/:id/counter\|withdraw` | claims |
| `GET /api/admin/dna/claims`, `POST /api/admin/dna/claims/:id/resolve` | FLIQ's team |

Checks: `scripts/test/dna-check.mjs` (71 checks, run in CI against both servers) and `mobile/test/features/dna/dna_test.dart`.
