// Checks FLIQ MIRROR against a running website or API: the default space
// from a creator's newest public videos, saving a space (template, theme,
// what goes in it), only showing visitors what they may see (video privacy,
// private accounts, blocks, turned-off spaces), collections shown only when
// put in the space, communities and Create together projects, visits counted
// once a day and taps.
//   WEBSITE=http://localhost:3000 node scripts/test/mirror-check.mjs
//   WEBSITE=http://localhost:4000 node scripts/test/mirror-check.mjs   (the AWS API)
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

let n = 0;
async function call(who, method, path, body) {
  const res = await fetch(`${WEBSITE}/api/mirror${path}`, {
    method,
    headers: {
      ...(who?.auth ?? {}),
      ...(body ? { "content-type": "application/json" } : {}),
      "x-forwarded-for": `10.77.${Math.floor(n / 250) % 250}.${(n++ % 250) + 1}`,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
}

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const liam = await signIn("liam@fliq.app");
const D = demo.user.id;
const ids = [demo, noah, ava, liam].map((p) => p.user.id);
const name = demo.user.username;
const started = new Date();

const saved = {
  user: await db.user.findUnique({ where: { id: D }, select: { isPrivate: true } }),
  follows: await db.follow.findMany({ where: { followerId: { in: ids }, followingId: D } }),
  blocks: await db.blockedUser.findMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } }),
};
await db.mirror.deleteMany({ where: { userId: { in: ids } } });
await db.mirrorVisit.deleteMany({ where: { ownerId: { in: ids } } });
await db.follow.deleteMany({ where: { followerId: { in: ids }, followingId: D } });
await db.blockedUser.deleteMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
await db.user.update({ where: { id: D }, data: { isPrivate: false } });

// Test content made for these checks and removed at the end.
const mk = (caption, privacy, status = "published") =>
  db.video.create({ data: { userId: D, caption, privacy, status, videoUrl: "https://example.com/v.mp4", thumbnailUrl: "https://example.com/t.jpg" } });
const vPublic = await mk("MIRROR test public", "everyone");
const vFollowers = await mk("MIRROR test followers", "followers");
const vOnlyMe = await mk("MIRROR test only me", "onlyMe");
const vNoah = await db.video.create({ data: { userId: noah.user.id, caption: "MIRROR test noah", videoUrl: "https://example.com/v.mp4", thumbnailUrl: "https://example.com/t.jpg" } });
const coll = await db.collection.create({ data: { userId: D, name: "MIRROR test favourites" } });
await db.collectionItem.createMany({ data: [{ collectionId: coll.id, videoId: vPublic.id }, { collectionId: coll.id, videoId: vOnlyMe.id }] });
const channel = await db.conversation.create({
  data: { isGroup: true, isChannel: true, name: "MIRROR test community", participants: { create: [{ userId: D, role: "owner" }] } },
});
const othersChannel = await db.conversation.create({
  data: { isGroup: true, isChannel: true, name: "MIRROR test noah's community", participants: { create: [{ userId: noah.user.id, role: "owner" }] } },
});
const project = await db.coProject.create({
  data: {
    ownerId: noah.user.id,
    title: "MIRROR test project",
    status: "published",
    videoId: vNoah.id,
    members: { create: [{ userId: noah.user.id, permission: "owner", status: "active" }, { userId: D, permission: "editor", status: "active" }] },
  },
});

