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
