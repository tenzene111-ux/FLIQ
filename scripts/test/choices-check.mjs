// Checks FLIQ CHOICE branching stories against a running website or API:
// story clips stay out of feeds and profiles, only the creator can change a
// story, the rules for choices and timing, privacy and blocks, picks counted
// like a poll, saved progress, endings and the creator's numbers.
//   WEBSITE=http://localhost:3000 node scripts/test/choices-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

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
const creator = await signIn("demo@fliq.app");
const viewer = await signIn("noah@fliq.app");
const other = await signIn("ava@fliq.app");
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};

// A tiny MP4 header is enough: the server stores the file as it is.
const MP4 = Buffer.from("000000186674797069736f6d0000020069736f6d69736f32", "hex");
async function postClip(who, caption, status) {
  const form = new FormData();
  form.set("postType", "video");
  form.set("caption", caption);
  form.set("duration", "12");
  form.set("status", status);
  form.set("video", new Blob([MP4], { type: "video/mp4" }), "clip.mp4");
  const res = await fetch(`${WEBSITE}/api/videos`, { method: "POST", headers: who.auth, body: form });
  const data = await json(res);
  return data.video;
}

const tag = Date.now().toString(36);
const start = await postClip(creator, `Choice start ${tag}`, "published");
const left = await postClip(creator, `Left ${tag}`, "branch");
const right = await postClip(creator, `Right ${tag}`, "branch");
const leftEnd = await postClip(creator, `Left end ${tag}`, "branch");
check(start?.status === "published" && left?.status === "branch" && right?.status === "branch", "clips post as story clips");

// Story clips never show on the profile or in the feed.
const profile = await call(other, "GET", `/users/${creator.user.username}/videos`);
const profileIds = (profile.data.videos ?? []).map((v) => v.id);
check(profileIds.includes(start.id) && !profileIds.includes(left.id), "story clips stay off the creator's profile");
const feed = await call(other, "GET", "/videos/feed?tab=foryou&limit=50");
check(!(feed.data.videos ?? []).some((v) => [left.id, right.id, leftEnd.id].includes(v.id)), "story clips stay out of the feed");

// Not a story yet.
check((await call(viewer, "GET", `/videos/${start.id}/choices`)).status === 404, "a video without choices has no story");

const story = {
  choices: [
    { from: start.id, to: left.id, label: "Go left" },
    { from: start.id, to: right.id, label: "Go right" },
    { from: left.id, to: leftEnd.id, label: "Open the door" },
  ],
  scenes: [
    { videoId: start.id, showAt: 8, countdown: 10, defaultTo: right.id },
    { videoId: right.id, endingTitle: "The quiet ending" },
    { videoId: leftEnd.id, endingTitle: "The big reveal" },
  ],
};

// Only the creator, signed in, can save a story.
check((await call(null, "PUT", `/videos/${start.id}/choices`, story)).status === 401, "signed out can't save a story");
check((await call(viewer, "PUT", `/videos/${start.id}/choices`, story)).status === 404, "someone else can't save a story on your video");

// The rules.
const bad = async (body, what) =>
  check((await call(creator, "PUT", `/videos/${start.id}/choices`, body)).status === 422, what);
await bad({ choices: [{ from: start.id, to: start.id, label: "Loop" }] }, "a choice can't lead back to the start");
await bad({ choices: [{ from: start.id, to: left.id, label: "  " }] }, "every choice needs a label");
await bad(
  { choices: [{ from: start.id, to: left.id, label: "A" }, { from: right.id, to: leftEnd.id, label: "B" }] },
  "every choice must hang off the start or another choice",
);
await bad(
  { choices: [{ from: start.id, to: left.id, label: "A" }, { from: left.id, to: left.id, label: "B" }] },
  "a choice can't lead to the same clip",
);
await bad({ choices: [{ from: start.id, to: left.id, label: "A" }], scenes: [{ videoId: start.id, countdown: 999 }] }, "countdowns have limits");
await bad(
  { choices: [{ from: start.id, to: left.id, label: "A" }], scenes: [{ videoId: start.id, defaultTo: right.id }] },
  "the timed-out choice must be one of the clip's choices",
);
const othersClip = await postClip(other, `Not yours ${tag}`, "branch");
await bad({ choices: [{ from: start.id, to: othersClip.id, label: "Steal" }] }, "choices can't play someone else's clip");
const extras = [];
for (let i = 0; i < 2; i++) extras.push(await postClip(creator, `Extra ${i} ${tag}`, "branch"));
await bad(
  { choices: [left, right, leftEnd, ...extras].map((c, i) => ({ from: start.id, to: c.id, label: `C${i}` })) },
  "a clip has at most 4 choices",
);
await db.video.deleteMany({ where: { id: { in: extras.map((c) => c.id) } } });

const saved = await call(creator, "PUT", `/videos/${start.id}/choices`, story);
check(saved.status === 200 && saved.data.story?.choices?.length === 3, "the creator saves a branching story");
const s0 = saved.data.story;
check(s0?.scenes?.find((sc) => sc.videoId === start.id)?.countdown === 10, "timed choices are kept");
check(s0?.scenes?.find((sc) => sc.videoId === right.id)?.endingTitle === "The quiet ending", "endings keep their names");

