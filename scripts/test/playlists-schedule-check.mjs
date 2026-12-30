// Checks playlists, scheduled posts, and photo / sticker comments against a
// running website or API (with scripts/test/fake-cloudflare.mjs behind it).
//   WEBSITE=http://localhost:3000 node scripts/test/playlists-schedule-check.mjs
// EXPECT_TIMER=1: the server publishes due posts by itself (the AWS API does).
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const CLOUDFLARE = process.env.CLOUDFLARE || "http://localhost:54322";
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
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};
const post = async (who, fields) => {
  const form = new FormData();
  for (const [k, v] of Object.entries(fields)) form.append(k, v);
  const res = await fetch(`${WEBSITE}/api/videos`, { method: "POST", headers: who.auth, body: form });
  return { status: res.status, data: await json(res) };
};
const video = (who, data = {}) =>
  db.video.create({
    data: { userId: who.user.id, caption: `check ${tag}`, videoUrl: "https://example.com/v.mp4", thumbnailUrl: "https://example.com/t.jpg", duration: 10, analytics: { create: {} }, ...data },
  });

const tag = Date.now().toString(36);
const madeVideos = [];
const madePlaylists = [];
const keep = async (p) => {
  const v = await p;
  madeVideos.push(v.id);
  return v;
};

try {
  // ---- Playlists ----
  const [a, b, c, hidden] = [
    await keep(video(me)),
    await keep(video(me)),
    await keep(video(me)),
    await keep(video(me, { privacy: "onlyMe" })),
  ];
  const theirs = await keep(video(other));

  check((await call(null, "POST", "/playlists", { name: "x" })).status === 401, "making a playlist needs sign-in");
  check((await call(me, "POST", "/playlists", { name: "  " })).status === 422, "a playlist needs a name");
  check((await call(me, "POST", "/playlists", { name: "Steal", videoIds: [theirs.id] })).status === 422, "you can't add someone else's video");
  const made = await call(me, "POST", "/playlists", { name: `Trip ${tag}`, videoIds: [b.id, a.id, hidden.id] });
  const pl = made.data.playlist;
  if (pl) madePlaylists.push(pl.id);
  check(made.status === 201 && pl?.videoCount === 3 && pl?.coverUrl, "make a playlist with videos");

  const mine = await call(me, "GET", `/playlists/${pl.id}`);
  check(mine.data.playlist?.isOwn === true && mine.data.videos?.map((v) => v.id).join() === [b.id, a.id, hidden.id].join(), "its videos keep their order");
  const seen = await call(other, "GET", `/playlists/${pl.id}`);
  check(seen.data.playlist?.isOwn === false && seen.data.videos?.length === 2 && seen.data.playlist?.videoCount === 2, "visitors don't see an only-me video, or count it");
  check((await call(null, "GET", `/playlists/${pl.id}`)).data.videos?.length === 2, "signed-out people can open it");

  await call(me, "POST", `/playlists/video/${c.id}`, { playlistId: pl.id });
  const one = await call(me, "GET", `/videos/${c.id}`);
  check(one.data.video?.playlist?.id === pl.id && one.data.video.playlist.name === `Trip ${tag}`, "a video says which playlist it's in");
  const reordered = await call(me, "PATCH", `/playlists/${pl.id}`, { name: `Best ${tag}`, videoIds: [c.id, b.id] });
  check(reordered.data.playlist?.name === `Best ${tag}` && reordered.data.playlist?.videoCount === 2, "rename and set the order");
  check((await call(me, "GET", `/playlists/${pl.id}`)).data.videos?.map((v) => v.id).join() === [c.id, b.id].join(), "the new order is kept");

  const second = await call(me, "POST", "/playlists", { name: `Second ${tag}`, videoIds: [c.id] });
  madePlaylists.push(second.data.playlist.id);
  check((await call(me, "GET", `/playlists/${pl.id}`)).data.videos?.map((v) => v.id).join() === b.id, "a video is only in one playlist");
  check((await call(me, "POST", `/playlists/video/${c.id}`, { playlistId: null })).data.playlist === null, "take a video out");
  const onProfile = await call(other, "GET", `/playlists/u/${me.user.username}`);
  const names = onProfile.data.playlists?.map((p) => p.id) ?? [];
  check(names.includes(pl.id) && !names.includes(second.data.playlist.id), "profiles list playlists, without empty ones for visitors");
  check((await call(other, "PATCH", `/playlists/${pl.id}`, { name: "mine now" })).status === 404, "others can't change it");
  check((await call(other, "DELETE", `/playlists/${pl.id}`)).status === 404, "others can't delete it");

  await db.blockedUser.create({ data: { blockerId: me.user.id, blockedId: other.user.id } });
  check((await call(other, "GET", `/playlists/${pl.id}`)).status === 404, "blocked people can't open it");
  check((await call(other, "GET", `/playlists/u/${me.user.username}`)).data.playlists?.length === 0, "or see it on the profile");
  await db.blockedUser.deleteMany({ where: { blockerId: me.user.id, blockedId: other.user.id } });

  check((await call(me, "DELETE", `/playlists/${pl.id}`)).status === 200 && (await db.video.count({ where: { id: b.id } })) === 1, "deleting a playlist keeps its videos");

  // ---- Scheduled posts ----
  const photo = async () => {
    const slot = await call(me, "POST", "/uploads/direct", { kind: "image", contentType: "image/png", count: 1 });
    const u = slot.data.uploads[0];
    await fetch(u.uploadUrl, { method: "PUT", headers: { "content-type": "image/png" }, body: new Uint8Array([1, 2, 3]) });
    return u.publicUrl;
  };
  const inAnHour = new Date(Date.now() + 3600_000).toISOString();
  const base = { postType: "photo", privacy: "everyone", status: "published" };
  check((await post(me, { ...base, photoUrls: await photo(), scheduledFor: "tomorrow" })).status === 422, "a made-up time is refused");
  check((await post(me, { ...base, photoUrls: await photo(), scheduledFor: new Date(Date.now() + 60 * 86400_000).toISOString() })).status === 422, "more than 30 days ahead is refused");
  const sched = await post(me, { ...base, caption: `later ${tag} @${other.user.username}`, photoUrls: await photo(), scheduledFor: inAnHour });
  const sv = sched.data.video;
  if (sv) madeVideos.push(sv.id);
  check(sched.status === 201 && sv?.status === "scheduled" && sv?.scheduledFor === inAnHour, "schedule a post");
  const late = await post(me, { ...base, caption: "late", photoUrls: await photo(), scheduledFor: new Date(Date.now() - 60_000).toISOString() });
  madeVideos.push(late.data.video.id);
  check(late.data.video?.status === "published" && late.data.video?.scheduledFor === null, "a time that passed during the upload posts now");

  check((await call(other, "GET", `/videos/${sv.id}`)).status === 404 && (await call(me, "GET", `/videos/${sv.id}`)).status === 200, "only you can open it before then");
  check(!(await call(me, "GET", `/users/${me.user.username}/videos`)).data.videos?.some((v) => v.id === sv.id), "it isn't on the profile yet");
  check((await call(me, "GET", "/scheduled-posts")).data.videos?.some((v) => v.id === sv.id), "your scheduled list has it");
  check(!(await call(other, "GET", "/scheduled-posts")).data.videos?.some((v) => v.id === sv.id), "nobody else's does");
  check((await call(null, "GET", "/scheduled-posts")).status === 401, "the list needs sign-in");
  const mentions = () => db.notification.count({ where: { recipientId: other.user.id, type: "mention", videoId: sv.id } });
  check((await mentions()) === 0, "mentioned people aren't told yet");

  const later = new Date(Date.now() + 7200_000).toISOString();
  check((await call(other, "PATCH", `/scheduled-posts/${sv.id}`, { scheduledFor: later })).status === 404, "others can't change the time");
  check((await call(me, "PATCH", `/scheduled-posts/${sv.id}`, { scheduledFor: new Date(Date.now() - 1000).toISOString() })).status === 422, "the new time must be in the future");
  check((await call(me, "PATCH", `/scheduled-posts/${sv.id}`, { scheduledFor: later })).data.scheduledFor === later, "change the time");
  check((await call(me, "POST", `/scheduled-posts/${sv.id}/publish`)).data.status === "published", "post it now instead");
  check((await call(me, "GET", `/users/${me.user.username}/videos`)).data.videos?.some((v) => v.id === sv.id), "then it's on the profile");
  check((await mentions()) === 1, "and mentioned people are told, once");
  check((await call(me, "POST", `/scheduled-posts/${sv.id}/publish`)).status === 404, "it can't be posted twice");

  // A direct video upload waits for Cloudflare first, then for its time.
  const link = (await call(me, "POST", "/uploads/direct", { kind: "video" })).data;
  const file = new FormData();
  file.append("file", new Blob([new Uint8Array(10)], { type: "video/mp4" }), "v.mp4");
  await fetch(link.uploadUrl, { method: "POST", body: file });
  const vid = await post(me, { postType: "video", status: "published", streamUid: link.uid, scheduledFor: inAnHour });
  madeVideos.push(vid.data.video.id);
  check(vid.data.video?.status === "processing", "a scheduled video encodes first");
  check((await call(other, "GET", `/videos/${vid.data.video.id}`)).status === 404, "and is hidden meanwhile");
  check((await call(me, "GET", "/scheduled-posts")).data.videos?.some((v) => v.id === vid.data.video.id), "but is in your scheduled list");
  await fetch(`${CLOUDFLARE}/_test/ready/${link.uid}`);
  check((await call(me, "GET", `/uploads/video/${link.uid}`)).data.status === "scheduled", "once encoded it waits for its time");

  if (process.env.EXPECT_TIMER === "1") {
    const from = new Date();
    await db.video.update({ where: { id: vid.data.video.id }, data: { scheduledFor: from } });
    let row;
    for (let i = 0; i < 45; i++) {
      row = await db.video.findUnique({ where: { id: vid.data.video.id } });
      if (row.status === "published") break;
      await sleep(1000);
    }
    check(row.status === "published" && row.createdAt >= from && row.scheduledFor === null, "the timer posts it when its time comes, as a new post");
  }

  // ---- Photo and sticker comments ----
  const slot = await call(other, "POST", "/uploads/direct", { kind: "comment", contentType: "image/png" });
  check(slot.status === 200 && slot.data.publicUrl?.includes(`/comments/${other.user.id}/`), "get a link for a comment photo");
  check((await call(other, "POST", "/uploads/direct", { kind: "comment", contentType: "video/mp4" })).status === 415, "only pictures");
  await fetch(slot.data.uploadUrl, { method: "PUT", headers: { "content-type": "image/png" }, body: new Uint8Array([1, 2, 3]) });
  const at = `/videos/${a.id}/comments`;
  const pic = await call(other, "POST", at, { text: "", photoUrl: slot.data.publicUrl });
  check(pic.status === 201 && pic.data.comment?.photoUrl === slot.data.publicUrl, "comment with just a photo");
  const note = await db.notification.findFirst({ where: { recipientId: me.user.id, videoId: a.id, type: "comment" }, orderBy: { createdAt: "desc" } });
  check(note?.commentText === "sent a photo", "the creator is told it's a photo");
  check((await call(me, "POST", at, { text: "mine", photoUrl: slot.data.publicUrl })).status === 422, "someone else's upload is refused");
  check((await call(other, "POST", at, { text: "x", photoUrl: "https://evil.example/x.png" })).status === 422, "a picture from another site is refused");
  const st = await call(other, "POST", at, { text: "wow", sticker: "tashi-delek" });
  check(st.status === 201 && st.data.comment?.sticker === "tashi-delek" && st.data.comment?.text === "wow", "comment with a sticker and words");
  check((await call(other, "POST", at, { text: "", sticker: "nope" })).status === 422, "an unknown sticker is refused");
  check((await call(other, "POST", at, { text: "" })).status === 422, "an empty comment is still refused");
  const list = (await call(null, "GET", at)).data.comments ?? [];
  check(list.some((x) => x.photoUrl) && list.some((x) => x.sticker === "tashi-delek"), "everyone sees them");
  await call(other, "DELETE", `/comments/${pic.data.comment.id}`);
  const after = (await call(null, "GET", at)).data.comments?.find((x) => x.id === pic.data.comment.id);
  const objects = await json(await fetch(`${CLOUDFLARE}/_test/objects`));
  check(!after?.photoUrl && !Object.keys(objects).some((k) => slot.data.publicUrl.endsWith(k)), "deleting the comment deletes the photo");
} finally {
  await db.playlist.deleteMany({ where: { id: { in: madePlaylists } } });
  await db.video.deleteMany({ where: { id: { in: madeVideos } } });
  await db.$disconnect();
}

if (failed) {
  console.error(`\n${failed} check(s) failed`);
  process.exit(1);
}
console.log("\nAll playlist, schedule and comment checks passed.");
