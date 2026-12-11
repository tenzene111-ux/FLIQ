# Shared rules

Every `.ts` file here except `captions.ts` is a copy of the file with the same
name in the website's `src/lib/`, with only the `import` lines changed. While
the website and this API both serve FLIQ, the For You ranking, safety checks
and response shapes must stay identical in both places.

`npm run check:shared` (run in CI) fails if a copy and its original differ.
After changing a rule on the website, copy the file here again:

    node scripts/check-shared.mjs --write

Phase 7 of the rebuild retires the website's API, and these become the only copy.
