# FLIQ MEMORY

Private search of your own FLIQ history in plain words, like "the cooking
video Pema sent me last month".

## What goes in

Off until the person turns it on (App: Settings → FLIQ Memory, or the search
screen's memory button). Then the AWS API adds their history every minute
(`indexDueUsers` in `backend/src/main.ts`):

| Source | From |
| --- | --- |
| liked, saved | `Like`, `Save` |
| watched | `VideoView` with 3+ seconds watched (one per video) |
| posted | their own published videos |
| comment | their comments |
| message | chat messages (only if they switch chats on; off by default) |

Each thing becomes one `MemoryItem` with a short text ("You liked Video by
Noah (@noah) · "Easy pasta recipe" · #food"). History reaches back 365 days.

## Search

`POST /api/memory/search { q }` (both servers; the AWS API owns `/api/memory`).
The question is read for:

- **when**: today, yesterday, last/this week, last/this month, last/this year, "3 weeks ago"
- **who**: @handles, or names of people who appear in your own memory
- **what kind**: liked, saved, watched, posted, comment, "sent me"/chat
- **words**: everything else

With `OPENAI_API_KEY` set, each item's text is embedded
(`text-embedding-3-small`, 256 dimensions, stored as bytes) and search ranks by
meaning plus words. Without it, search matches words, and the app says so.

Before results go out, anything the person can no longer see is dropped:
removed or private videos, people they blocked or who blocked them, deleted or
expired messages, chats they left.

## Privacy

- Only the owner can search, list or change their memory.
- Switching a source off deletes it. Turning MEMORY off deletes everything.
- "Forget this" keeps only an empty marker so the thing isn't added again.
- "Delete everything" empties it and pauses it.
- Account deletion deletes it (foreign key cascade).
- Only the short descriptions are sent to OpenAI, never media.

## Routes

| Method | Path | |
| --- | --- | --- |
| GET | `/api/memory` | settings, counts, whether AI search is on |
| PATCH | `/api/memory/settings` | `{ enabled?, paused?, sources? }` |
| POST | `/api/memory/refresh` | add new history now |
| POST | `/api/memory/search` | `{ q }` |
| DELETE | `/api/memory/items/:id` | forget one thing |
| DELETE | `/api/memory/items` | forget everything |

## Tests

`scripts/test/memory-check.mjs` (CI runs it on the website in words mode and on
the API by meaning against `scripts/test/fake-openai.mjs`). App:
`mobile/test/features/memory/memory_test.dart`.
