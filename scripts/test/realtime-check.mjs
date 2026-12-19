// Checks Phase 5 live updates end to end against a running website (and
// optionally the API), using scripts/test/fake-supabase-auth.mjs.
//
// Real Supabase has a `realtime` schema whose realtime.send() delivers a
// broadcast; plain Postgres (CI, local) doesn't, so this script installs a
// stand-in that records each call in realtime.log. It then signs in, does
// things that should reach someone live, and checks what was sent to whom.
//   WEBSITE=http://localhost:3000 API=http://localhost:4000 DATABASE_URL=... \
//   node scripts/test/realtime-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const API = process.env.API || "";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => null);
const post = (url, body, headers = {}) =>
  fetch(url, { method: "POST", headers: { "content-type": "application/json", ...headers }, body: JSON.stringify(body ?? {}) });

await db.$executeRawUnsafe(`CREATE SCHEMA IF NOT EXISTS realtime`);
await db.$executeRawUnsafe(
  `CREATE TABLE IF NOT EXISTS realtime.log (at timestamptz DEFAULT now(), payload jsonb, event text, topic text, private boolean)`,
);
await db.$executeRawUnsafe(
  `CREATE OR REPLACE FUNCTION realtime.send(payload jsonb, event text, topic text, private boolean DEFAULT true)
   RETURNS void LANGUAGE sql AS $$ INSERT INTO realtime.log (payload, event, topic, private) VALUES (payload, event, topic, private) $$`,
);
const sent = async (topic, event) =>
  db.$queryRawUnsafe(`SELECT payload, private FROM realtime.log WHERE topic = $1 AND event = $2 ORDER BY at DESC`, topic, event);

// Phone sign-in (bearer) for the sender, website sign-in (cookie) for the receiver.
const demo = await json(
  await post(`${WEBSITE}/api/auth/login`, { identifier: "demo@fliq.app", password: "Password123!" }, { "x-fliq-client": "mobile" }),
);
const bearer = { authorization: `Bearer ${demo?.token}` };
const webLogin = await post(`${WEBSITE}/api/auth/login`, { identifier: "jessica@fliq.app", password: "Password123!" });
const cookie = webLogin.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
check(webLogin.ok && cookie.length > 0, "website sign-in works");

const jessica = await db.user.findUnique({ where: { email: "jessica@fliq.app" }, select: { id: true, authUserId: true, username: true } });
const demoUser = await db.user.findUnique({ where: { email: "demo@fliq.app" }, select: { id: true, authUserId: true } });
check(Boolean(jessica?.authUserId && demoUser?.authUserId), "both accounts are linked to Supabase");
const jessicaTopic = `user:${jessica?.authUserId}`;
const demoTopic = `user:${demoUser?.authUserId}`;

// Website: gets a Supabase token for its own channel, kept renewable by cookie.
const first = await fetch(`${WEBSITE}/api/realtime/session`, { headers: { cookie } });
const firstBody = await json(first);
check(firstBody?.enabled === true && firstBody.topic === jessicaTopic, "website gets the person's own private channel");
check(Boolean(firstBody?.url && firstBody?.key?.startsWith("sb_publishable")), "it also gets the Realtime address and public key");
check(Boolean(firstBody?.accessToken), "it gets an access token without asking for the password again");
const rt = first.headers.getSetCookie().find((c) => c.startsWith("fliq_rt="));
check(Boolean(rt) && /httponly/i.test(rt), "the renewal token stays in an httpOnly cookie");
const second = await json(
  await fetch(`${WEBSITE}/api/realtime/session`, { headers: { cookie: `${cookie}; ${rt?.split(";")[0]}` } }),
);
check(Boolean(second?.accessToken) && second.topic === jessicaTopic, "the next visit renews from the cookie");

// Someone else's renewal cookie must never open this person's channel.
const demoWeb = await post(`${WEBSITE}/api/auth/login`, { identifier: "demo@fliq.app", password: "Password123!" });
const demoCookie = demoWeb.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
const crossed = await json(
  await fetch(`${WEBSITE}/api/realtime/session`, { headers: { cookie: `${demoCookie}; ${rt?.split(";")[0]}` } }),
);
check(crossed?.topic === demoTopic, "a leftover cookie from another person is ignored");

const phone = await json(await fetch(`${WEBSITE}/api/realtime/session?token=none`, { headers: bearer }));
check(phone?.topic === demoTopic && !phone.accessToken, "the phone app gets its channel and uses its own session");
const anon = await fetch(`${WEBSITE}/api/realtime/session`);
check(anon.status === 401, "signed-out visitors get nothing");

// A direct message reaches both members' channels, with no message text.
const convo = await json(await post(`${WEBSITE}/api/conversations/with/${jessica?.username}`, {}, bearer));
await db.conversationParticipant.updateMany({ where: { conversationId: convo?.conversationId }, data: { isRequest: false } });
const msg = await post(`${WEBSITE}/api/conversations/${convo?.conversationId}/messages`, { text: `live hello ${Date.now()}` }, bearer);
check(msg.ok, "a message can be sent");
const toJessica = await sent(jessicaTopic, "message");
check(Boolean(convo?.conversationId) && toJessica[0]?.payload?.conversationId === convo?.conversationId, "the receiver gets a live 'message' signal");
check(toJessica[0]?.private === true, "the signal goes out on a private channel");
check(!JSON.stringify(toJessica[0]?.payload ?? {}).includes("live hello"), "the signal doesn't carry the message text");
check((await sent(demoTopic, "message")).length > 0, "the sender's other devices hear about it too");

// Reading the conversation tells the other side ("Seen").
await post(`${WEBSITE}/api/conversations/${convo?.conversationId}/read`, {}, { cookie });
const seen = await sent(demoTopic, "read");
check(Boolean(convo?.conversationId) && seen[0]?.payload?.conversationId === convo?.conversationId, "reading a conversation sends a live 'read' signal");

// A notification written by the API on AWS (it owns follows) is signalled too.
for (const [name, base] of [["website", WEBSITE], ...(API ? [["API", API]] : [])]) {
  const before = (await sent(jessicaTopic, "notification")).length;
  await fetch(`${base}/api/users/${jessica?.username}/follow`, { method: "DELETE", headers: bearer });
  await post(`${base}/api/users/${jessica?.username}/follow`, {}, bearer);
  const after = await sent(jessicaTopic, "notification");
  check(after.length > before && after[0]?.payload?.type, `a new follower notification (written by the ${name}) is signalled`);
}

const out = await post(`${WEBSITE}/api/auth/logout`, {}, { cookie });
check(/fliq_rt=;/.test(out.headers.getSetCookie().join("\n")), "signing out drops the live-updates cookie");

await db.$disconnect();
if (failed) {
  console.error(`\n${failed} live update check(s) failed`);
  process.exit(1);
}
console.log("\nLive update checks passed");
