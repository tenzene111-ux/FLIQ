# FLIQ CO-CREATE

Several creators make one video together.

## How it works

- **Projects.** Create → Create together → New project. The owner invites
  people by username, choosing what each can do and how they're credited.
- **Roles.** Owner (everything, posts the video), editor (edits), commenter
  (comments and suggests changes), viewer (watches). Up to 10 people.
- **The shared edit.** The phone editor's draft is the project's document,
  with every clip, sound and voice-over uploaded to R2 (`cocreate/<user>/`).
  Each save names the version it started from. If someone saved meanwhile,
  the server merges both (texts and stickers item by item, everything else
  part by part). Parts both people changed differently come back as
  conflicts (HTTP 409) and nothing is saved until the person picks "yours"
  or "theirs" for each one.
- **Live.** A database trigger sends each member a `project` signal on their
  Supabase Realtime channel when the edit, comments or suggestions change;
  open editors also check every 6 seconds. The editor shows who's editing.
- **Versions.** Every save is kept (`CoProjectVersion`) with a one-line
  summary and its author. Editors can restore any version; it's saved as a
  new version, so nothing is lost.
- **Comments** can be tied to a moment in the video. **Suggestions** are a
  whole proposed edit; editors take (merged with newer changes, asking which
  side wins on a clash) or pass.
- **Shares.** The owner offers members a % of the video's gifts; it counts
  only once they agree, and the owner always keeps at least 10%.
- **Posting.** The owner taps Next in the editor and posts as usual. The
  video is linked to the project, every member is credited in FLIQ DNA with
  their role and agreed share (so gifts split automatically), and the
  video's locked history records that it was made together. A posted
  project's edit is final.

## Where the code is

- Rules: `src/lib/cocreate.ts` (merge, checks, summaries).
- Handlers: `src/lib/cocreate-handlers.ts`, shared by the website
  (`src/app/api/cocreate/[[...path]]`) and the AWS API
  (`backend/src/future/cocreate.controller.ts`, which owns `/api/cocreate`).
- Database: migration `20261219040000_fliq_cocreate`.
- App: `mobile/lib/features/cocreate/` and the editor's `session`.
- Checks: `scripts/test/cocreate-check.mjs` (run against both servers in CI),
  `mobile/test/features/cocreate/cocreate_test.dart`.