// A viewer sees the same story from any clip in it.
const fromStart = await call(viewer, "GET", `/videos/${start.id}/choices`);
const fromMiddle = await call(viewer, "GET", `/videos/${left.id}/choices`);
check(fromStart.status === 200 && fromStart.data.story.rootId === start.id, "a viewer opens the story");
check(fromMiddle.data.story?.rootId === start.id, "any clip leads to the same story");
check(fromStart.data.story.isMine === false && fromStart.data.story.clips.length === 4, "the viewer gets every clip");
const feedAfter = await call(other, "GET", `/videos/${start.id}`);
check(feedAfter.data.video?.choiceCount === 2, "the first video says it has 2 choices");

// Picks: once per person, counted like a poll, and progress saved.
check((await call(null, "POST", `/videos/${start.id}/choices/pick`, { choiceId: "x" })).status === 401, "signed out can't pick");
const goLeft = s0.choices.find((c) => c.to === left.id);
const goRight = s0.choices.find((c) => c.to === right.id);
await call(viewer, "POST", `/videos/${start.id}/choices/progress`, { action: "start" });
const pick = await call(viewer, "POST", `/videos/${start.id}/choices/pick`, { choiceId: goLeft.id });
check(pick.status === 200 && pick.data.next === left.id, "picking a choice says which clip plays next");
check(pick.data.counts?.find((c) => c.id === goLeft.id)?.picks === 1, "the pick is counted");
const again = await call(viewer, "POST", `/videos/${start.id}/choices/pick`, { choiceId: goLeft.id });
check(again.data.counts?.find((c) => c.id === goLeft.id)?.picks === 1, "the same person is counted once");
await call(other, "POST", `/videos/${start.id}/choices/pick`, { choiceId: goRight.id });
const later = await call(viewer, "GET", `/videos/${start.id}/choices`);
check(later.data.story.progress?.currentVideoId === left.id, "progress is saved, to carry on later");
check(later.data.story.myPicks.includes(goLeft.id), "the viewer's own picks are remembered");
check(
  (await call(viewer, "POST", `/videos/${start.id}/choices/pick`, { choiceId: "nope" })).status === 404,
  "a choice from elsewhere is refused",
);

// Endings.
check(
  (await call(viewer, "POST", `/videos/${start.id}/choices/progress`, { action: "end", videoId: left.id })).status === 422,
  "a clip with choices isn't an ending",
);
const door = s0.choices.find((c) => c.to === leftEnd.id);
await call(viewer, "POST", `/videos/${start.id}/choices/pick`, { choiceId: door.id });
const ended = await call(viewer, "POST", `/videos/${start.id}/choices/progress`, { action: "end", videoId: leftEnd.id });
check(ended.status === 200 && ended.data.progress?.endingVideoId === leftEnd.id, "reaching an ending finishes the story");
const restarted = await call(viewer, "POST", `/videos/${start.id}/choices/progress`, { action: "restart" });
check(restarted.data.progress?.currentVideoId === start.id && !restarted.data.progress?.completedAt, "the viewer can play it again");

// The creator's numbers.
check((await call(viewer, "GET", `/videos/${start.id}/choices/analytics`)).status === 404, "only the creator sees the numbers");
const stats = await call(creator, "GET", `/videos/${start.id}/choices/analytics`);
const a = stats.data.analytics;
check(stats.status === 200 && a.started >= 2, "the creator sees how many started");
check(a.endings?.length === 2 && a.endings.every((e) => typeof e.reached === "number"), "the creator sees each ending");
check(a.choices?.find((c) => c.id === goLeft.id)?.picks === 1 && a.choices?.find((c) => c.id === goRight.id)?.picks === 1, "the creator sees each choice's picks");
check(Array.isArray(a.stoppedAt), "the creator sees where people stopped");

// Privacy and blocks.
await db.video.update({ where: { id: start.id }, data: { privacy: "onlyMe" } });
check((await call(viewer, "GET", `/videos/${start.id}/choices`)).status === 404, "a private video's story is hidden");
check((await call(creator, "GET", `/videos/${start.id}/choices`)).status === 200, "the creator still sees it");
await db.video.update({ where: { id: start.id }, data: { privacy: "everyone" } });
const block = await db.blockedUser.create({ data: { blockerId: creator.user.id, blockedId: other.user.id } });
check((await call(other, "GET", `/videos/${start.id}/choices`)).status === 404, "a blocked person can't open the story");
check(
  (await call(other, "POST", `/videos/${start.id}/choices/pick`, { choiceId: goRight.id })).status === 404,
  "a blocked person can't pick",
);
await db.blockedUser.delete({ where: { id: block.id } });

// Editing: removing a branch deletes its unused clip; picks on kept choices stay.
const trimmed = await call(creator, "PUT", `/videos/${start.id}/choices`, {
  choices: [
    { from: start.id, to: left.id, label: "Go left!" },
    { from: start.id, to: right.id, label: "Go right" },
  ],
  scenes: [],
});
check(trimmed.status === 200 && trimmed.data.story.choices.length === 2, "the creator removes a choice");
check(!(await db.video.findUnique({ where: { id: leftEnd.id } })), "its clip, used nowhere else, is deleted");
check(trimmed.data.story.choices.find((c) => c.to === left.id)?.picks === 1, "picks on the choices that stay are kept");

// Deleting the first video removes the whole story and its clips.
check((await call(creator, "DELETE", `/videos/${start.id}`)).status === 200, "the creator deletes the first video");
check((await db.video.count({ where: { id: { in: [left.id, right.id] } } })) === 0, "the story's clips go with it");
await db.video.deleteMany({ where: { id: othersClip.id } });

await db.$disconnect();
if (failed) {
  console.error(`\n${failed} check(s) failed.`);
  process.exit(1);
}
console.log("\nCHOICE stories work.");
