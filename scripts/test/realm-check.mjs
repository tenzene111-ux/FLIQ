// Checks FLIQ REALM against a running website or API: making a world from a
// sentence (the simple builder everywhere; with EXPECT_AI=1 the AI setup too,
// its limits, coins, refusals and safety pass), editing with the fixed object
// catalogue, who may enter (drafts, followers, link, private, blocks, bans),
// publishing and discovery, several players at once, collecting, quizzes,
// races, chat, moving too fast, and reports hiding a world. The safety
// checks need the AI moderation, so they only run with EXPECT_AI=1.
//   WEBSITE=http://localhost:3000 node scripts/test/realm-check.mjs
//   EXPECT_AI=1 WEBSITE=http://localhost:4000 node scripts/test/realm-check.mjs   (the AWS API)
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const AI = process.env.EXPECT_AI === "1";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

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

let n = 0;
async function call(who, method, path, body) {
  const res = await fetch(`${WEBSITE}/api/realm${path}`, {
    method,
    headers: {
      ...(who?.auth ?? {}),
      ...(body ? { "content-type": "application/json" } : {}),
      "x-forwarded-for": `10.78.${Math.floor(n / 250) % 250}.${(n++ % 250) + 1}`,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
}

/** Walks a player to (x, z) at a normal speed. */
async function walkTo(who, code, from, x, z) {
  let cx = from.x, cz = from.z;
  for (let i = 0; i < 40; i++) {
    const dx = x - cx, dz = z - cz, d = Math.hypot(dx, dz);
    if (d < 1) break;
    const step = Math.min(d, 250);
    cx += (dx / d) * step;
    cz += (dz / d) * step;
    await sleep(400);
    await call(who, "POST", `/w/${code}/state`, { x: cx, z: cz, yaw: 0 });
  }
  return { x: cx, z: cz };
}

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const liam = await signIn("liam@fliq.app");
const jess = await signIn("jessica@fliq.app");
const D = demo.user.id;
const people = [demo, noah, ava, liam, jess];
const ids = people.map((p) => p.user.id);
const started = new Date();

const saved = {
  follows: await db.follow.findMany({ where: { followerId: { in: ids }, followingId: { in: ids } } }),
  blocks: await db.blockedUser.findMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } }),
  coins: await db.userWallet.findUnique({ where: { userId: D }, select: { balance: true } }),
};
await db.realm.deleteMany({ where: { ownerId: { in: ids } } });
await db.realmGen.deleteMany({ where: { userId: { in: ids } } });
await db.follow.deleteMany({ where: { followerId: { in: ids }, followingId: D } });
await db.blockedUser.deleteMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
await db.userWallet.update({ where: { userId: D }, data: { balance: 50 } });

