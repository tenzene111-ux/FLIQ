# FLIQ API

NestJS + TypeScript. The phone app's server, moving FLIQ off the website's
built-in API one phase at a time (see the rebuild plan).

- **Answers itself:** the routes listed in `src/proxy/owned-routes.ts`
  (health, signed-in user, feeds, profiles, likes, comments, follows,
  views, shares).
- **Passes on to the website** (`WEBSITE_URL`): every other `/api` route,
  unchanged, including sign-in.
- **Database:** the website's Supabase Postgres, through Prisma, using the
  website's schema (`../prisma/schema.prisma`). The website owns migrations.
- **Rules:** `src/core/` holds exact copies of the website's ranking, safety
  and response-shape code; `npm run check:shared` keeps them identical.

## Run it locally

From the repository root, start the website (`npm run dev`) with a seeded
database, then:

```bash
cd backend
npm install
DATABASE_URL=postgresql://... JWT_SECRET=<same as the website> \
WEBSITE_URL=http://localhost:3000 PORT=4000 npm run start:dev
```

## Checks

```bash
npm run typecheck && npm run lint && npm test   # unit tests
npm run check:shared                            # rules match the website
WEBSITE=http://localhost:3000 API=http://localhost:4000 npm run test:parity
```

`test:parity` calls the website and the API with the same requests and
fails if any answer differs. CI runs all of these on every pull request.

## Settings

| Name | What |
| --- | --- |
| `SUPABASE_DB_URL` or `DATABASE_URL` | the database (Supabase Transaction pooler in production) |
| `JWT_SECRET` | the website's sign-in secret |
| `WEBSITE_URL` | where to pass other routes, e.g. `https://fliq-beta.vercel.app` |
| `UPSTASH_REDIS_REST_URL`, `UPSTASH_REDIS_REST_TOKEN` | shared rate limits and online status (optional) |
| `OPENAI_API_KEY` | comment safety checks (optional) |
| `CORS_ORIGINS` | comma-separated web origins allowed to call it (optional) |
| `PORT` | default 4000; 8080 in the container |

Deploying: `docs/deploy-api-to-aws.md`.
