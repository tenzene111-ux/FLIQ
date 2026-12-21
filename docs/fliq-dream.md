# FLIQ DREAM

AI stories from a prompt, played by choosing what happens next.

## How it works

1. Someone describes an idea in the app (Create → Dream, or Settings → Dream).
2. The prompt is checked first: famous characters and franchises, "in the style of" a real
   artist, and real people are refused; then the OpenAI moderation check runs.
3. The website or API saves the dream and a **storyboard job**. Only the AWS API runs jobs
   (`runDreamJobs` every 5 seconds in `backend/src/main.ts`), so nothing waits on a phone.
4. The storyboard job asks the story model (`DREAM_STORY_MODEL`, default gpt-4o-mini) for
   4 to 7 scenes with 2 or 3 choices each and at least two endings. The answer is validated:
   broken links, unreachable scenes and loops back to the start are dropped. The model may
   refuse; the dream is then blocked and any coins refunded.
5. If pictures were asked for, one **image job** per scene runs (`DREAM_IMAGE_MODEL`,
   gpt-image at low quality, 1024×1536). Each picture is checked by moderation before it is
   saved to R2. A blocked or failed picture leaves the scene as text; if no picture works the
   coins come back.
6. The maker can turn a scene into a short **AI video** with Google Gemini
   (`DREAM_VIDEO_MODEL`, default gemini-omni-1.1-flash, 720p, 9:16). It only switches on
   when `GEMINI_API_KEY` is set on the AWS API. Failed videos are refunded.

Nothing is faked: if a provider isn't set up the option is hidden, and a scene with no
picture or video just shows its words.

## Prices and limits

| | Default | Setting |
|---|---|---|
| Free text stories a day | 3 | `DREAM_FREE_STORIES` |
| Free illustrated stories a day | 1 | `DREAM_FREE_ILLUSTRATED` |
| Illustrated story after that | 15 coins | `DREAM_IMAGE_COINS` |
| AI video, per scene | 100 coins | `DREAM_VIDEO_COINS` |
| Dreams per person a day | 20 | |
| New dreams a minute | 6 | |
| FLIQ's monthly spend on DREAM | $30 | `DREAM_MONTHLY_CAP_USD` |

When the monthly cap is reached, jobs stop with a clear message and their coins are refunded, instead of spending more.
Coins move through the ledger (`dream_charge`, `dream_refund`); each refund has its own id,
so a job finishing twice can never refund twice.

## Sharing and safety

- Dreams start **private**. The maker can share with a secret link (`fliqapp.app/d/CODE?k=…`,
  replaceable) or make it public in Explore.
- Every dream carries the label "Made with AI…", in the app and on the web page; pictures and
  videos are tagged "AI picture" / "AI video". Gemini videos also carry Google's SynthID mark.
- Anyone can report a dream (copyright, real person, sexual, violence, hate, other). Reports go
  to the team's normal Reports queue; three reports hide the dream and make it private.
- The prompt is only shown to the maker.

## API (`/api/dream`, served by the AWS API)

See the route list at the top of `src/lib/dream-handlers.ts`.

## Tests

`scripts/test/dream-check.mjs` (CI, both servers) uses the fake OpenAI/Gemini in
`scripts/test/fake-openai.mjs` and the fake R2 in `scripts/test/fake-cloudflare.mjs`.
App tests: `mobile/test/features/dream/`.
