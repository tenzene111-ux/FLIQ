// Checks the host's LIVE settings, pinned and removed comments and moderators
// against a running website or API.
//   WEBSITE=http://localhost:3000 node scripts/test/live-settings-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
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
      await sleep(10_000);
      continue;
    }
    const data = await json(res);
    if (!data.token) throw new Error(`Couldn't sign in as ${identifier} (${res.status})`);
    return { auth: { authorization: `Bearer ${data.token}` }, user: data.user };
  }
  throw new Error(`Sign-in stayed busy for ${identifier}`);
}
const me = await signIn("demo@fliq.app");
const other = await signIn("noah@fliq.app");
// Its own address, so gifts sent by the other checks don't use up the limit of 30 a minute.
const address = `check-${Date.now()}`;
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { "x-forwarded-for": address, ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};


const host = me;
const fan = other;
const helper = await signIn("ava@fliq.app");
await db.liveStream.updateMany({ where: { userId: host.user.id, status: "live" }, data: { status: "ended" } });
await db.blockedUser.deleteMany({ where: { blockerId: host.user.id, blockedId: { in: [fan.user.id, helper.user.id] } } });

const setup = await call(host, "GET", "/live-setup");
check(setup.status === 200 && setup.data.appId === process.env.AGORA_APP_ID, "the app can open the camera before the LIVE");
check((await call(null, "GET", "/live-setup")).status === 401, "signed out can't");

const live = (await call(host, "POST", "/live", { title: "Settings check", category: "Chat", giftsEnabled: true, guestsEnabled: true })).data.stream.id;
const path = `/live/${live}/settings`;
const stage = async (who) => (await call(who, "GET", `/live/${live}/stage`)).data;
const say = (who, text) => call(who, "POST", `/live/${live}/chat`, { type: "chat", text });
const fresh = () => sleep(1700); // servers keep a room's shared parts for a moment

const start = await call(host, "GET", path);
check(start.data.settings?.commentsOn === true && start.data.settings.giftsEnabled === true && start.data.settings.blockedKeywords.length === 0, "the host reads the settings");
check((await call(fan, "GET", path)).status === 403 && (await call(fan, "PATCH", path, { commentsOn: false })).status === 403, "a viewer can't read or change them");
check((await call(null, "PATCH", path, { commentsOn: false })).status === 401, "signed out can't either");
check((await call(host, "PATCH", path, { slowModeSeconds: 9999 })).status === 422, "a silly slow mode is refused");
check((await call(host, "PATCH", "/live/nope/settings", {})).status === 404, "an unknown LIVE is not found");

check((await call(host, "PATCH", path, { commentsOn: false })).data.settings?.commentsOn === false, "the host turns comments off");
let s = await stage(fan);
check(s.commentsOn === false && s.giftsEnabled === true, "the room is told");
check((await say(fan, "hi there")).status === 403 && (await say(host, "still me")).status === 201, "viewers can't comment, the host can");

await call(host, "PATCH", path, { commentsOn: true, blockedKeywords: ["Spoiler", "spoiler", "  ending "] });
const words = (await call(host, "GET", path)).data.settings;
check(words.blockedKeywords.join() === "spoiler,ending" && words.commentsOn, "blocked words are tidied and kept");
check((await say(fan, "a SPOILER here")).status === 422, "a blocked word is refused");
await call(host, "PATCH", path, { slowModeSeconds: 30, blockedKeywords: [] });
check((await say(fan, `first ${Date.now()}`)).status === 201 && (await say(fan, `second ${Date.now()}`)).status === 429, "slow mode makes viewers wait");
await call(host, "PATCH", path, { slowModeSeconds: 0, giftsEnabled: false, guestsEnabled: false });
const gift = (await call(fan, "GET", "/gifts")).data.gifts[0];
check((await call(fan, "POST", `/live/${live}/gifts`, { giftId: gift.id })).status === 403, "no gifts while they're off");
check((await call(fan, "POST", `/live/${live}/guests/request`)).status === 403, "no guests while they're off");

// Moderators, pinned and removed comments.
const comment = (await say(fan, `pin me ${Date.now()}`)).data.event;
check((await stage(helper)).canModerate === false && (await call(helper, "POST", `/live/${live}/pin`, { eventId: comment.id })).status === 403, "a viewer can't pin");
await call(host, "POST", `/live/${live}/moderators`, { username: helper.user.username });
await fresh();
check((await stage(helper)).canModerate === true && (await stage(host)).canModerate === true && (await stage(fan)).canModerate === false, "a moderator is told what they may do");
check((await call(helper, "POST", `/live/${live}/pin`, { eventId: comment.id })).status === 200, "a moderator pins a comment");
await fresh();
s = await stage(fan);
check(s.pinned?.id === comment.id && s.pinned.text === comment.text, "everyone sees the pinned comment");
await call(helper, "DELETE", `/live/${live}/chat/${comment.id}`);
await fresh();
s = await stage(fan);
check(s.pinned === null && s.removed?.includes(comment.id), "removing it takes it down for everyone");

await call(host, "POST", `/live/${live}/end`);
check((await call(host, "PATCH", path, { commentsOn: false })).status === 400, "nothing changes after the LIVE ended");
await db.$disconnect();
console.log(failed ? `\n${failed} failed` : "\nAll passed");
process.exit(failed ? 1 : 0);