try {
  check((await call(null, "GET", "/discover")).status === 401, "signed-out people can't see worlds");
  const opts = await call(demo, "GET", "/options");
  check(opts.status === 200 && opts.data.templates?.length === 5 && opts.data.objectTypes?.includes("quiz"), "options list the 5 templates and the object catalogue");
  if (WEBSITE.includes(":4000")) check(opts.servedBy === "fliq-api", "the AWS API answers REALM itself");

  // ---- the simple builder (no AI on this server, or the free setups used up) ----
  if (!AI) {
    const g = await call(demo, "POST", "/generate", { prompt: "a space race between planets" });
    check(g.status === 201 && g.data.ai === false && g.data.realm?.template === "space", "without AI, the simple builder picks the template from the words");
    check(g.data.realm?.objects?.some((o) => o.type === "checkpoint") && /simple builder/.test(g.data.note ?? ""), "it adds a race when asked for one, and says it used the simple builder");
  }
  if (AI) check((await call(demo, "POST", "/generate", { prompt: "a world about fliq-test-unsafe" })).status === 422, "unsafe ideas are refused");
  check((await call(demo, "POST", "/generate", { prompt: "hi" })).status === 400, "ideas need a few words");

  // ---- AI setup (only where the server has an AI key) ----
  let code;
  if (AI) {
    const g = await call(demo, "POST", "/generate", { prompt: "a lantern island treasure hunt" });
    const objs = g.data.realm?.objects ?? [];
    check(g.status === 201 && g.data.ai === true && g.data.realm?.title === "Lantern Island", "the AI sets up a world from a sentence");
    check(!objs.some((o) => o.type === "dragon") && !objs.some((o) => o.question === "Broken quiz"), "things outside the catalogue, or set up wrong, are dropped");
    check(objs.every((o) => Math.hypot(o.x, o.z) <= 901), "everything is kept inside the world");
    check(objs.filter((o) => o.type === "checkpoint").map((o) => o.n).join() === "1,2", "race checkpoints are numbered in order");
    check(g.data.freeLeft === 2, "it uses one of the 3 free AI setups a day");
    code = g.data.realm?.code;
    const bad = await call(demo, "POST", "/generate", { prompt: "UNSAFEWORLD island" });
    check(bad.status === 201 && bad.data.ai === false && /safety/.test(bad.data.note ?? ""), "an AI world with unsafe words falls back to the simple builder");
    check((await call(demo, "POST", "/generate", { prompt: "REFUSE famous mouse world" })).status === 422, "ideas the AI refuses are refused");
    await db.realmGen.update({ where: { userId_day: { userId: D, day: new Date().toISOString().slice(0, 10) } }, data: { count: 3 } });
    const simple = await call(demo, "POST", "/generate", { prompt: "a meadow" });
    check(simple.data.ai === false && /free AI setups/.test(simple.data.note ?? ""), "after 3 AI setups a day the simple builder is used");
    const paid = await call(demo, "POST", "/generate", { prompt: "another island", useCoin: true });
    const coins = (await db.userWallet.findUnique({ where: { userId: D } })).balance;
    check(paid.data.ai === true && coins === 49, "or the AI again for 1 coin");
    await call(demo, "POST", "/generate", { prompt: "BROKEN island", useCoin: true });
    check((await db.userWallet.findUnique({ where: { userId: D } })).balance === 49, "the coin is given back if the AI can't make it");
  } else {
    const blank = await call(demo, "POST", "", { title: "Lantern Island", template: "island" });
    code = blank.data.realm?.code;
    check(blank.status === 201 && blank.data.realm?.objects?.length === 0, "an empty draft world can be started");
  }

  // ---- editing ----
  const objects = [
    { id: "t1", type: "tree", x: 300, z: 200 },
    { id: "s1", type: "star", x: -400, z: -500 },
    { id: "g1", type: "gem", x: -300, z: -500 },
    { id: "q1", type: "quiz", x: 300, z: -500, question: "2 + 2?", options: ["3", "4"], answer: 1 },
    { id: "c1", type: "checkpoint", x: 0, z: -300 },
    { id: "c2", type: "checkpoint", x: 0, z: -100 },
    { id: "w1", type: "sign", x: 0, z: -600, label: "Welcome" },
  ];
  check((await call(demo, "PUT", `/w/${code}`, { objects: [{ id: "x", type: "dragon", x: 0, z: 0 }] })).status === 400, "only catalogue objects can be placed");
  check((await call(demo, "PUT", `/w/${code}`, { objects: [{ id: "q", type: "quiz", x: 0, z: 0, question: "?" }] })).status === 400, "quiz boards need answers");
  if (AI) check((await call(demo, "PUT", `/w/${code}`, { objects: [{ id: "s", type: "sign", x: 0, z: 0, label: "fliq-test-unsafe" }] })).status === 422, "unsafe words in a world are refused");
  const many = Array.from({ length: 41 }, (_, i) => ({ id: `r${i}`, type: "rock", x: i, z: 0 }));
  check((await call(demo, "PUT", `/w/${code}`, { objects: many })).status === 400, "a world holds up to 40 things");
  const put = await call(demo, "PUT", `/w/${code}`, { objects, title: "Lantern Island", theme: "ocean" });
  check(put.status === 200 && put.data.realm?.objects?.length === 7 && put.data.realm?.version >= 2, "the creator saves objects, and the version goes up");

  // ---- who may enter ----
  check((await call(noah, "GET", `/w/${code}`)).status === 404, "drafts are only for the creator and editors");
  check((await call(noah, "POST", `/w/${code}/publish`, { publish: true })).status === 404, "others can't publish it");
  await call(demo, "POST", `/w/${code}/members`, { username: noah.user.username, role: "editor" });
  const asEditor = await call(noah, "GET", `/w/${code}`);
  check(asEditor.status === 200 && asEditor.data.realm?.role === "editor" && asEditor.data.realm?.objects?.find((o) => o.id === "q1")?.answer === 1, "editors can open drafts and see quiz answers");
  check((await call(noah, "PUT", `/w/${code}`, { title: "Noah's edit" })).status === 200, "editors can edit");
  check((await call(noah, "PUT", `/w/${code}`, { visibility: "private" })).status === 403, "but only the creator decides who can enter");
  check((await call(noah, "POST", `/w/${code}/publish`, { publish: true })).status === 403, "and only the creator publishes");
  const pub = await call(demo, "POST", `/w/${code}/publish`, { publish: true });
  check(pub.status === 200 && pub.data.realm?.status === "published", "the creator publishes");
  const asPlayer = await call(ava, "GET", `/w/${code}`);
  check(asPlayer.status === 200 && asPlayer.data.realm?.role === "player", "anyone can enter a public world");
  check(asPlayer.data.realm?.objects?.find((o) => o.id === "q1")?.answer === undefined, "players never get quiz answers");
  const disc = await call(ava, "GET", "/discover");
  check(disc.data.realms?.some((r) => r.code === code), "public worlds show in Discover");
  check((await call(ava, "GET", `/discover?q=noah&sort=new`)).data.realms?.some((r) => r.code === code), "Discover can search and sort");
  check((await call(ava, "GET", `/user/${demo.user.username}`)).data.realms?.some((r) => r.code === code), "the creator's published worlds show on their profile");

  await db.blockedUser.create({ data: { blockerId: D, blockedId: liam.user.id } });
  check((await call(liam, "GET", `/w/${code}`)).status === 404, "blocked people can't enter");
  check(!(await call(liam, "GET", "/discover")).data.realms?.some((r) => r.code === code), "or see it in Discover");

  await call(demo, "PUT", `/w/${code}`, { visibility: "followers" });
  check((await call(jess, "GET", `/w/${code}`)).status === 403, "followers-only worlds keep others out");
  await db.follow.create({ data: { followerId: jess.user.id, followingId: D, status: "accepted" } });
  check((await call(jess, "GET", `/w/${code}`)).status === 200, "and let followers in");
  await call(demo, "PUT", `/w/${code}`, { visibility: "link" });
  check(!(await call(ava, "GET", "/discover")).data.realms?.some((r) => r.code === code) && (await call(ava, "GET", `/w/${code}`)).status === 200, "link-only worlds are hidden from Discover but open with the code");
  await call(demo, "PUT", `/w/${code}`, { visibility: "private" });
  check((await call(ava, "GET", `/w/${code}`)).status === 404, "private worlds are for the creator and editors only");
  await call(demo, "PUT", `/w/${code}`, { visibility: "public" });

  // ---- playing together ----
  const ja = await call(ava, "POST", `/w/${code}/join`);
  const jj = await call(jess, "POST", `/w/${code}/join`);
  check(ja.status === 200 && ja.data.spawn?.z === -500, "players step in at the start");
  let a = ja.data.spawn, j = jj.data.spawn;
  const seen = await call(ava, "POST", `/w/${code}/state`, { x: a.x, z: a.z, yaw: 0.5 });
  check(seen.data.players?.some((p) => p.user.username === jess.user.username), "players see each other");
  check(seen.data.events?.some((e) => e.kind === "join"), "and who just came in");
  const jump = await call(ava, "POST", `/w/${code}/state`, { x: 800, z: 400, yaw: 0 });
  check(jump.data.you?.corrected === true, "jumping across the world is refused");

  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "t1" })).status === 409, "things far away can't be used");
  a = await walkTo(ava, code, a, -400, -500);
  const got = await call(ava, "POST", `/w/${code}/act`, { objectId: "s1" });
  check(got.data.result === "collected" && got.data.points === 1, "walking up to a star collects it");
  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "s1" })).data.result === "already", "each star counts once per player");
  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "g1" })).data.points === 3, "gems are worth 3");
  a = await walkTo(ava, code, a, 300, -500);
  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "q1", answer: 0 })).data.result === "wrong", "wrong quiz answers score nothing");
  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "q1", answer: 1 })).data.points === 3, "the right answer scores 3");
  a = await walkTo(ava, code, a, 0, -100);
  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "c2" })).data.result === "wrong_order", "checkpoints must be passed in order");
  a = await walkTo(ava, code, a, 0, -300);
  check((await call(ava, "POST", `/w/${code}/act`, { objectId: "c1" })).data.result === "race_started", "the first checkpoint starts the race");
  a = await walkTo(ava, code, a, 0, -100);
  const fin = await call(ava, "POST", `/w/${code}/act`, { objectId: "c2" });
  check(fin.data.result === "finished" && fin.data.ms > 0 && fin.data.points === 5, "the last one finishes it, with a time");

  check((await call(jess, "POST", `/w/${code}/chat`, { text: "hello everyone" })).status === 201, "players can chat");
  if (AI) check((await call(jess, "POST", `/w/${code}/chat`, { text: "fliq-test-unsafe" })).status === 422, "unsafe chat is blocked");
  const after = await call(ava, "POST", `/w/${code}/state`, { x: a.x, z: a.z, yaw: 0, since: started.toISOString() });
  check(after.data.events?.some((e) => e.kind === "chat" && e.text === "hello everyone"), "chat reaches the other players");
  check(after.data.leaderboard?.[0]?.user?.username === ava.user.username && after.data.leaderboard?.[0]?.points === 12, "the leaderboard adds up points");

  // ---- creator controls ----
  await call(demo, "POST", `/w/${code}/members`, { username: jess.user.username, role: "banned" });
  check((await call(jess, "POST", `/w/${code}/state`, { x: j.x, z: j.z, yaw: 0 })).status === 403, "the creator can remove someone from the world");
  await call(demo, "PUT", `/w/${code}`, { maxPlayers: 1 });
  check((await call(noah, "POST", `/w/${code}/join`)).status === 200, "editors can always get in");
  await call(ava, "POST", `/w/${code}/leave`);
  const realmId = (await db.realm.findUnique({ where: { code } })).id;
  await db.realmPlayer.deleteMany({ where: { realmId, userId: noah.user.id } });
  await call(ava, "POST", `/w/${code}/join`);
  await db.follow.deleteMany({ where: { followerId: jess.user.id, followingId: D } });
  await db.realmMember.deleteMany({ where: { userId: jess.user.id } });
  check((await call(jess, "POST", `/w/${code}/join`)).status === 409, "a full world keeps new players out");
  await call(demo, "PUT", `/w/${code}`, { maxPlayers: 12 });

  // ---- reports ----
  check((await call(demo, "POST", `/w/${code}/report`, { reason: "x" })).status === 400, "creators can't report their own world");
  await db.blockedUser.deleteMany({ where: { blockerId: D, blockedId: liam.user.id } });
  for (const who of [ava, jess, liam]) await call(who, "POST", `/w/${code}/report`, { reason: "spam" });
  check((await db.realm.findUnique({ where: { code } })).status === "hidden", "3 reports hide a world");
  check((await call(ava, "GET", `/w/${code}`)).status === 404, "hidden worlds can't be entered");
  check((await call(demo, "POST", `/w/${code}/publish`, { publish: true })).status === 403, "and can't be published again by the creator");

  check((await call(noah, "DELETE", `/w/${code}`)).status === 403, "only the creator deletes a world");
  check((await call(demo, "DELETE", `/w/${code}`)).status === 200, "the creator deletes it");
} finally {
  await db.realm.deleteMany({ where: { ownerId: { in: ids } } });
  await db.realmGen.deleteMany({ where: { userId: { in: ids } } });
  await db.ledgerEntry.deleteMany({ where: { userId: D, kind: { in: ["realm_ai", "realm_ai_refund"] }, createdAt: { gte: started } } });
  await db.follow.deleteMany({ where: { followerId: { in: ids }, followingId: { in: ids } } });
  await db.blockedUser.deleteMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
  if (saved.follows.length) await db.follow.createMany({ data: saved.follows, skipDuplicates: true });
  if (saved.blocks.length) await db.blockedUser.createMany({ data: saved.blocks, skipDuplicates: true });
  if (saved.coins) await db.userWallet.update({ where: { userId: D }, data: { balance: saved.coins.balance } });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ REALM checks passed");
console.log(`(${started.toISOString()})`);
process.exit(failed ? 1 : 0);
