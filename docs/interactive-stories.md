# FLIQ CHOICE: interactive stories

A creator turns one of their posted videos into a branching story. Each clip
can end with up to 4 choices; each choice plays another clip, which can have
choices of its own (up to 8 levels, 30 choices). A clip with no choices is an
ending and can be given a name.

## For creators (app)

Open your video, press and hold (or ⋯) → **Make it interactive**.

- **Add a choice:** type the button text, then pick a new clip from your
  gallery (posted only inside the story, status `branch`) or one of your
  posted videos.
- **Choices show:** when the clip ends (default) or after N seconds while it
  keeps playing.
- **Countdown:** off, or 5–30 seconds; when time runs out the chosen default
  (or the first choice) plays.
- **Endings:** name each ending clip.
- **Story numbers:** people who started, finished, completion rate, replays,
  how many reached each ending, picks per choice, where people stopped.

## For viewers

Story videos show an "Interactive story · you choose" badge in the feed and
stop at the end for the choices instead of looping. After a pick, everyone's
picks show as poll percentages, then the next clip plays. Progress is saved:
coming back offers "Carry on" or "Start from the beginning".

## Server

Tables `ChoiceEdge`, `ChoiceScene`, `ChoicePick`, `ChoiceProgress`
(migration `20261218090000_choice_stories`). Rules in `src/lib/choices.ts`.

| Route | What |
| --- | --- |
| `GET /api/videos/:id/choices` | the story (404 if none or not allowed) |
| `PUT /api/videos/:id/choices` | owner saves choices + scenes |
| `DELETE /api/videos/:id/choices` | owner removes the story |
| `POST /api/videos/:id/choices/pick` | `{choiceId}` → next clip + counts |
| `POST /api/videos/:id/choices/progress` | `{action: start|restart|end, videoId}` |
| `GET /api/videos/:id/choices/analytics` | owner only |

The request handlers live in `src/lib/choice-handlers.ts`, shared with the
AWS API, which answers these routes itself.

Story clips play through the normal video player and Cloudflare Stream HLS,
so ordinary feed playback is unchanged; only the next possible clips are
loaded while the viewer decides.

Checks: `scripts/test/choices-check.mjs` (runs in CI against the website and
the API) and `mobile/test/features/choice/choice_test.dart`.
