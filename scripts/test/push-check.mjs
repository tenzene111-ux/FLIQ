// Checks Phase 5 push notifications against a running website, using
// scripts/test/fake-fcm.mjs as Firebase. Also installs a stand-in for
// Supabase's pg_net (net.http_post logs its calls) to check the triggers.
//   WEBSITE=http://localhost:3000 FCM=http://localhost:54323 node scripts/test/push-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const FCM = process.env.FCM || "http://localhost:54323";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// The website allows 20 sign-ins a minute, and the earlier checks in CI use
// some of them, so wait and try again when sign-in is busy.
async function signIn(identifier) {
  for (let attempt = 0; attempt < 12; attempt++) {
    const res = await fetch(`${WEBSITE}/api/auth/login`, {
      method: "POST",
      headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
      body: JSON.stringify({ identifier, password: "Password123!" }),
    });
    if (res.status === 429) {
      await new Promise((r) => setTimeout(r, 10_000));
      continue;
    }
    const data = await json(res);
    if (!data.token) throw new Error(`Couldn't sign in as ${identifier} (${res.status})`);
    return { auth: { authorization: `Bearer ${data.token}` }, user: data.user };
  }
  throw new Error(`Sign-in stayed busy for ${identifier}`);
}
const demo = await signIn("demo@fliq.app");
const ava = await signIn("ava@fliq.app");
const call = (method, path, body, who = demo) =>
  fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...who.auth, ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });

// Stand-in for pg_net, so the database triggers can be watched.
await db.$executeRawUnsafe(`CREATE SCHEMA IF NOT EXISTS net`);
await db.$executeRawUnsafe(`CREATE TABLE IF NOT EXISTS net.log (url TEXT, body JSONB, headers JSONB, at TIMESTAMPTZ DEFAULT now())`);
await db.$executeRawUnsafe(`
  CREATE OR REPLACE FUNCTION net.http_post(url TEXT, body JSONB DEFAULT '{}', params JSONB DEFAULT '{}', headers JSONB DEFAULT '{}', timeout_milliseconds INT DEFAULT 5000)
  RETURNS BIGINT LANGUAGE plpgsql AS $$ BEGIN INSERT INTO net.log (url, body, headers) VALUES (url, body, headers); RETURN 1; END; $$`);
await db.$executeRawUnsafe(`DELETE FROM net.log`);

// Phones register.
const token = `tok-demo-${Date.now()}-abcdefghijklmnopqrstuvwxyz`;
check((await call("POST", "/push/devices", { token, platform: "android" })).ok, "a phone registers its push token");
check((await call("POST", "/push/devices", { token: "short", platform: "android" })).status === 422, "a bad token is refused");
await call("POST", "/push/devices", { token: `gone-${token}`, platform: "ios" });
check((await db.pushDevice.count({ where: { userId: demo.user.id } })) === 2, "both of demo's phones are saved");

// Admin → Services → Push notifications → Check it works.
const tested = await json(await call("POST", "/admin/services/test", { id: "push" }));
check(tested.ok === true, `the admin check connects pushes (${tested.message})`);
const hook = await db.pushHook.findUnique({ where: { id: "default" } });
check(hook?.url === `${WEBSITE}/api/push/hook`, "the database knows where to send push calls");

const hookCall = (body, secret = hook?.secret) =>
  fetch(`${WEBSITE}/api/push/hook`, {
    method: "POST",
    headers: { "content-type": "application/json", ...(secret ? { "x-fliq-push-secret": secret } : {}) },
    body: JSON.stringify(body),
  });
check((await hookCall({ kind: "message", id: "x" }, "wrong")).status === 401, "a push call without the secret is refused");

// Ava messages demo: the trigger asks for a push, the website sends it.
const conv = await json(await call("POST", `/conversations/with/${demo.user.username}`, null, ava));
const text = `Push test ${Date.now()}`;
const sentMsg = await json(await call("POST", `/conversations/${conv.conversationId}/messages`, { text }, ava));
const messageId = sentMsg.message?.id;
check(Boolean(messageId), "Ava sends demo a message");
await sleep(200);
const logged = await db.$queryRawUnsafe(`SELECT url, body, headers FROM net.log WHERE body->>'id' = $1`, messageId);
check(logged.length === 1 && logged[0].body.kind === "message", "the database asks the website to push the message");
check(logged[0]?.headers?.["x-fliq-push-secret"] === hook?.secret, "with the shared secret");

const pushed = await json(await hookCall({ kind: "message", id: messageId }));
check(pushed.sent === 1, `the website sends one push (${JSON.stringify(pushed)})`);
const fcm = (await json(await fetch(`${FCM}/_test/sent`))).sent;
const last = fcm[fcm.length - 1];
check(last?.token === token && last?.notification?.body === text, "the push shows the message to demo's phone");
check(last?.data?.conversationId === conv.conversationId, "tapping it can open the chat");
check(last?.notification?.title === ava.user.displayName, "titled with the sender's name");
check((await db.pushDevice.count({ where: { token: `gone-${token}` } })) === 0, "a phone Firebase no longer knows is forgotten");

// Ava's own phone isn't pushed for her own message; no phone → no call.
const before = (await db.$queryRawUnsafe(`SELECT count(*)::int AS n FROM net.log`))[0].n;
await call("POST", `/conversations/${conv.conversationId}/messages`, { text: `Reply ${Date.now()}` }, demo);
await sleep(200);
const after = (await db.$queryRawUnsafe(`SELECT count(*)::int AS n FROM net.log`))[0].n;
check(after === before, "no push call when nobody concerned has a phone registered");

// A follow notification.
await call("DELETE", `/users/${demo.user.username}/follow`, null, ava);
await call("POST", `/users/${demo.user.username}/follow`, null, ava);
const note = await db.notification.findFirst({ where: { recipientId: demo.user.id, actorId: ava.user.id, type: "follow" }, orderBy: { createdAt: "desc" } });
if (note) {
  const r = await json(await hookCall({ kind: "notification", id: note.id }));
  const n = (await json(await fetch(`${FCM}/_test/sent`))).sent.at(-1);
  check(r.sent === 1 && n?.notification?.body === `${ava.user.displayName} started following you.`, "a new follower is pushed");
} else {
  check(false, "following creates a notification");
}

// Signing out removes the phone.
check((await call("DELETE", "/push/devices", { token })).ok, "signing out removes the phone");
check((await db.pushDevice.count({ where: { token } })) === 0, "and it's gone from the list");

await db.$executeRawUnsafe(`DROP SCHEMA net CASCADE`);
await db.$disconnect();
console.log(failed ? `\n${failed} push check(s) failed` : "\nAll push checks passed");
process.exit(failed ? 1 : 0);
