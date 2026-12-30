# Moving FLIQ's database to Supabase (Phase 1)

The website keeps running the whole time. The only moment users notice
anything is a few minutes where they can watch and browse but not post,
like or comment, while the final copy runs.

Nothing here deletes the old database. Until you're happy, switching back is
two clicks (see "Undo" at the end).

## 1. Create the Supabase project (10 minutes)

1. Sign up at supabase.com.
2. **New project**. Name: `fliq`. Make a strong database password and save it
   in your password manager. **Region: South Asia (Mumbai)**, the closest to
   Bhutan.
3. Plan: **Pro** ($25/month) for the real site. Free projects pause after a
   week without visitors.

## 2. Collect three addresses

From **Supabase → Connect** (top of the project page), under "Connection string":

- **Transaction pooler** (ends in `:6543/postgres`): this is `SUPABASE_DB_URL`.
- **Session pooler** (ends in `:5432/postgres`): this is `SUPABASE_DIRECT_URL`.

In both, replace `[YOUR-PASSWORD]` with the password from step 1.

From **Vercel → Storage →** your database **→ .env.local tab**, copy the
address whose name ends in `_UNPOOLED` or `_NON_POOLING`: this is
`OLD_DATABASE_URL`.

## 3. Give GitHub the two copy addresses

GitHub → the fliq repository → **Settings → Secrets and variables → Actions →
New repository secret**, twice:

| Name | Value |
| --- | --- |
| `OLD_DATABASE_URL` | the old direct address |
| `SUPABASE_DIRECT_URL` | Supabase's Session pooler address |

## 4. Practice copy (doesn't touch the live site)

GitHub → **Actions → Move database to Supabase → Run workflow**:
action `copy`, **untick** "freeze old", leave "overwrite" unticked.

After about 3 minutes it turns green, and the "Compare every table" step ends
with **Everything matches**. If it's red, send Claude the link to the run.

## 5. The real move (pick a quiet hour, about 15 minutes)

1. Run the workflow again: action `copy`, **tick** "freeze old" and
   **tick** "overwrite". From now on the live site is read-only.
2. When it's green, go to **Vercel → the fliq project → Settings →
   Environment Variables** and add, for Production and Preview:
   - `SUPABASE_DB_URL` = Transaction pooler address
   - `SUPABASE_DIRECT_URL` = Session pooler address
3. **Vercel → Settings → Functions → Function Region: Mumbai (bom1)**, so the
   website runs next to the database.
4. **Deployments → the latest one → ⋯ → Redeploy.** In about 2 minutes the
   site runs on Supabase and accepts changes again.

## 6. Test it

- Log in on the website with your usual account; check your videos, followers
  and coins are there.
- Like a video, post a comment, follow someone.
- Admin → Services: the database region shows `ap-south-1`.

## Undo

Delete `SUPABASE_DB_URL` and `SUPABASE_DIRECT_URL` in Vercel, redeploy, then
run the workflow with action `unfreeze`. The site is back on the old database.
Anything posted while on Supabase stays only in Supabase.

## Afterwards

Keep the old database for two weeks, then delete it in Vercel → Storage.
Every Supabase table has row level security turned on, so Supabase's automatic
web API can't read or change FLIQ's data; the website connects as the table
owner and isn't affected.
