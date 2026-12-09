// End-to-end API checks against a running Fliq server with seeded data
// (`npm run db:seed`). Used by CI on every push; run locally with:
//   BASE_URL=http://localhost:3000 node scripts/api-smoke.mjs
// Exits non-zero on the first failed check.

const BASE = process.env.BASE_URL || "http://localhost:3000";
const PASSWORD = "Password123!";
let failures = 0;

function check(name, ok, detail = "") {
  console.log(`${ok ? "✓" : "✗"} ${name}${!ok && detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
}

async function login(identifier) {
  const res = await fetch(`${BASE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ identifier, password: PASSWORD }),
  });
  if (!res.ok) throw new Error(`login ${identifier} failed: ${res.status}`);
  return res.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
}

async function call(cookie, path, { method, body } = {}) {
  const res = await fetch(`${BASE}${path}`, {
    method: method ?? (body ? "POST" : "GET"),
    headers: { cookie, "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => null) };
}

async function main() {
  const demo = await login("demo@fliq.app");
  const viewer = await login("noah@fliq.app");
  check("login works", Boolean(demo && viewer));

  // Phone app sign-in: token in the response, sent back as a Bearer header.
  const mobile = await fetch(`${BASE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
    body: JSON.stringify({ identifier: "demo@fliq.app", password: PASSWORD }),
  }).then((r) => r.json());
  check("phone app gets a sign-in token", typeof mobile?.token === "string");
  const meRes = await fetch(`${BASE}/api/auth/me`, { headers: { authorization: `Bearer ${mobile?.token}` } });
  const me = await meRes.json().catch(() => null);
  check("phone app token works", me?.user?.email === "demo@fliq.app", `status ${meRes.status}`);
  const webLogin = await fetch(`${BASE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ identifier: "demo@fliq.app", password: PASSWORD }),
  }).then((r) => r.json());
  check("website sign-in never exposes the token", webLogin?.token === undefined);

  // For You: pages never repeat within a session.
  const seen = [];
  for (let i = 0; i < 10; i++) {
    const qs = new URLSearchParams({ tab: "foryou", offset: String(seen.length) });
    if (seen.length) qs.set("exclude", seen.join(","));
    const { status, data } = await call(viewer, `/api/videos/feed?${qs}`);
    if (status !== 200) {
      check("feed loads", false, `status ${status}`);
      break;
    }
    if (!data.videos.length) break;
    seen.push(...data.videos.map((v) => v.id));
  }
  check("feed returns videos", seen.length > 0);
  check("feed pages never repeat", new Set(seen).size === seen.length, `${seen.length - new Set(seen).size} duplicates`);

  // Views update analytics.
  const videoId = seen[0];
  const view = await call(viewer, `/api/videos/${videoId}/view`, { body: { watchSeconds: 5, completed: true } });
  check("view recorded", view.status === 200, `status ${view.status}`);

  // Comments: posting works, spam is blocked.
  const comment = await call(viewer, `/api/videos/${videoId}/comments`, { body: { text: `smoke test ${Date.now()}` } });
  check("comment posts", comment.status === 201 || comment.status === 403, `status ${comment.status}`);
  const spam = await call(viewer, `/api/videos/${videoId}/comments`, { body: { text: "@a @b @c @d @e @f @g buy now" } });
  check("mention spam blocked", spam.status === 422 || spam.status === 403, `status ${spam.status}`);

  // Reports are de-duplicated.
  const r1 = await call(viewer, "/api/reports", { body: { targetType: "video", targetId: videoId, reason: "spam" } });
  const r2 = await call(viewer, "/api/reports", { body: { targetType: "video", targetId: videoId, reason: "spam" } });
  check("report accepted", r1.status === 200, `status ${r1.status}`);
  check("duplicate report ignored", r2.data?.duplicate === true);

  // LIVE: chat goes through the shared store and is visible to the host.
  const live = await call(demo, "/api/live", { body: { title: "CI smoke live", category: "Chat" } });
  check("live starts", live.status === 201 || live.status === 200, `status ${live.status}`);
  const liveId = live.data?.stream?.id;
  if (liveId) {
    const msg = await call(viewer, `/api/live/${liveId}/chat`, { body: { type: "chat", text: "hi from CI" } });
    check("live chat posts", msg.status === 201, `status ${msg.status}`);
    const events = await call(demo, `/api/live/${liveId}/chat`);
    check("host sees live chat", events.data?.events?.some((e) => e.text === "hi from CI"));
    const end = await call(demo, `/api/live/${liveId}/end`, { body: {} });
    check("live ends with summary", end.status === 200 && Boolean(end.data?.summary), `status ${end.status}`);
  }

  // Creator money endpoints respond.
  const money = await call(demo, "/api/creator/monetization");
  check("monetization loads", money.status === 200 && Array.isArray(money.data?.eligibility?.checks), `status ${money.status}`);

  // Admin pages' APIs.
  const services = await call(demo, "/api/admin/services");
  check("admin services loads", services.status === 200 && services.data?.services?.length > 0, `status ${services.status}`);
  const reports = await call(demo, "/api/admin/reports?status=pending");
  check("admin reports loads", reports.status === 200, `status ${reports.status}`);
  const health = await call(demo, "/api/admin/health");
  check("admin health loads", health.status === 200, `status ${health.status}`);

  console.log(failures ? `\n${failures} check(s) failed` : "\nAll checks passed");
  process.exit(failures ? 1 : 0);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
