// Checks FLIQ MEMORY against a running website or API: it stays off until the
// person turns it on, indexes their own likes, saves, views, posts, comments
// and chats, understands plain questions (who, what, when), never shows anyone
// else's memory, drops things that became private or blocked, and forgets
// what the person removes or switches off.
//   WEBSITE=http://localhost:3000 node scripts/test/memory-check.mjs
//   EXPECT_AI=1 also checks search by meaning (server started with the fake
//   OpenAI: scripts/test/fake-openai.mjs).
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const EXPECT_AI = process.env.EXPECT_AI === "1";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

// Sign-in allows 20 tries a minute from one address, so wait when it's busy.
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
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api/memory${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};
const search = (who, q) => call(who, "POST", "/search", { q });
const has = (r, pred) => (r.data.results ?? []).some(pred);

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const tag = Date.now().toString(36);
const now = new Date();
const lastMonth = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 1, 12, 12));

// A clean start for demo and noah.
await db.memoryItem.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] } } });
await db.memorySettings.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] } } });
await db.blockedUser.deleteMany({ where: { blockerId: demo.user.id, blockedId: ava.user.id } });

const video = (userId, caption, extra = {}) =>
  db.video.create({ data: { userId, caption, thumbnailUrl: "https://example.com/t.jpg", status: "published", ...extra } });
const pasta = await video(noah.user.id, `Easy pasta recipe ${tag}`);
const trek = await video(ava.user.id, `Sunrise trek ${tag} to the mountains`);
const momo = await video(noah.user.id, `Momo night ${tag}`);
const oldDance = await video(ava.user.id, `Old dance routine ${tag}`);
await db.like.create({ data: { userId: demo.user.id, videoId: pasta.id } });
await db.like.create({ data: { userId: demo.user.id, videoId: oldDance.id, createdAt: lastMonth } });
await db.save.create({ data: { userId: demo.user.id, videoId: trek.id } });
const comment = await db.comment.create({ data: { userId: demo.user.id, videoId: trek.id, text: `Wow the view ${tag} is unreal` } });
const chat = await db.conversation.create({
  data: { participants: { create: [{ userId: demo.user.id }, { userId: noah.user.id }] } },
});
const sent = await db.message.create({
  data: { conversationId: chat.id, senderId: noah.user.id, type: "post", text: `you have to try this ${tag}`, sharedVideoId: momo.id },
});

