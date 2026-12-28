// Checks Family Pairing against a running website or API.
//   WEBSITE=http://localhost:3000 node scripts/test/family-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
// A new address each time, so sign-ups don't hit the limit per address.
let calls = 0;
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: {
      "x-forwarded-for": `family-${Date.now()}-${calls++}`,
      "x-fliq-client": "mobile",
      ...(who ? { authorization: `Bearer ${who.token}` } : {}),
      ...(body ? { "content-type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
};
const mark = Date.now().toString(36);
const signUp = async (role) => {
  const username = `${role}${mark}`;
  const { status, data } = await call(null, "POST", "/auth/signup", { email: `${username}@example.com`, password: "Password123!", username, displayName: role });
  if (!data.token) throw new Error(`Couldn't sign up (${status})`);
  return { token: data.token, id: data.user.id, username };
};
const people = await Promise.all(["parent", "teen", "friend", "other"].map(signUp));
const [parent, teen, friend, other] = people;
const day = new Date().toISOString().slice(0, 10);

try {
  const teenPath = `/family/teens/${teen.username}`;
  const rules = (body) => call(parent, "PATCH", teenPath, body);
  const pair = async () => call(teen, "POST", "/family/join", { code: (await call(parent, "POST", "/family/code")).data.code });
  const chatWith = async (from, to) => call(from, "POST", `/conversations/with/${to.username}`);
  const say = (from, chat, text) => call(from, "POST", `/conversations/${chat}/messages`, { text });

  // Pairing
  check((await call(null, "GET", "/family")).status === 401, "signed out: nothing");
  const { code } = (await call(parent, "POST", "/family/code")).data;
  check(/^[A-Z2-9]{8}$/.test(code), "the parent gets a code");
  check((await call(teen, "GET", `/family/code/${code.toLowerCase()}`)).data.parent?.username === parent.username, "the teen sees whose it is first");
  check((await call(parent, "POST", "/family/join", { code })).status === 404, "you can't pair with yourself");
  check((await call(teen, "POST", "/family/join", { code: "AAAAAAAA" })).status === 404, "a wrong code is refused");
  const both = await Promise.all([teen, other].map((p) => call(p, "POST", "/family/join", { code })));
  check(both.filter((r) => r.status === 200).length === 1, "two people using one code: only one is paired");
  if (both[1].status === 200) {
    await call(parent, "DELETE", `/family/teens/${other.username}`);
    await pair();
  }
  const seen = (await call(parent, "GET", "/family")).data;
  check(seen.teens.length === 1 && seen.teens[0].user.username === teen.username, "the parent sees the teen");
  check((await call(teen, "GET", "/family")).data.parent?.user.username === parent.username, "the teen sees the parent");
  check((await call(teen, "POST", "/family/code")).status === 409, "a paired teen can't be a parent");
  check((await call(other, "PATCH", teenPath, { searchOff: true })).status === 404 && (await call(teen, "PATCH", teenPath, { searchOff: true })).status === 404, "only the parent changes the rules");

  // Search, words, private account
  check((await call(teen, "GET", "/search?q=a")).status === 200, "search works at first");
  await rules({ searchOff: true });
  check((await call(teen, "GET", "/search?q=a")).status === 403 && (await call(friend, "GET", "/search?q=a")).status === 200, "search off for the teen only");
  const word = (await call(teen, "GET", "/videos/feed")).data.videos.find((v) => v.hashtags.length)?.hashtags[0];
  await rules({ words: [word] });
  const feed = (await call(teen, "GET", "/videos/feed")).data.videos;
  check(word && !feed.some((v) => v.hashtags.includes(word)), "posts with a blocked word leave the feed");
  await rules({ privateOnly: true });
  check((await db.user.findUnique({ where: { id: teen.id } })).isPrivate, "the account becomes private");
  check((await call(teen, "PATCH", "/settings", { privateAccount: false })).status === 403, "and the teen can't make it public");
  check((await call(teen, "PATCH", "/settings", { pushLikes: false })).status === 200, "other settings still work");

  // Messages
  const chat = (await chatWith(friend, teen)).data.conversationId;
  const home = (await chatWith(parent, teen)).data.conversationId;
  check((await say(teen, chat, "hello friend")).status < 300, "messages work at first");
  await rules({ messagesFrom: "none" });
  check((await say(teen, chat, "still there?")).status === 403 && (await say(friend, chat, "are you there")).status === 403, "messages off: neither side can write");
  check((await chatWith(other, teen)).status >= 400 && (await chatWith(teen, other)).status >= 400, "and no new chats");
  check((await say(parent, home, "dinner at six")).status < 300 && (await say(teen, home, "coming home")).status < 300, "parent and teen can still write to each other");
  const group = await call(friend, "POST", "/conversations/group", { name: "Us", usernames: [teen.username, other.username, parent.username] });
  const members = await db.conversationParticipant.findMany({ where: { conversationId: group.data.conversationId } });
  check(group.status === 201 && !members.some((m) => m.userId === teen.id), "the teen isn't put in groups");
  await rules({ messagesFrom: "followers" });
  const asked = (await chatWith(other, teen)).data.conversationId;
  const theirs = await db.conversationParticipant.findFirst({ where: { conversationId: asked, userId: teen.id } });
  check(theirs?.isRequest === true, "followers only: a stranger's chat is a request");

  // Time
  check((await rules({ awayFrom: 1260 })).status === 422 && (await rules({ awayFrom: 60, awayTo: 60 })).status === 422, "time away needs a start and a different end");
  const timed = await rules({ dailyMinutes: 60, awayFrom: 1260, awayTo: 420 });
  check(timed.data.rules?.dailyMinutes === 60 && timed.data.rules.awayTo === 420 && timed.data.rules.searchOff === true, "time limits save, other rules stay");
  await Promise.all([30, 30, 45].map((seconds) => call(teen, "POST", "/family/usage", { day, seconds })));
  const used = (await call(parent, "GET", "/family")).data.teens[0].days;
  check(used[0]?.day === day && used[0].seconds === 105, "time adds up, from several phones at once");
  check((await call(teen, "POST", "/family/usage", { day: "2020-01-01", seconds: 30 })).status === 422, "made-up days are refused");
  check((await call(friend, "POST", "/family/usage", { day, seconds: 30 })).status === 404, "nobody else's time is kept");
  check((await call(teen, "POST", "/family/ask")).status === 200 && (await call(teen, "POST", "/family/ask")).status === 429, "the teen can ask for more time, not over and over");
  const more = await call(parent, "POST", `${teenPath}/more`, { minutes: 15 });
  check(Math.abs(Date.parse(more.data.rules?.openUntil) - Date.now() - 900_000) < 10_000, "the parent gives 15 more minutes");
  const told = await db.notification.findMany({ where: { type: "family", recipientId: { in: [parent.id, teen.id] } }, select: { commentText: true } });
  check(told.some((n) => n.commentText?.includes("asking for more time")) && told.some((n) => n.commentText?.includes("15 more minutes")), "each hears about it");

  // Leaving
  const left = (await call(teen, "POST", "/family/leave")).data.parent;
  check(Math.abs(Date.parse(left.rules.endsAt) - Date.now() - 48 * 3600_000) < 10_000, "a teen who leaves keeps the rules for 48 hours");
  check((await call(teen, "GET", "/search?q=a")).status === 403, "they still count until then");
  const first = left.rules.endsAt;
  check((await call(teen, "POST", "/family/leave")).data.parent.rules.endsAt === first, "leaving twice doesn't change the time");
  check((await call(teen, "DELETE", "/family/leave")).data.parent.rules.endsAt === null, "the teen can stay after all");
  await call(teen, "POST", "/family/leave");
  await db.familyLink.update({ where: { teenId: teen.id }, data: { endsAt: new Date(Date.now() - 1000) } });
  check((await call(teen, "GET", "/family")).data.parent === null && (await call(teen, "GET", "/search?q=a")).status === 200, "after that the rules are gone");
  check((await pair()).status === 200 && (await call(teen, "GET", "/search?q=a")).status === 200, "pairing again starts with no rules");
  await call(parent, "DELETE", teenPath);
  check((await call(teen, "GET", "/family")).data.parent === null, "the parent can end it straight away");
} finally {
  const mine = { participants: { some: { userId: { in: people.map((p) => p.id) } } } };
  await db.conversation.deleteMany({ where: mine });
  await db.user.deleteMany({ where: { id: { in: people.map((p) => p.id) } } });
}

await db.$disconnect();
console.log(failed ? `\n${failed} failed` : "\nAll good");
process.exit(failed ? 1 : 0);
