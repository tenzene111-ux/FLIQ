# Move sign-in to Supabase Auth (Phase 3)

Every FLIQ account gets a matching Supabase Auth user with the **same
password**, so nobody has to reset anything. The old FLIQ sign-in keeps working
the whole time; Supabase sessions work alongside it. Code:
`src/lib/supabase-auth.ts` (copied to `backend/src/core/`).

What changes once it's switched on:

- Sign-in, sign-up, Google/Apple sign-in, password change and reset also
  create or update the account's Supabase user (`User.authUserId`).
- The phone app gets a Supabase session next to its FLIQ token, sends the
  Supabase access token, and renews it through `/api/auth/refresh` shortly
  before it runs out (the server holds the key). If renewing is refused it
  carries on with the FLIQ token.
- The website and the API on AWS accept a Supabase access token as well as the
  FLIQ token.
- If Supabase is unreachable, sign-in still works with the FLIQ token.

## 1. Get the keys from Supabase

Supabase → your FLIQ project → **Project Settings**:

- **Data API** (or the Connect button): the project URL, like
  `https://abcdefgh.supabase.co` → `SUPABASE_URL`
- **API Keys**: the **publishable** key (`sb_publishable_…`) →
  `SUPABASE_PUBLISHABLE_KEY`, and a **secret** key (`sb_secret_…`) →
  `SUPABASE_SECRET_KEY`. The secret key is a master key: only paste it into
  Vercel and GitHub settings.

Also check **Authentication → Sign In / Providers → Email**: email sign-in on.

## 2. Website (Vercel)

Project → Settings → Environment Variables, for Production (and Preview):
`SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`. Redeploy.

## 3. API on AWS (GitHub)

Settings → Secrets and variables → Actions:

- Variables: `SUPABASE_URL`
- Secrets: `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`

Then Actions → **Deploy API to AWS** → Run workflow.

## 4. Copy the existing accounts

Actions → **Copy accounts to Supabase sign-in** → Run workflow, first with
"Only count" ticked, then again with it unticked. It's safe to run again;
linked accounts are skipped. Its summary shows how many were copied. An
"email taken" line means that address already belongs to another Supabase
user; nothing is changed for those.

## Switching back

Delete the three `SUPABASE_*` settings in Vercel (and `SUPABASE_URL` in
GitHub) and redeploy. Sign-in goes back to FLIQ tokens only; the Supabase
users stay, unused.
