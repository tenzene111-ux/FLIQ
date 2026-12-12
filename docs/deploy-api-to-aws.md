# Putting the FLIQ API on AWS (Phase 2)

The FLIQ API (`backend/`) answers the phone app's feed, profile, like,
comment, follow, view and share requests itself, and passes every other
request to the website unchanged. It uses the same Supabase database and the
same sign-in tokens as the website, so nothing changes for users.

It runs in **Mumbai** on Amazon ECS Express Mode: one small server
(0.25 CPU, 0.5 GB) that grows to 4 when busy, behind an HTTPS address AWS
provides. Expected cost: about $30 a month at today's traffic (mostly the
load balancer, about $18, plus the server, about $10).

After the setup below, every API change merged into `main` deploys itself.

## 1. One-time AWS setup (10 minutes)

1. Sign in to the AWS console. Top right, switch the region to
   **Asia Pacific (Mumbai) ap-south-1**.
2. Download [infra/aws-setup.yml](../infra/aws-setup.yml) (on GitHub: open
   it, then the **Download raw file** button).
3. Search for **CloudFormation** → **Create stack** → **With new resources**.
4. Choose **Upload a template file**, pick `aws-setup.yml`, **Next**.
5. Stack name: `fliq-api-setup`. Leave the rest as is. **Next**, **Next**.
6. Tick **I acknowledge that AWS CloudFormation might create IAM resources
   with custom names**, then **Submit**.
7. Wait about 2 minutes for **CREATE_COMPLETE**. Open the **Outputs** tab and
   copy the **AccountId** number.

This creates an image store for the API, the two roles ECS needs, and a
deploy role that only GitHub Actions on this repository's `main` branch can
use. No AWS passwords or keys are stored anywhere.

## 2. Settings in GitHub

GitHub → the repository → **Settings → Secrets and variables → Actions**.

**Variables** tab → **New repository variable**:

| Name | Value |
| --- | --- |
| `AWS_ACCOUNT_ID` | the AccountId number from step 1 |

**Secrets** tab → **New repository secret**:

| Name | Value |
| --- | --- |
| `API_DATABASE_URL` | the same value as `SUPABASE_DB_URL` in Vercel (Supabase Transaction pooler, port 6543) |
| `JWT_SECRET` | the same value as `JWT_SECRET` in Vercel, so the website's sign-ins work on the API |
| `UPSTASH_REDIS_REST_URL` (optional) | the same as Vercel's `UPSTASH_REDIS_REST_URL` or `KV_REST_API_URL` |
| `UPSTASH_REDIS_REST_TOKEN` (optional) | the same as Vercel's `UPSTASH_REDIS_REST_TOKEN` or `KV_REST_API_TOKEN` |
| `OPENAI_API_KEY` (optional) | the same as Vercel's, for comment safety checks |

## 3. First deploy

GitHub → **Actions → Deploy API to AWS → Run workflow**. The first run takes
about 10 minutes. When it's green, its summary shows the API's address, like
`https://fliq-api-xxxx.ecs.ap-south-1.on.aws`.

Check it: open `<address>/api/health` in a browser. It should say
`"ok":true`.

If the run stops at "configure-aws-credentials" with *Not authorized to
perform sts:AssumeRoleWithWebIdentity*, the stack's repository name or ids
don't match what GitHub sends. Since 15 Jul 2026 GitHub identifies new
repositories as `repo:OWNER@OWNER_ID/NAME@REPO_ID:…`; the template accepts
both forms. Check the stack's parameters: `GitHubRepository` must match the
repository's exact capitals, and `GitHubOwnerId` / `GitHubRepositoryId` must be
the `owner.id` and `id` shown at `https://api.github.com/repos/OWNER/NAME`.

## Switching back

The phone app uses the API on AWS by default (its address is in
`mobile/lib/core/config/app_config.dart`). Building it with
`--dart-define=FLIQ_API_URL=` (empty) makes it talk to the website directly
again. To stop the API (and its
cost): AWS → ECS → the `fliq-api` service → **Delete**.
