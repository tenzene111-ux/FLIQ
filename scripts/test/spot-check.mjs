// Checks FLIQ SPOT against a running website or API: leaving spots only where
// you stand (accuracy, no-spot zones, safety check), the delay before shared
// spots show, blurred positions and rounded distances, opening only when
// you're there, visibility (public, followers, mutuals, chosen people, only
// me), blocks, approximate mode, "teleport" scans, reports, expiry, deleting.
//   WEBSITE=http://localhost:3000 node scripts/test/spot-check.mjs
//   WEBSITE=http://localhost:4000 node scripts/test/spot-check.mjs   (the AWS API)
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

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

// Each call looks like it comes from its own address, so these checks don't
// trip the per-minute limits meant for real people.
let n = 0;
async function call(who, method, path, body) {
  const res = await fetch(`${WEBSITE}/api/spot${path}`, {
    method,
    headers: {
      ...(who?.auth ?? {}),
      ...(body ? { "content-type": "application/json" } : {}),
      "x-forwarded-for": `10.88.${Math.floor(n / 250) % 250}.${(n++ % 250) + 1}`,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
}

// Thimphu clock tower, and points about 33 m and 1.1 km north of it.
const HERE = { lat: 27.4728, lng: 89.639 };
const NEAR = { lat: 27.4731, lng: 89.639 };
const FAR = { lat: 27.4828, lng: 89.639 };
const q = (p) => `lat=${p.lat}&lng=${p.lng}`;

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const jess = await signIn("jessica@fliq.app");
const liam = await signIn("liam@fliq.app");
const team = await signIn("team@fliq.app");
const people = [demo, noah, ava, jess, liam];
const ids = people.map((p) => p.user.id);
const [D, N, A, J] = ids;
const started = new Date();

// Relationships for these checks: demo and noah follow each other, ava follows
// demo (one way), demo has blocked jessica. Saved first, put back at the end.
const pairs = { OR: ids.flatMap((a) => ids.map((b) => ({ followerId: a, followingId: b }))) };
const savedFollows = await db.follow.findMany({ where: pairs });
const savedBlocks = await db.blockedUser.findMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
await db.follow.deleteMany({ where: pairs });
await db.blockedUser.deleteMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
await db.follow.createMany({
  data: [
    { followerId: D, followingId: N },
    { followerId: N, followingId: D },
    { followerId: A, followingId: D },
  ],
});
await db.blockedUser.create({ data: { blockerId: D, blockedId: J } });
await db.spot.deleteMany({ where: { userId: { in: ids } } });
await db.spotSettings.deleteMany({ where: { userId: { in: ids } } });
const zoneIds = [];
/** Shared spots show after a delay; the checks move time on instead of waiting. */
const timePasses = () => db.spot.updateMany({ where: { userId: { in: ids } }, data: { visibleFrom: new Date(Date.now() - 1000) } });
const leave = (who, extra) => call(who, "POST", "", { kind: "message", text: "Best momos are at the stall behind this tower!", ...HERE, accuracyM: 12, ...extra });

try {
  // ---------- signed out, approximate mode ----------
  check((await call(null, "GET", `/nearby?${q(HERE)}`)).status === 401, "signed out people can't look for spots");
  const st = await call(demo, "GET", "/settings");
  check(st.data.settings?.approximate === true && st.data.settings.peopleSpots === "mutuals", "approximate location is on by default");
  if (WEBSITE.includes(":4000")) check(st.servedBy === "fliq-api", "the AWS API answers FLIQ SPOT itself");
  check((await leave(demo)).status === 403, "in approximate mode you can't leave a spot");
  check((await call(demo, "GET", "/nearby")).status === 400, "looking needs a location");
  const approx = await call(noah, "GET", `/nearby?${q(NEAR)}`);
  check(approx.status === 200 && approx.data.approximate === true && approx.data.radiusM === 3000, "approximate searches use a rough position and a wider area");
  for (const p of people) await call(p, "PATCH", "/settings", { approximate: false });
  check((await call(demo, "GET", "/settings")).data.settings?.approximate === false, "approximate mode can be switched off");

  // ---------- leaving a spot ----------
  check((await leave(demo, { accuracyM: 500 })).status === 422, "a rough GPS fix can't leave a spot");
  const zone = await call(team, "POST", "/zones", { name: "Test school", lat: 27.49, lng: 89.65, radiusM: 200 });
  if (zone.data.zone) zoneIds.push(zone.data.zone.id);
  check(zone.status === 201, "the team can add a no-spot zone");
  check((await call(noah, "POST", "/zones", { name: "Mine", lat: 1, lng: 1, radiusM: 100 })).status === 403, "only the team manages zones");
  const inZone = await leave(demo, { lat: 27.4901, lng: 89.6501 });
  check(inZone.status === 422 && /Test school/.test(inZone.data.error), "spots can't be left in a no-spot zone");
  check((await leave(demo, { text: "" })).status === 400, "a message spot needs a message");
  // The safety check needs the AI key (the fake one in CI and locally on the API).
  if (process.env.EXPECT_AI === "1") check((await leave(demo, { text: "Something fliq-test-unsafe happens here" })).status === 422, "unsafe messages are refused by the safety check");
  const someoneElses = await db.video.findFirst({ where: { userId: { not: D }, status: "published" }, select: { id: true } });
  check((await leave(demo, { kind: "video", videoId: someoneElses?.id })).status === 400, "only your own videos can go in a spot");
  const pub = await leave(demo, { duration: "7d" });
  const code = pub.data.spot?.code;
  check(pub.status === 201 && new Date(pub.data.showsAt) > new Date(Date.now() + 20 * 60_000), "a public spot is left, and shows after a delay");
  const exact = await db.spot.findUnique({ where: { code } });
  check(exact && exact.lat === HERE.lat && exact.lng === HERE.lng, "it is placed exactly where its maker stands");

  // ---------- finding it ----------
  let near = await call(noah, "GET", `/nearby?${q(NEAR)}`);
  check(!near.data.spots?.some((s) => s.code === code), "nobody sees it before the delay is over");
  await timePasses();
  near = await call(noah, "GET", `/nearby?${q(NEAR)}`);
  const seen = near.data.spots?.find((s) => s.code === code);
  check(Boolean(seen), "after the delay, people nearby see it");
  check(seen && (seen.lat !== HERE.lat || seen.lng !== HERE.lng) && Math.abs(seen.lat - HERE.lat) < 0.001, "others get a blurred position, not the exact one");
  check(seen?.text === null && seen?.distance === "under 100 m" && seen.distanceM % 50 === 0, "the message stays locked and distances are rounded");
  check(seen?.canOpen === true && typeof seen.bearing === "number", "close enough to open, with a direction for the camera view");
  const far = await call(noah, "GET", `/nearby?${q(FAR)}`);
  check(far.data.spots?.find((s) => s.code === code)?.canOpen === false, "from 1 km away it shows but can't be opened");
  const tooFar = await call(noah, "POST", `/${code}/open`, { ...FAR, accuracyM: 10 });
  check(tooFar.status === 403 && /Get closer/.test(tooFar.data.error), "opening from far away is refused");
  check((await call(noah, "GET", `/${code}`)).data.spot?.text === null, "looking it up directly doesn't reveal it either");
  const opened = await call(noah, "POST", `/${code}/open`, { ...NEAR, accuracyM: 10 });
  check(opened.status === 200 && /momos/.test(opened.data.spot?.text ?? ""), "standing there opens it");
  await call(noah, "POST", `/${code}/open`, { ...NEAR, accuracyM: 10 });
  check((await call(noah, "GET", `/${code}`)).data.spot?.found === true, "found spots stay open for the finder");
  const mine = await call(demo, "GET", "/mine");
  const m = mine.data.spots?.find((s) => s.code === code);
  check(m?.finds === 1 && !("finders" in m), "makers see how many found it, never who");
  await call(noah, "PATCH", "/settings", { approximate: true });
  check((await call(noah, "POST", `/${code}/open`, { ...NEAR, accuracyM: 10 })).status === 403, "in approximate mode spots can't be opened");
  await call(noah, "PATCH", "/settings", { approximate: false });

  // ---------- who can see it ----------
  check(!(await call(jess, "GET", `/nearby?${q(NEAR)}`)).data.spots?.some((s) => s.code === code), "blocked people don't see each other's spots");
  check((await call(jess, "GET", `/${code}`)).status === 404, "or find them by code");
  const fol = await leave(demo, { visibility: "followers" });
  const mut = await leave(demo, { visibility: "mutuals" });
  const priv = await leave(demo, { visibility: "private" });
  await timePasses();
  const avaSees = (await call(ava, "GET", `/nearby?${q(NEAR)}`)).data.spots?.map((s) => s.code) ?? [];
  const noahSees = (await call(noah, "GET", `/nearby?${q(NEAR)}`)).data.spots?.map((s) => s.code) ?? [];
  const liamSees = (await call(liam, "GET", `/nearby?${q(NEAR)}`)).data.spots?.map((s) => s.code) ?? [];
  check(avaSees.includes(fol.data.spot.code) && !liamSees.includes(fol.data.spot.code), "followers-only spots show to followers only");
  check(noahSees.includes(mut.data.spot.code) && !avaSees.includes(mut.data.spot.code), "mutuals-only spots need following each other");
  check(![...avaSees, ...noahSees, ...liamSees].includes(priv.data.spot.code), "'only me' spots are private");
  check((await call(demo, "GET", "/mine")).data.spots?.some((s) => s.code === priv.data.spot.code), "makers still see their private spots");

  // ---------- spots just for someone ----------
  const forNoah = await leave(demo, { visibility: "people", people: [noah.user.username] });
  check(forNoah.status === 201, "a spot can be left just for someone you follow each other with");
  check((await db.notification.count({ where: { recipientId: N, type: "spot", createdAt: { gte: started } } })) === 1, "they're told a spot was left for them");
  const forAva = await leave(demo, { visibility: "people", people: [ava.user.username] });
  check(forAva.status === 403, "not for someone who doesn't follow you back");
  await leave(demo, { visibility: "people", people: [noah.user.username] });
  await leave(demo, { visibility: "people", people: [noah.user.username] });
  check((await leave(demo, { visibility: "people", people: [noah.user.username] })).status === 429, "at most three spots out for the same person");
  await call(noah, "PATCH", "/settings", { peopleSpots: "nobody" });
  await db.spot.deleteMany({ where: { userId: D, visibility: "people" } });
  check((await leave(demo, { visibility: "people", people: [noah.user.username] })).status === 403, "people can refuse spots left just for them");
  await timePasses();
  check(!(await call(ava, "GET", `/nearby?${q(NEAR)}`)).data.spots?.some((s) => s.visibility === "people"), "nobody else sees someone's personal spots");

  // ---------- scanning the map ----------
  const delhi = await call(noah, "GET", "/nearby?lat=28.6139&lng=77.209");
  check(delhi.status === 429, "a search that jumps impossibly far is refused");
  await db.spotSettings.update({ where: { userId: N }, data: { lastAt: null } });

  // ---------- reports ----------
  check((await call(demo, "POST", `/${code}/report`, { reason: "spam" })).status === 400, "makers can't report their own spot");
  for (const p of [noah, ava, liam]) await call(p, "POST", `/${code}/report`, { reason: "stalking" });
  check((await db.report.count({ where: { details: { startsWith: `FLIQ SPOT ${code}` } } })) === 3, "reports reach the team's queue");
  check(!(await call(liam, "GET", `/nearby?${q(NEAR)}`)).data.spots?.some((s) => s.code === code), "three reports hide a spot");

  // ---------- expiry, zones, deleting ----------
  const short = await leave(demo, { duration: "3h" });
  await db.spot.update({ where: { code: short.data.spot.code }, data: { expiresAt: new Date(Date.now() - 1000) } });
  check(!(await call(demo, "GET", `/nearby?${q(NEAR)}`)).data.spots?.some((s) => s.code === short.data.spot.code), "temporary spots disappear when their time is up");
  const cleaner = await import(new URL("../../backend/dist/core/spot.js", import.meta.url).href);
  await cleaner.removeExpiredSpots();
  check(!(await db.spot.findUnique({ where: { code: short.data.spot.code } })), "and are deleted by the cleanup");
  const forever = await leave(demo, { duration: "forever" });
  check(forever.status === 201 && forever.data.spot.expiresAt === null, "permanent spots stay until deleted");
  check((await call(noah, "DELETE", `/${forever.data.spot.code}`)).status === 404, "only the maker deletes a spot");
  check((await call(demo, "DELETE", `/${forever.data.spot.code}`)).status === 200, "makers can delete their spots");
  const z2 = await call(team, "POST", "/zones", { name: "Test hospital", ...HERE, radiusM: 50 });
  if (z2.data.zone) zoneIds.push(z2.data.zone.id);
  check(z2.data.removedSpots >= 1 && (await db.spot.count({ where: { userId: D, lat: HERE.lat, lng: HERE.lng } })) === 0, "a new zone takes down spots already inside it");
} finally {
  await db.spot.deleteMany({ where: { userId: { in: ids } } });
  await db.spotSettings.deleteMany({ where: { userId: { in: ids } } });
  if (zoneIds.length) await db.spotZone.deleteMany({ where: { id: { in: zoneIds } } });
  await db.notification.deleteMany({ where: { type: "spot", createdAt: { gte: started } } });
  await db.report.deleteMany({ where: { details: { startsWith: "FLIQ SPOT" }, createdAt: { gte: started } } });
  await db.follow.deleteMany({ where: pairs });
  await db.blockedUser.deleteMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
  if (savedFollows.length) await db.follow.createMany({ data: savedFollows });
  if (savedBlocks.length) await db.blockedUser.createMany({ data: savedBlocks });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ SPOT checks passed");
process.exit(failed ? 1 : 0);