try {
  // Off until turned on, and only for its owner.
  check((await call(null, "GET", "")).status === 401, "signed out: MEMORY needs sign-in");
  const first = await call(demo, "GET", "");
  check(first.status === 200 && first.data.enabled === false, "MEMORY is off until you turn it on");
  check(first.data.aiSearch === EXPECT_AI, `AI search is ${EXPECT_AI ? "on" : "off"} on this server`);
  check((await search(demo, "pasta")).status === 409, "searching before turning it on is refused");

  const on = await call(demo, "PATCH", "/settings", { enabled: true, sources: ["liked", "saved", "watched", "posted", "comment", "message"] });
  check(on.status === 200 && on.data.enabled && on.data.sources.includes("message"), "turning it on, with chats allowed");
  const idx = await call(demo, "POST", "/refresh");
  check(idx.status === 200 && idx.data.added >= 5, `indexing adds your history (${idx.data.added})`);
  check(idx.data.counts?.liked >= 2 && idx.data.counts?.saved >= 1 && idx.data.counts?.comment >= 1 && idx.data.counts?.message >= 1, "likes, saves, comments and chats are all in it");
  if (EXPECT_AI) check(idx.data.embedded >= 5, `and they're embedded for search by meaning (${idx.data.embedded})`);
  const again = await call(demo, "POST", "/refresh");
  check(again.data.added === 0, "indexing again doesn't add the same things twice");

  // Plain questions.
  const s1 = await search(demo, `pasta ${tag}`);
  check(s1.status === 200 && has(s1, (r) => r.video?.id === pasta.id && r.sources.includes("liked")), "finds a video you liked by a word in it");
  check(s1.data.mode === (EXPECT_AI ? "ai" : "words"), `search mode is "${s1.data.mode}"`);
  const s2 = await search(demo, "the video noah sent me");
  check(s2.data.understood?.people?.some((p) => p.id === noah.user.id), "understands a person's name");
  check(s2.data.understood?.sources?.includes("message"), "understands “sent me” means chats");
  check(has(s2, (r) => r.messageId === sent.id && r.conversationId === chat.id && r.video?.id === momo.id), "finds the video noah sent you, with a link to the chat");
  const s3 = await search(demo, "videos I liked last month");
  check(s3.data.understood?.when === "last month", "understands “last month”");
  check(has(s3, (r) => r.video?.id === oldDance.id) && !has(s3, (r) => r.video?.id === pasta.id), "only shows likes from last month");
  const s4 = await search(demo, `my comment about the view ${tag}`);
  check(has(s4, (r) => r.commentId === comment.id), "finds your own comment");
  const s5 = await search(demo, `trek ${tag}`);
  const trekHits = (s5.data.results ?? []).filter((r) => r.video?.id === trek.id && !r.commentId);
  check(trekHits.length === 1 && trekHits[0].sources.includes("saved"), "a video shows once even if it's in your memory more than once");
  if (EXPECT_AI) {
    const meaning = await search(demo, "cooking");
    check(has(meaning, (r) => r.video?.id === pasta.id), "search by meaning: “cooking” finds the pasta recipe");
    const hike = await search(demo, "hiking");
    check(has(hike, (r) => r.video?.id === trek.id), "search by meaning: “hiking” finds the trek");
  } else {
    const words = await search(demo, "cooking");
    check(!has(words, (r) => r.video?.id === pasta.id), "without AI, search only matches words you typed");
  }
  check((await search(demo, "")).status === 400, "an empty search asks what you remember");

  // Nobody else's memory.
  await call(noah, "PATCH", "/settings", { enabled: true });
  await call(noah, "POST", "/refresh");
  const other = await search(noah, `view ${tag} unreal`);
  check(!has(other, (r) => r.commentId === comment.id), "another person can't find your comment in their memory");
  const anyId = s1.data.results?.[0]?.id;
  check((await call(noah, "DELETE", `/items/${anyId}`)).status === 404, "another person can't forget your things");
  check((await call(null, "POST", "/search", { q: "pasta" })).status === 401, "signed out: search needs sign-in");

  // Things that became private or blocked drop out.
  await db.video.update({ where: { id: pasta.id }, data: { privacy: "onlyMe" } });
  check(!has(await search(demo, `pasta ${tag}`), (r) => r.video?.id === pasta.id), "a video made private by its owner drops out");
  await db.video.update({ where: { id: pasta.id }, data: { privacy: "everyone" } });
  await db.blockedUser.create({ data: { blockerId: demo.user.id, blockedId: ava.user.id } });
  check(!has(await search(demo, `trek ${tag}`), (r) => r.video?.id === trek.id), "videos from someone you blocked drop out");
  await db.blockedUser.deleteMany({ where: { blockerId: demo.user.id, blockedId: ava.user.id } });
  await db.message.update({ where: { id: sent.id }, data: { isDeleted: true } });
  check(!has(await search(demo, "the video noah sent me"), (r) => r.messageId === sent.id), "a deleted message drops out");
  await db.message.update({ where: { id: sent.id }, data: { isDeleted: false } });

  // Forgetting.
  const pastaHit = (await search(demo, `pasta ${tag}`)).data.results.find((r) => r.video?.id === pasta.id);
  check((await call(demo, "DELETE", `/items/${pastaHit.id}`)).status === 200, "forget one thing");
  await db.memorySettings.update({ where: { userId: demo.user.id }, data: { lastIndexedAt: null } });
  await call(demo, "POST", "/refresh");
  check(!has(await search(demo, `pasta ${tag}`), (r) => r.id === pastaHit.id), "a forgotten thing stays forgotten after indexing again");
  const offChats = await call(demo, "PATCH", "/settings", { sources: ["liked", "saved", "watched", "posted", "comment"] });
  check(offChats.data.counts?.message === 0, "switching chats off deletes them from your memory");
  check(!has(await search(demo, "the video noah sent me"), (r) => r.messageId === sent.id), "and they no longer show up");
  const paused = await call(demo, "PATCH", "/settings", { paused: true });
  check(paused.data.paused === true && (await call(demo, "POST", "/refresh")).status === 409, "pausing stops indexing");
  await call(demo, "PATCH", "/settings", { paused: false });
  const wiped = await call(demo, "DELETE", "/items");
  check(wiped.status === 200 && wiped.data.total === 0 && wiped.data.paused === true, "delete everything empties it and pauses it");
  await call(demo, "PATCH", "/settings", { paused: false });
  await call(demo, "POST", "/refresh");
  const off = await call(demo, "PATCH", "/settings", { enabled: false });
  check(off.data.enabled === false && off.data.total === 0, "turning MEMORY off deletes your memory");
} finally {
  await db.memoryItem.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] } } });
  await db.memorySettings.deleteMany({ where: { userId: { in: [demo.user.id, noah.user.id] } } });
  await db.blockedUser.deleteMany({ where: { blockerId: demo.user.id, blockedId: ava.user.id } });
  await db.message.deleteMany({ where: { conversationId: chat.id } });
  await db.conversation.delete({ where: { id: chat.id } });
  await db.comment.deleteMany({ where: { id: comment.id } });
  await db.video.deleteMany({ where: { id: { in: [pasta.id, trek.id, momo.id, oldDance.id] } } });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} memory check(s) failed.` : "\nAll memory checks passed.");
process.exit(failed ? 1 : 0);
