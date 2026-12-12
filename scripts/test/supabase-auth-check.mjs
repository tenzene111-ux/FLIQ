// Checks the Phase 3 Supabase sign-in bridge end to end against a running
// website (and optionally the API), using scripts/test/fake-supabase-auth.mjs.
//   WEBSITE=http://localhost:3000 API=http://localhost:4000 SUPABASE_URL=http://localhost:54321 \
//   node scripts/test/supabase-auth-check.mjs
const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const API = process.env.API || "";
const SUPABASE = process.env.SUPABASE_URL || "http://localhost:54321";
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => null);
const post = (url, body, headers = {}) =>
  fetch(url, { method: "POST", headers: { "content-type": "application/json", ...headers }, body: JSON.stringify(body) });

const login = await json(
  await post(`${WEBSITE}/api/auth/login`, { identifier: "demo@fliq.app", password: "Password123!" }, { "x-fliq-client": "mobile" }),
);
check(Boolean(login?.token), "phone sign-in still returns the FLIQ token");
const access = login?.supabase?.accessToken;
check(Boolean(access && login.supabase.refreshToken), "phone sign-in also returns a Supabase session");

const linked = await (await fetch(`${SUPABASE}/_test/users`)).json();
check(linked.some((u) => u.email === "demo@fliq.app"), "the account now exists in Supabase Auth");

for (const [name, base] of [["website", WEBSITE], ...(API ? [["API", API]] : [])]) {
  const me = await json(await fetch(`${base}/api/auth/me`, { headers: { authorization: `Bearer ${access}` } }));
  check(me?.user?.username === login?.user?.username, `${name} accepts the Supabase token as the same person`);
  const bad = await json(await fetch(`${base}/api/auth/me`, { headers: { authorization: `Bearer ${access}x` } }));
  check(bad?.user === null, `${name} rejects a tampered Supabase token`);
}

const refreshed = await json(await post(`${WEBSITE}/api/auth/refresh`, { refreshToken: login?.supabase?.refreshToken }));
check(Boolean(refreshed?.supabase?.accessToken), "the phone app can renew its Supabase session");
const reused = await post(`${WEBSITE}/api/auth/refresh`, { refreshToken: login?.supabase?.refreshToken });
check(reused.status === 401, "a used refresh token is refused");
if (API) {
  const viaApi = await json(await post(`${API}/api/auth/refresh`, { refreshToken: refreshed?.supabase?.refreshToken }));
  check(Boolean(viaApi?.supabase?.accessToken), "renewing also works through the API");
}

const direct = await post(
  `${SUPABASE}/auth/v1/token?grant_type=password`,
  { email: "demo@fliq.app", password: "Password123!" },
  { apikey: "sb_publishable_test" },
);
check(direct.ok, "the old password works directly with Supabase (hash copied)");

if (failed) {
  console.error(`\n${failed} Supabase sign-in check(s) failed`);
  process.exit(1);
}
console.log("\nSupabase sign-in checks passed");
