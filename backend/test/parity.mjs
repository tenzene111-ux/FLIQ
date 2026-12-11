// Side-by-side check: every route this API answers itself must give the same
// answer as the website. Needs both running on the same database with the
// website's demo data (`npm run db:seed` at the repository root):
//   WEBSITE=http://localhost:3000 API=http://localhost:4000 node test/parity.mjs
const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const API = process.env.API || "http://localhost:4000";
const PASSWORD = "Password123!";
let failures = 0;

function check(name, ok, detail = "") {
  console.log(`${ok ? "✓" : "✗"} ${name}${!ok && detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
}

async function token(identifier) {
  const res = await fetch(`${API}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
    body: JSON.stringify({ identifier, password: PASSWORD }),
  });
  const data = await res.json();
  if (!data.token) throw new Error(`sign-in for ${identifier} failed: ${res.status}`);
  return data.token;
}

async function call(base, tok, path, { method = "GET", body } = {}) {
  const res = await fetch(`${base}${path}`, {
    method,
    headers: { "content-type": "application/json", "x-fliq-client": "mobile", ...(tok ? { authorization: `Bearer ${tok}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, servedBy: res.headers.get("x-served-by"), data: await res.json().catch(() => null) };
}

// Fields that legitimately differ between two calls a moment apart.
function normalize(value) {
  return JSON.parse(JSON.stringify(value ?? null), (k, v) => (k === "lastSeenAt" ? undefined : v));
}

async function same(name, tok, path) {
  const [w, a] = await Promise.all([call(WEBSITE, tok, path), call(API, tok, path)]);
  const sameBody = JSON.stringify(normalize(w.data)) === JSON.stringify(normalize(a.data));
  check(`${name}: served by the API`, a.servedBy === "fliq-api", `served by ${a.servedBy ?? "the website (passed through)"}`);
  check(`${name}: same answer as the website`, w.status === a.status && sameBody, `website ${w.status}, API ${a.status}`);
  return a.data;
}

async function main() {
  const demo = await token("demo@fliq.app");
  const noah = await token("noah@fliq.app");
  const me = (await call(WEBSITE, noah, "/api/auth/me")).data?.user?.username;
  check("test account signs in", Boolean(me));

  const health = await call(API, null, "/api/health");
  check("health check says ok", health.status === 200 && health.data?.ok === true);
  const passed = await call(API, null, "/api/sounds");
  check("other routes pass through to the website", passed.status === 200 && passed.servedBy !== "fliq-api", `status ${passed.status}`);
  const fixed = await call(API, demo, "/api/users/me");
  check("/api/users/me stays on the website", fixed.servedBy !== "fliq-api" && fixed.status < 500, `status ${fixed.status}`);

  await same("signed-in user", demo, "/api/auth/me");
  await same("signed-out user", null, "/api/auth/me");
  const feed = await same("For You feed", noah, "/api/videos/feed");
  await same("For You feed, signed out", null, "/api/videos/feed");
  await same("For You feed, page 2", noah, "/api/videos/feed?offset=6");
  await same("Following feed", noah, "/api/videos/feed?tab=following");

  const video = feed?.videos?.find((v) => v.user.username !== me);
  check("feed has a video to test with", Boolean(video));
  if (!video) return;
  const author = video.user.username;

  await same("profile", noah, `/api/users/${author}`);
  await same("profile, signed out", null, `/api/users/${author}`);
  await same("profile videos", noah, `/api/users/${author}/videos`);
  await same("own liked videos", noah, `/api/users/${me}/videos?tab=liked`);
  const privateList = await call(API, noah, `/api/users/${author}/videos?tab=liked`);
  check("someone else's liked list is private", privateList.status === 403 && privateList.data?.error === "This list is private");
  const missing = await call(API, noah, "/api/users/nobody_by_this_name/videos");
  check("unknown user gives the website's 404", missing.status === 404 && missing.data?.error === "User not found");
  await same("comments", noah, `/api/videos/${video.id}/comments`);

  // Likes: made through the API, seen by the website, undone, seen again.
  const liked = await call(API, noah, `/api/videos/${video.id}/like`, { method: "POST" });
  check("like", liked.status === 200 && liked.data?.liked === true && liked.servedBy === "fliq-api");
  const afterLike = await call(WEBSITE, noah, `/api/users/${me}/videos?tab=liked`);
  check("website sees the like", afterLike.data?.videos?.some((v) => v.id === video.id));
  await same("own liked videos after a like", noah, `/api/users/${me}/videos?tab=liked`);
  const unliked = await call(API, noah, `/api/videos/${video.id}/like`, { method: "DELETE" });
  check("unlike", unliked.status === 200 && unliked.data?.liked === false);
  const signedOutLike = await call(API, null, `/api/videos/${video.id}/like`, { method: "POST" });
  check("liking needs sign-in (401 like the website)", signedOutLike.status === 401 && signedOutLike.data?.error === "Not authenticated");

  // Follows.
  const wasFollowing = (await call(API, noah, `/api/users/${author}`)).data?.followStatus;
  const followed = await call(API, noah, `/api/users/${author}/follow`, { method: "POST" });
  check("follow", followed.status === 200 && ["accepted", "pending"].includes(followed.data?.status));
  await same("profile after follow", noah, `/api/users/${author}`);
  const unfollowed = await call(API, noah, `/api/users/${author}/follow`, { method: "DELETE" });
  check("unfollow", unfollowed.status === 200 && unfollowed.data?.status === "none");
  if (wasFollowing === "accepted") await call(API, noah, `/api/users/${author}/follow`, { method: "POST" });
  const self = await call(API, noah, `/api/users/${me}/follow`, { method: "POST" });
  check("can't follow yourself", self.status === 400 && self.data?.error === "You can't follow yourself");

  // Views, shares, comments.
  const view = await call(API, noah, `/api/videos/${video.id}/view`, { method: "POST", body: { watchSeconds: 4, completed: true } });
  check("view counted", view.status === 200 && view.data?.ok === true);
  const share = await call(API, noah, `/api/videos/${video.id}/share`, { method: "POST", body: { target: "external" } });
  check("share recorded", share.status === 200 && share.data?.link === `/video/${video.id}`);
  const text = `parity check ${Date.now()}`;
  const posted = await call(API, noah, `/api/videos/${video.id}/comments`, { method: "POST", body: { text } });
  check("comment posted", posted.status === 201 && posted.data?.comment?.text === text);
  const seen = await call(WEBSITE, noah, `/api/videos/${video.id}/comments`);
  check("website shows the new comment", seen.data?.comments?.some((c) => c.text === text));
  const empty = await call(API, noah, `/api/videos/${video.id}/comments`, { method: "POST", body: { text: "" } });
  check("empty comment rejected like the website", empty.status === 422 && empty.data?.error === "Write something first");
  const spam = await call(API, noah, `/api/videos/${video.id}/comments`, { method: "POST", body: { text: "@a @b @c @d @e @f @g buy now" } });
  check("spam blocked like the website", spam.status === 422);
  await same("comments after posting", noah, `/api/videos/${video.id}/comments`);
}

main()
  .catch((err) => {
    console.error(err);
    failures++;
  })
  .finally(() => {
    console.log(failures ? `\n${failures} check(s) failed` : "\nAll parity checks passed");
    process.exit(failures ? 1 : 0);
  });
