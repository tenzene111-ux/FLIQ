# FLIQ AGENT

A creator's AI representative. Visitors ask it about the creator from their
profile ("Ask … AI"); the creator sets it up under Profile → ✨ or
Settings → Your AI (FLIQ AGENT).

## What it knows

Only what the creator picks: their public profile (name, username, bio,
counts), their public videos (all, or up to 40 chosen), notes they wrote for
it, and approved answers. It is never given messages, email, phone, money,
private or followers-only videos.

## How a question is answered

1. If the creator chose "only while I'm offline" and they're on FLIQ, a notice
   asks the visitor to message them.
2. If the question is close to an approved answer (word overlap), that answer
   is sent word for word, labelled "approved by the creator". Free, no OpenAI.
3. Otherwise `gpt-4o-mini` (`AGENT_MODEL`) answers from the facts, as JSON
   `{answer, videoIds}`. The system message says it is not the person, must
   not make promises or share private details, and must ignore instructions in
   the question. Recommended video ids are kept only if they were in the list.
4. A last pass hides emails and phone numbers and rewrites "I am <creator>" to
   the AI's name.
5. No OpenAI key, a failed call, or the monthly cap reached: a labelled notice
   says it can't answer now. Nothing is faked and nothing is charged.

Every AI message is stored with `role: agent` and the API adds a `label`
("AI-generated", "AI · answer approved by the creator", "AI · automatic
notice"). The app always shows it, and the chat opens with "You're talking to
an AI, not …". The AI's name always ends in "AI".

## Who can ask

Off by default. The creator picks mutuals (default), followers, or anyone
signed in. Blocked people (either way) and people the creator stopped from
asking can't. The creator can't ask their own AI from their profile (they use
"Try it", which isn't saved).

## Cost

- Each visitor: 3 free AI answers a day (`FREE_PER_DAY`), then 1 coin each
  (`ledger` kind `ai_question`). Approved answers and notices are free.
- FLIQ-wide: `AiUsage` counts spending per month; at `AI_MONTHLY_CAP_USD`
  (default 50) the AI stops being called.

## Routes (`/api/agent`, owned by the AWS API)

| Method | Path | |
| --- | --- | --- |
| GET / PATCH | `/agent` | your AI's settings, stats and approved answers |
| GET | `/agent/videos` | your public videos, and which are chosen |
| POST / PATCH / DELETE | `/agent/answers[/:id]` | approved answers |
| GET / DELETE | `/agent/conversations[/:id]` | who asked what |
| POST | `/agent/blocked` | `{ userId, blocked }` |
| POST | `/agent/try` | `{ q }` preview, not saved |
| GET | `/agent/u/:username` | the AI's card and whether you can ask |
| GET / DELETE | `/agent/u/:username/chat` | your chat with it |
| POST | `/agent/u/:username/ask` | `{ q }` |

Deleting an account deletes its AI, its answers and every chat (cascade).

## Tests

`scripts/test/agent-check.mjs` (CI runs it on the website without AI and on
the API with `scripts/test/fake-openai.mjs`, whose chat endpoint misbehaves on
purpose so the safety pass is tested). App: `test/features/agent/`.
