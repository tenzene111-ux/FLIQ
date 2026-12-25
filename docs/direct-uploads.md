# Direct uploads to Cloudflare (Phase 4)

Today every upload goes through the website, and Vercel caps a request at
about 4.5 MB, so most real videos fail. With direct uploads the file goes
straight from the phone or browser to Cloudflare:

- **Videos → Cloudflare Stream.** The app asks the server for a one-time
  upload link (`POST /api/uploads/direct {kind:"video"}`), sends the file
  there (up to 200 MB, 10 minutes), then creates the post with
  `POST /api/videos` and `streamUid`. The post waits as **processing** and goes
  live by itself as soon as Stream has encoded it (the Stream webhook, or the
  uploader's checks at `GET /api/uploads/video/<uid>`, finish it). Its
  @mentions, original sound and safety check run at that moment.
- **Photos → Cloudflare R2.** The server signs one PUT link per photo
  (`POST /api/uploads/direct {kind:"image"}`), the app uploads, then creates the
  post with `photoUrls`. Only links into the uploader's own folder are accepted.

Each part switches on by itself when its settings are present. Until then
uploads work exactly as before. The website's post page uses direct uploads
automatically (small videos that ask for captions still use the old path,
because captions are made from the file on the server).

## Videos: Cloudflare Stream

Already described in Admin → Services → Cloudflare Stream:
`CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_STREAM_TOKEN` (Stream: Edit),
and `NEXT_PUBLIC_APP_URL`. Then press **Check it works** on Admin → Services →
Cloudflare Stream: it connects Stream's "video is ready" webhook to
`/api/webhooks/stream` (so posts go live the moment encoding ends, even if the
uploader has closed the page) and publishes any posts still waiting. Pressing it
again is harmless and is also the way to unstick posts.

Without `CLOUDFLARE_STREAM_WEBHOOK_SECRET` the webhook trusts nothing in the
call: it re-reads the video's state from Stream with our own key. Adding the
secret (printed by `npx tsx scripts/stream-setup.ts webhook`) makes it accept
only signed calls.

## Photos: Cloudflare R2

1. Cloudflare dashboard → **R2** → **Create bucket**, e.g. `fliq-media`,
   location hint Asia-Pacific → `R2_BUCKET`.
2. Bucket → **Settings → Public access** → allow the `r2.dev` address (or
   connect your own domain) → `R2_PUBLIC_URL` (e.g. `https://pub-xxxx.r2.dev`).
3. Bucket → **Settings → CORS policy** → add:

   ```json
   [{ "AllowedOrigins": ["https://fliqapp.app", "https://fliq-beta.vercel.app"], "AllowedMethods": ["PUT", "GET"],
      "AllowedHeaders": ["Content-Type"], "ExposeHeaders": ["ETag"], "MaxAgeSeconds": 3600 }]
   ```

   `GET` lets the website read gift animations (Lottie files and transparent
   gift videos) from the bucket.

4. R2 → **Manage API tokens** → **Create API token** → Object Read & Write,
   this bucket only → `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`.
5. Add those four in Vercel (Production and Preview) and redeploy. Optional:
   `STORAGE_PROVIDER=r2` stores avatars and other server-side uploads there too.

Admin → Services → Direct photo uploads → **Test** makes a real upload.

## Tests

`scripts/test/fake-cloudflare.mjs` stands in for Stream and R2;
`scripts/test/direct-upload-check.mjs` runs the whole flow (CI does both).
