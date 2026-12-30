// Checks LIVE goals, the gift ranking and Fan Clubs against a running website
// or API.
//   WEBSITE=http://localhost:3000 node scripts/test/live-fans-check.mjs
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
const fan2 = await signIn("ava@fliq.app");
const people = [host, fan, fan2].map((p) => p.user.id);
const clean = () => db.fanClub.deleteMany({ where: { hostId: { in: people } } });
await clean();
await db.liveStream.updateMany({ where: { userId: host.user.id, status: "live" }, data: { status: "ended" } });
await db.blockedUser.deleteMany({ where: { blockerId: { in: people }, blockedId: { in: people } } });
for (const p of [fan, fan2]) {
  await call(p, "GET", "/wallet");
  await db.userWallet.update({ where: { userId: p.user.id }, data: { balance: 100_000 } });
}

const started = await call(host, "POST", "/live", { title: "Goal check", category: "Chat", giftsEnabled: true });
const live = started.data.stream?.id;
check(started.status === 201, "a LIVE with gifts starts");
const catalog = (await call(fan, "GET", "/gifts")).data.gifts;
const heart = catalog.find((g) => g.id === "heart-me");
check(heart?.coinCost === 1, "Heart Me is in the gift menu for 1 coin");
const [rose, crown, extra] = catalog.filter((g) => g.id !== "heart-me");
const gift = (who, g, quantity = 1) => call(who, "POST", `/live/${live}/gifts`, { giftId: g.id, quantity });
const stage = async (who) => (await call(who, "GET", `/live/${live}/stage`)).data;
const events = async () => (await call(host, "GET", `/live/${live}/chat`)).data.events;
const fresh = () => sleep(1700); // servers keep a room's shared numbers for a moment

// ---- Goal ----
const goalPath = `/live/${live}/goal`;
check((await stage(fan)).goal === null, "no goal to begin with");
await gift(fan, rose, 5); // before the goal: doesn't count
const twoGifts = { description: "Dance for 10 minutes", gifts: [{ giftId: rose.id, target: 3 }, { giftId: crown.id, target: 1 }] };
check((await call(fan, "PUT", goalPath, twoGifts)).status === 403, "a viewer can't set the goal");
check((await call(null, "PUT", goalPath, twoGifts)).status === 401, "signed out can't set the goal");
check((await call(host, "PUT", goalPath, { gifts: [] })).status === 422, "a goal needs a gift");
check((await call(host, "PUT", goalPath, { gifts: [rose, rose].map((g) => ({ giftId: g.id, target: 1 })) })).status === 422, "the same gift twice is refused");
check((await call(host, "PUT", goalPath, { gifts: [rose, crown, extra, heart].map((g) => ({ giftId: g.id, target: 1 })) })).status === 422, "4 gifts are refused");
check((await call(host, "PUT", goalPath, { gifts: [{ giftId: "nope", target: 1 }] })).status === 404, "an unknown gift is refused");
const set = await call(host, "PUT", goalPath, twoGifts);
check(set.status === 200 && set.data.goal?.items.length === 2 && set.data.goal.items[0].count === 0, "the host sets a goal of 2 gifts, counting from now");
await fresh();
await gift(fan, rose, 2);
let s = await stage(fan2);
check(s.goal?.description === "Dance for 10 minutes" && s.goal.items[0].count === 2 && !s.goal.reached, "viewers see the goal and its progress");
await call(host, "PUT", goalPath, { ...twoGifts, gifts: [{ giftId: rose.id, target: 4 }, { giftId: crown.id, target: 1 }] });
s = await stage(host);
check(s.goal?.items[0].count === 2 && s.goal.items[0].target === 4, "changing the numbers keeps the progress");
await gift(fan2, rose, 2);
check(!(await events()).some((e) => e.type === "goal"), "not announced before every gift is there");
await gift(fan2, crown);
await gift(fan2, crown);
const reached = (await events()).filter((e) => e.type === "goal");
check(reached.length === 1 && reached[0].text.includes("LIVE goal"), "reaching the goal is announced once");
await fresh();
check((await stage(fan)).goal?.reached === true, "the goal shows as reached");
check((await call(host, "DELETE", goalPath)).status === 200 && (await stage(host)).goal === null, "the host takes the goal down");

