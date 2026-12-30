# FLIQ REALM

Small interactive worlds that people make from a sentence and play in together.

## Safe building blocks
- 5 templates: **meadow**, **island**, **arena**, **space**, **town**, and the 6 colour themes MIRROR uses.
- A fixed object catalogue (`src/lib/realm.ts`): decorations (tree, rock, flower, house, tower, lamp, fountain, bench), signs, collectibles (star 1 pt, coin 1 pt, gem 3 pts), quiz boards (3 pts, answer kept on the server) and race checkpoints (finish 5 pts, best time kept).
- Limits: 40 things, 20 collectibles, 8 quizzes, 8 checkpoints, radius 900 units, up to 24 players.
- Nothing outside the catalogue can be placed. No free-form 3D generation yet.

## Making a world
- `POST /api/realm/generate { prompt, template?, useCoin? }`.
- With an OpenAI key: the AI (gpt-4o-mini, `REALM_MODEL`) picks a template, theme and objects from the catalogue only. Its answer is validated, out-of-catalogue objects are dropped, coordinates clamped, and every word goes through the safety check. 3 free AI setups a day per person, then 1 coin each (ledger `realm_ai`, refunded as `realm_ai_refund` if the AI can't make it). It counts toward the shared AI monthly cap.
- Without AI, or past the free setups without a coin, the **simple builder** makes a world from the words (template by keywords, decorations, a collecting hunt and/or a race). It adds no quiz boards, because those need real questions. The reply says which builder was used.
- Ideas, names, signs, quiz text and chat are all safety checked.

## Permissions
- Owner: everything. Editors (up to 10): change the world. Only the owner sets who can enter (public, followers, link only, private), max players, publishes, deletes, adds editors or removes players.
- Drafts are visible to the owner and editors only. Blocks work both ways. 3 reports hide a world.

## Playing together
- `POST /realm/w/:code/join`, then `POST /realm/w/:code/state { x, z, yaw, since }` about once a second. It returns other players seen in the last 15 s, new events (join, chat, collect, quiz, finish) and the leaderboard.
- Moving faster than 700 units a second is refused (the server keeps the last place). Using something needs the player within 180 units of it.

## App (`mobile/lib/features/realm`)
- Create → Worlds, or Settings → My worlds. Discover (busy now / newest, search) and My worlds.
- Make a world: a sentence, optional template, AI or simple builder line, the coin switch when free setups are used up.
- Editor: a top-down map where things are dragged into place, the catalogue, sign and quiz text, template, colours, who can enter, people, publish.
- Play: a 3D view drawn with MIRROR's engine from a follow camera behind the player (things face you, only what's in view is drawn), or a 2D map (reduced motion starts here). Tap something to walk to it and use it. Points, players here, finds, race progress, chat and the leaderboard are on screen.
- PORTALS can now lead to a published world (`kind: "world"`).

## Checks
- `scripts/test/realm-check.mjs` (CI, website and API; AI and safety checks run on the API with `EXPECT_AI=1`).
- `mobile/test/features/realm/realm_test.dart`.
