# FLIQ FUTURE: time capsules

People seal notes, photos, videos and audio for a date up to 25 years ahead.

- **Who sees what.** Until the date, each person sees only what they added
  themselves; nobody (the maker included) sees the rest. Recipients see the
  capsule when it opens; contributors can also add to it until then. The
  audience (only me, chosen people, followers, everyone) decides who else
  can see it.
- **Encryption.** Notes and file addresses are stored encrypted with
  AES-256-GCM (`CapsuleItem.bodyEnc`). The key is `CAPSULE_ENCRYPTION_KEY`
  (32 random bytes, base64) when set on the website, otherwise one derived
  from `JWT_SECRET`. Setting `CAPSULE_ENCRYPTION_KEY` later makes existing
  capsules unreadable, so set it before people start using capsules, and
  never change either value afterwards. Files themselves sit in R2 under
  random, unlisted addresses that are only handed out once a capsule opens.
- **Opening and delivery.** The AWS API checks every 30 seconds
  (`releaseDueCapsules` in `src/lib/capsules.ts`). When a capsule opens, the
  owner and every invited person get a notification (and a push), and the
  capsule arrives in the chat between them when their message settings
  allow it. A delivery that fails is retried on later runs; after 5 tries
  the owner is told. Someone who has blocked the owner isn't sent it.
- **Changing and cancelling.** Until the date, the owner can change the date,
  the audience and the people, or cancel it (its people are told).
  Invited people can leave.
- **Account deletion.** A deleted account's capsules go with it; sealed ones
  count as cancelled and their people are told. A deleted contributor's
  additions are removed.

Checks: `scripts/test/capsules-check.mjs` (run by CI against the website
and the API).

## Which server answers

The request handlers live in `src/lib/capsule-handlers.ts` and are copied to
the AWS API (`backend/src/core/`, kept identical by `check:shared`). The AWS
API answers `/api/capsules…` itself once it has the R2 settings, because
items are checked against and deleted from R2. Add these in GitHub →
Settings → Secrets and variables → Actions, then re-run "Deploy API to AWS":

- secrets `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`
- variables `R2_BUCKET`, `R2_PUBLIC_URL`
- secret `CAPSULE_ENCRYPTION_KEY` only if Vercel has one (it must match)

Until then the API passes these requests on to the website, as before.
Opening due capsules always runs on the API's 30-second timer.