// ---- A gift always reaches the room ----
// Paid, but its message to the room was lost (the shared store was down).
const lost = await db.giftTransaction.create({
  data: { senderId: fan2.user.id, recipientId: host.user.id, liveStreamId: live, giftId: heart.id, quantity: 1, coinAmount: 0 },
});
await sleep(1200);
const all = await events();
const shown = all.filter((e) => e.id === `gift-${lost.id}`);
check(shown.length === 1 && shown[0].giftName === "Heart Me" && shown[0].username === fan2.user.username, "a paid gift whose message was lost still shows");
check(new Set(all.map((e) => e.id)).size === all.length && all.filter((e) => e.type === "gift").length === 6, "every gift is in the room once");
await db.giftTransaction.delete({ where: { id: lost.id } });
await sleep(1200);

// ---- Ranking ----
const rank = async (who, q = "") => (await call(who, "GET", `/live/${live}/ranking${q}`)).data;
const coins = { fan: rose.coinCost * 7, fan2: rose.coinCost * 2 + crown.coinCost * 2 };
const order = coins.fan > coins.fan2 ? [fan, fan2] : [fan2, fan];
let r = await rank(fan);
check(r.top?.length === 2 && r.top[0].user.id === order[0].user.id && r.top[0].coins === Math.max(coins.fan, coins.fan2), "viewers see who gave the most, most first");
const second = await rank(order[1]);
check(second.me.rank === 2 && second.me.toNext === Math.abs(coins.fan - coins.fan2) + 1, "the second sees their place and what moves them up");
r = await rank(host);
check(r.me.rank === null && r.me.toNext === null, "the host isn't ranked");
r = await rank(fan, "?period=week");
check(r.period === "week" && r.top[0].coins >= Math.max(coins.fan, coins.fan2), "the week's ranking includes this LIVE");
check((await stage(fan)).topGifters?.[0]?.user.id === order[0].user.id, "the room carries the top gifters");
check((await call(null, "GET", `/live/${live}/ranking`)).status === 401, "signed out can't see the ranking");
check((await call(fan, "GET", "/live/nope/ranking")).status === 404, "an unknown LIVE has no ranking");

// ---- Fan Club ----
const clubPath = `/fan-club/u/${host.user.username}`;
let club = (await call(fan, "GET", clubPath)).data;
check(club.club?.name === "Fan Club" && club.club.memberCount === 0 && club.me === null && club.joinGift?.coinCost === 1, "every creator has a club to join");
check((await stage(fan)).fanClub?.me === null, "the room says I'm not a member");
const joined = await gift(fan, heart);
check(joined.status === 201 && joined.data.fanClub?.joined === true && joined.data.fanClub.level === 1, "Heart Me joins the club");
check((await events()).some((e) => e.type === "fan" && e.userId === fan.user.id && e.text === "joined Fan Club"), "the room is told");
check((await gift(fan, heart)).data.fanClub?.joined === false, "a second Heart Me doesn't join twice");
check((await gift(fan2, rose)).data.fanClub === null, "other gifts don't join");
club = (await call(fan, "GET", clubPath)).data;
check(club.me?.points === 2 && club.club.memberCount === 1 && club.members[0].user.id === fan.user.id, "the club lists me with my points");

for (let i = 0; i < 6; i++) await call(fan, "POST", `/live/${live}/chat`, { type: "chat", text: `hello from the club ${i} ${Date.now()}` });
club = (await call(fan, "GET", clubPath)).data;
check(club.me.points === 27 && club.me.today.comments === 5, "5 comments a day count, the 6th doesn't");
const said = (await events()).filter((e) => e.type === "chat").at(-1);
check(said.fanLevel === 1 && said.fanClub === "Fan Club", "comments carry the badge");