try {
  check((await call(null, "GET", `/u/${name}`)).status === 401, "signed out people can't visit spaces");

  // ---------- the default space ----------
  const first = await call(noah, "GET", `/u/${name}`);
  if (WEBSITE.includes(":4000")) check(first.servedBy === "fliq-api", "the AWS API answers FLIQ MIRROR itself");
  const fm = first.data.mirror;
  check(first.status === 200 && fm.template === "gallery" && fm.customised === false, "every creator gets a space from a ready-made template");
  check(fm.objects.some((o) => o.id === vPublic.id) && fm.objects.length <= 8, "it starts with their newest public videos");
  check(!fm.objects.some((o) => o.id === vFollowers.id || o.id === vOnlyMe.id), "followers-only and private videos stay out for others");
  check(fm.visits === undefined, "visitors don't see the creator's numbers");
  const own = (await call(demo, "GET", `/u/${name}`)).data.mirror;
  check(own.mine === true && own.visits === 0, "creators see their own space and its numbers");

  // ---------- customising ----------
  const opts = await call(demo, "GET", "/me");
  const o = opts.data.options ?? [];
  check(opts.data.templates?.length === 4 && opts.data.themes?.length === 6, "creators choose from 4 templates and 6 themes");
  check(o.some((x) => x.id === vPublic.id) && !o.some((x) => x.id === vOnlyMe.id), "their published videos can go in, private ones can't");
  check(o.some((x) => x.id === coll.id) && o.some((x) => x.id === project.id) && o.some((x) => x.id === channel.id), "collections, projects they helped make and communities they run can go in");
  const bad = await call(demo, "PUT", "/me", { template: "studio", theme: "ocean", items: [{ kind: "video", id: vNoah.id }] });
  check(bad.status === 400, "someone else's video can't go in");
  check((await call(demo, "PUT", "/me", { template: "studio", theme: "ocean", items: [{ kind: "community", id: othersChannel.id }] })).status === 400, "nor a community they don't run");
  check((await call(demo, "PUT", "/me", { template: "castle", theme: "ocean", items: [] })).status === 400, "only real templates");
  const items = [
    { kind: "video", id: vPublic.id },
    { kind: "video", id: vFollowers.id },
    { kind: "collection", id: coll.id },
    { kind: "project", id: project.id },
    { kind: "community", id: channel.id },
  ];
  const save = await call(demo, "PUT", "/me", { template: "orbit", theme: "sunset", title: "Alex's orbit", welcome: "Tap a planet to watch!", items });
  check(save.status === 200 && save.data.settings.template === "orbit" && save.data.settings.items.length === 5, "creators save their template, theme, words and what goes where");
  if (process.env.EXPECT_AI === "1") check((await call(demo, "PUT", "/me", { template: "orbit", theme: "sunset", welcome: "fliq-test-unsafe", items })).status === 422, "the welcome words go through the safety check");

  // ---------- what visitors see ----------
  const sp = (await call(noah, "GET", `/u/${name}`)).data.mirror;
  const kinds = sp.objects.map((x) => x.kind);
  check(sp.template === "orbit" && sp.theme === "sunset" && sp.welcome === "Tap a planet to watch!", "visitors see the creator's own look");
  check(sp.objects[0]?.id === vPublic.id, "the first thing picked is the centrepiece");
  check(!sp.objects.some((x) => x.id === vFollowers.id), "a followers-only video only shows to followers");
  check(kinds.includes("collection") && kinds.includes("project") && kinds.includes("community"), "collections, projects and communities connect into the space");
  const co = sp.objects.find((x) => x.kind === "collection");
  check(co?.subtitle === "1 video", "a collection only counts the videos visitors may see");
  const pr = sp.objects.find((x) => x.kind === "project");
  check(pr?.open?.videoId === vNoah.id && /2 creators/.test(pr.subtitle), "a project opens its video and shows who made it");
  check(sp.objects.find((x) => x.kind === "community")?.open?.joined === false, "a community says whether you've joined");
  const inside = await call(noah, "GET", `/u/${name}/collections/${coll.id}`);
  check(inside.status === 200 && inside.data.collection.videos.length === 1 && inside.data.collection.videos[0].id === vPublic.id, "opening a collection shows only its public videos");
  const hiddenColl = await db.collection.create({ data: { userId: D, name: "MIRROR test secret" } });
  check((await call(noah, "GET", `/u/${name}/collections/${hiddenColl.id}`)).status === 404, "collections not put in the space stay private");
  await db.collection.delete({ where: { id: hiddenColl.id } });
  await db.follow.create({ data: { followerId: noah.user.id, followingId: D } });
  check((await call(noah, "GET", `/u/${name}`)).data.mirror.objects.some((x) => x.id === vFollowers.id), "followers also see followers-only videos");

  // ---------- who can visit ----------
  await db.user.update({ where: { id: D }, data: { isPrivate: true } });
  check((await call(ava, "GET", `/u/${name}`)).status === 403, "a private account's space is for followers only");
  check((await call(noah, "GET", `/u/${name}`)).status === 200, "followers of a private account can visit");
  await db.user.update({ where: { id: D }, data: { isPrivate: false } });
  await db.blockedUser.create({ data: { blockerId: D, blockedId: liam.user.id } });
  check((await call(liam, "GET", `/u/${name}`)).status === 404, "blocked people can't visit");
  await call(demo, "PUT", "/me", { enabled: false, template: "orbit", theme: "sunset", items });
  check((await call(ava, "GET", `/u/${name}`)).status === 404, "creators can turn their space off");
  check((await call(demo, "GET", `/u/${name}`)).status === 200, "and still see it themselves");
  await call(demo, "PUT", "/me", { enabled: true, template: "orbit", theme: "sunset", items });

  // ---------- numbers ----------
  await call(noah, "POST", `/u/${name}/visit`);
  await call(noah, "POST", `/u/${name}/visit`);
  await call(ava, "POST", `/u/${name}/visit`);
  await call(demo, "POST", `/u/${name}/visit`);
  await call(ava, "POST", `/u/${name}/tap`, { kind: "video", id: vPublic.id });
  const stats = (await call(demo, "GET", "/me")).data.stats;
  check(stats?.visits === 2, "visits count each visitor once a day, not the creator");
  check(stats?.taps === 1, "taps on things in the space are counted");
  check((await call(liam, "POST", `/u/${name}/visit`)).status === 404, "blocked people can't add visits");
} finally {
  await db.mirror.deleteMany({ where: { userId: { in: ids } } });
  await db.mirrorVisit.deleteMany({ where: { ownerId: { in: ids } } });
  await db.coProject.deleteMany({ where: { id: project.id } });
  await db.conversation.deleteMany({ where: { id: { in: [channel.id, othersChannel.id] } } });
  await db.collection.deleteMany({ where: { id: coll.id } });
  await db.video.deleteMany({ where: { id: { in: [vPublic.id, vFollowers.id, vOnlyMe.id, vNoah.id] } } });
  await db.follow.deleteMany({ where: { followerId: { in: ids }, followingId: D } });
  await db.blockedUser.deleteMany({ where: { blockerId: { in: ids }, blockedId: { in: ids } } });
  if (saved.follows.length) await db.follow.createMany({ data: saved.follows });
  if (saved.blocks.length) await db.blockedUser.createMany({ data: saved.blocks });
  await db.user.update({ where: { id: D }, data: { isPrivate: saved.user.isPrivate } });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ MIRROR checks passed");
console.log(`(${started.toISOString()})`);
process.exit(failed ? 1 : 0);