const member = { clubId_userId: { clubId: (await db.fanClub.findUnique({ where: { hostId: host.user.id } })).id, userId: fan.user.id } };
await stage(fan);
await db.fanClubMember.update({ where: member, data: { points: 99, lastWatchAt: new Date(Date.now() - 65_000) } });
const both = await Promise.all([stage(fan), stage(fan)]);
let row = await db.fanClubMember.findUnique({ where: member });
check(row.points === 101 && row.dayWatch === 1, "a minute watched counts once, even when asked twice at the same moment");
check(both.some((x) => x.fanClub.me.level === 2) && (await events()).some((e) => e.type === "fan" && e.text === "reached level 2 in Fan Club"), "a new level is announced");
await db.fanClubMember.update({ where: member, data: { lastWatchAt: new Date(Date.now() - 600_000) } });
await stage(fan);
check((await db.fanClubMember.findUnique({ where: member })).points === 101, "time away doesn't count as watching");
await db.fanClubMember.update({ where: member, data: { dayWatch: 30, lastWatchAt: new Date(Date.now() - 65_000) } });
await stage(fan);
check((await db.fanClubMember.findUnique({ where: member })).points === 101, "watching stops counting after 30 minutes a day");

// Paused after 7 days without points since a LIVE.
const old = await db.liveStream.create({ data: { userId: host.user.id, title: "old", category: "Chat", status: "ended", startedAt: new Date(Date.now() - 8 * 86_400_000), endedAt: new Date() } });
await db.fanClubMember.update({ where: member, data: { lastPointsAt: new Date(Date.now() - 9 * 86_400_000) } });
check((await stage(fan)).fanClub.me.paused === true && (await call(fan, "GET", clubPath)).data.me.paused === true, "a week without points pauses the membership");
await call(fan, "POST", `/live/${live}/join`);
check((await events()).filter((e) => e.type === "join").at(-1).fanLevel === undefined, "no badge while paused");
await gift(fan, rose);
check((await stage(fan)).fanClub.me.paused === false, "the next point brings it back");
await call(fan, "POST", `/live/${live}/join`);
check((await events()).filter((e) => e.type === "join").at(-1).fanLevel === 2, "coming in shows the badge");
await db.liveStream.delete({ where: { id: old.id } });

const mine = (await call(fan, "GET", "/fan-club/mine")).data.clubs;
check(mine?.some((c) => c.host.id === host.user.id && c.me.level === 2), "my clubs lists it");
check((await call(host, "PATCH", "/fan-club", { name: "Way too long a name" })).status === 422, "a long club name is refused");
check((await call(host, "PATCH", "/fan-club", { name: "Dragons" })).data.club?.name === "Dragons", "the host names the club");
check((await call(fan, "DELETE", `/fan-club/members/${fan2.user.username}`)).status === 200, "removing from a club I don't run does nothing");
await gift(fan2, heart);
check((await call(host, "DELETE", `/fan-club/members/${fan2.user.username}`)).status === 200 && (await call(host, "GET", clubPath)).data.club.memberCount === 1, "the host removes a member");
await db.blockedUser.create({ data: { blockerId: host.user.id, blockedId: fan2.user.id } });
check((await gift(fan2, heart)).data.fanClub === null && (await call(fan2, "GET", clubPath)).status === 404, "someone blocked can't join or look");
await db.blockedUser.deleteMany({ where: { blockerId: host.user.id, blockedId: fan2.user.id } });
await call(host, "PATCH", "/fan-club", { enabled: false });
await fresh();
check((await stage(fan)).fanClub === null && (await call(fan, "GET", clubPath)).status === 404, "a club switched off is gone for fans");
check((await gift(fan2, heart)).data.fanClub === null, "and can't be joined");
check((await call(host, "GET", clubPath)).data.club?.enabled === false, "the host still sees it");
await call(host, "PATCH", "/fan-club", { enabled: true });
check((await call(fan, "DELETE", clubPath)).status === 200 && (await call(fan, "GET", clubPath)).data.me === null, "a fan leaves");

await call(host, "POST", `/live/${live}/end`);
check((await call(host, "PUT", goalPath, twoGifts)).status === 400, "no goal after the LIVE ended");
await clean();
await db.$disconnect();
console.log(failed ? `\n${failed} failed` : "\nAll passed");
process.exit(failed ? 1 : 0);
