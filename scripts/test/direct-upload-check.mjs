// Checks Phase 4 direct uploads end to end against a running website, using
// scripts/test/fake-cloudflare.mjs as Cloudflare Stream and R2.
//   WEBSITE=http://localhost:3000 CLOUDFLARE=http://localhost:54322 node scripts/test/direct-upload-check.mjs
const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const CF = process.env.CLOUDFLARE || "http://localhost:54322";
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
const { auth, user } = await signIn("demo@fliq.app");
const other = await signIn("ava@fliq.app");
const api = (path, init = {}, who = auth) => fetch(`${WEBSITE}/api${path}`, { ...init, headers: { ...who, ...init.headers } });
const post = (path, body, who) => api(path, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(body) }, who);

const flags = await json(await api("/uploads/direct"));
check(flags.video === true && flags.image === true, "server reports direct uploads switched on");

// Video: straight to Stream, post waits as processing, goes live when encoded.
const up = await json(await post("/uploads/direct", { kind: "video" }));
check(Boolean(up.uploadUrl && up.uid), "gets a one-time Stream upload link");
const file = new FormData();
file.append("file", new Blob([new Uint8Array(4096)], { type: "video/mp4" }), "clip.mp4");
check((await fetch(up.uploadUrl, { method: "POST", body: file })).ok, "the video uploads straight to Stream");

const someone = other.user?.username;
const form = new FormData();
form.append("postType", "video");
form.append("streamUid", up.uid);
form.append("caption", `Direct upload test @${someone} #directupload`);
form.append("duration", "12");
const created = await api("/videos", { method: "POST", body: form });
const createdBody = await json(created);
check(created.status === 201, `the post is created from the Stream id (${created.status})`);
const videoId = createdBody.video?.id;

const again = new FormData();
again.append("postType", "video");
again.append("streamUid", up.uid);
check((await api("/videos", { method: "POST", body: again })).status === 409, "the same upload can't be posted twice");

const stolen = new FormData();
stolen.append("postType", "video");
stolen.append("streamUid", up.uid);
check((await api("/videos", { method: "POST", body: stolen }, other.auth)).status === 422, "someone else can't post your upload");

const before = await json(await api(`/uploads/video/${up.uid}`));
check(before.status === "processing", "it waits as processing while Stream encodes");
const hidden = await json(await api(`/users/${user.username}/videos`));
check(!(hidden.videos || []).some((v) => v.id === videoId), "a processing post isn't shown yet");

await fetch(`${CF}/_test/ready/${up.uid}`);
const after = await json(await api(`/uploads/video/${up.uid}`));
check(after.status === "published", "it goes live once Stream has encoded it");
const shown = await json(await api(`/users/${user.username}/videos`));
const live = (shown.videos || []).find((v) => v.id === videoId);
check(Boolean(live?.hlsUrl?.includes(up.uid)), "the live post plays from Stream");
check(Boolean(live?.videoUrl?.endsWith("default.mp4")), "and has an MP4 copy for downloads and sounds");

// Safety net when the uploader leaves before Stream is done (Admin → Services).
async function waitingUpload(caption) {
  const slot = await json(await post("/uploads/direct", { kind: "video" }));
  const f = new FormData();
  f.append("file", new Blob([new Uint8Array(2048)], { type: "video/mp4" }), "clip.mp4");
  await fetch(slot.uploadUrl, { method: "POST", body: f });
  const fd = new FormData();
  fd.append("postType", "video");
  fd.append("streamUid", slot.uid);
  fd.append("caption", caption);
  fd.append("duration", "5");
  const made = await json(await api("/videos", { method: "POST", body: fd }));
  return { uid: slot.uid, id: made.video?.id };
}
const statusOf = async (uid) => (await json(await api(`/uploads/video/${uid}`))).status;

// The webhook without a signing secret is only a hint: a fake "ready" call for
// a video Stream hasn't finished changes nothing; a real one publishes it.
const hinted = await waitingUpload("Webhook test");
const hook = (uid) =>
  fetch(`${WEBSITE}/api/webhooks/stream`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ uid, readyToStream: true, playback: { hls: "https://evil.example/x.m3u8" } }),
  });
await hook(hinted.uid);
check((await statusOf(hinted.uid)) === "processing", "a fake 'ready' call doesn't publish a video Stream hasn't finished");
await fetch(`${CF}/_test/ready/${hinted.uid}`);
check((await hook(hinted.uid)).ok, "Stream's webhook call is accepted");
const hintedVideo = (await json(await api(`/users/${user.username}/videos`))).videos?.find((v) => v.id === hinted.id);
check(Boolean(hintedVideo?.hlsUrl?.includes(hinted.uid)), "the webhook publishes it, with the address read back from Stream");

// Admin → Services → Cloudflare Stream → "Check it works" connects the webhook
// and finishes posts left waiting after the uploader closed the page.
const left = await waitingUpload("Left behind");
await fetch(`${CF}/_test/ready/${left.uid}`);
const tested = await json(await post("/admin/services/test", { id: "cloudflare" }));
check(tested.ok === true && /webhook is connected/.test(tested.message || ""), `the Stream check connects the webhook (${tested.message})`);
check(/went live/.test(tested.message || ""), "and publishes videos that were left waiting");
const registered = await json(await fetch(`${CF}/_test/webhook`));
check(registered.url === `${process.env.NEXT_PUBLIC_APP_URL || "http://localhost:3000"}/api/webhooks/stream`, "Cloudflare now calls this site's webhook");
const leftShown = (await json(await api(`/users/${user.username}/videos`))).videos || [];
check(leftShown.some((v) => v.id === left.id), "the left-behind post is live");

const notes = await json(await api("/notifications", {}, other.auth));
check(JSON.stringify(notes).includes(videoId), "the @mention is notified when it goes live");

// Photos: signed PUTs straight to R2.
const signed = await json(await post("/uploads/direct", { kind: "image", contentType: "image/jpeg", count: 2 }));
check(signed.uploads?.length === 2, "gets two signed R2 upload links");
let putOk = true;
for (const s of signed.uploads || []) {
  const r = await fetch(s.uploadUrl, { method: "PUT", headers: { "content-type": "image/jpeg" }, body: new Uint8Array(2048) });
  putOk &&= r.ok;
}
check(putOk, "the photos upload straight to R2");
const photoForm = new FormData();
photoForm.append("postType", "photo");
photoForm.append("caption", "Direct photos");
for (const s of signed.uploads || []) photoForm.append("photoUrls", s.publicUrl);
const photoPost = await api("/videos", { method: "POST", body: photoForm });
const photoBody = await json(photoPost);
check(photoPost.status === 201 && photoBody.video?.photos?.length === 2, "a photo post is made from the R2 addresses");

const foreign = new FormData();
foreign.append("postType", "photo");
foreign.append("photoUrls", "https://example.com/evil.jpg");
check((await api("/videos", { method: "POST", body: foreign })).status === 422, "outside picture addresses are refused");
const othersPhoto = new FormData();
othersPhoto.append("postType", "photo");
othersPhoto.append("photoUrls", signed.uploads?.[0]?.publicUrl ?? "");
check((await api("/videos", { method: "POST", body: othersPhoto }, other.auth)).status === 422, "someone else's picture can't be reused");

// Files the website itself sends to R2 (gift files, avatars, sounds).
const service = await json(await post("/admin/services/test", { id: "r2" }));
check(service.ok === true, `the website can store a file in R2 itself (${service.message ?? service.error})`);

// A gift video too big for one request goes up in parts (Admin → Gifts).
const box = (type, ...inside) => {
  const body = Buffer.concat(inside);
  const head = Buffer.alloc(8);
  head.writeUInt32BE(body.length + 8);
  head.write(type, 4, "latin1");
  return Buffer.concat([head, body]);
};
const giftVideo = (width, height) => {
  const tkhd = Buffer.alloc(84);
  tkhd.writeUInt32BE(width * 65536, 76);
  tkhd.writeUInt32BE(height * 65536, 80);
  return Buffer.concat([box("ftyp", Buffer.from("isom0000")), box("moov", box("trak", box("tkhd", tkhd))), box("mdat", Buffer.alloc(5 * 1024 * 1024, 7))]);
};
const PART = 4 * 1024 * 1024;
const sendParts = async (gift, id, skip = -1) => {
  const parts = Math.ceil(gift.length / PART);
  for (let i = 0; i < parts; i++) {
    if (i === skip) continue;
    const r = await api(`/admin/gifts/upload/parts?id=${id}&part=${i}`, { method: "PUT", body: gift.subarray(i * PART, (i + 1) * PART) });
    if (!r.ok) return r;
  }
  return post("/admin/gifts/upload/parts", { id, parts });
};
const gift = giftVideo(1296, 1536);
const joined = await sendParts(gift, "test-gift-parts-0001");
const joinedUrl = (await json(joined)).url;
const back = joinedUrl ? Buffer.from(await (await fetch(joinedUrl)).arrayBuffer()) : Buffer.alloc(0);
check(joined.ok && back.equals(gift), `a big gift video goes up in parts and comes back whole (${joined.status})`);
check((await sendParts(giftVideo(1920, 1080), "test-gift-parts-0002")).status === 422, "an ordinary video is refused as a gift");
check((await sendParts(gift, "test-gift-parts-0003", 1)).status === 409, "a missing part is noticed");
const leftParts = Object.keys(await json(await fetch(`${CF}/_test/objects`))).filter((k) => k.startsWith("gifts/parts/"));
check(leftParts.length === 0, "no parts are left behind");
const notAdmin = await api("/admin/gifts/upload/parts?id=test-gift-parts-0004&part=0", { method: "PUT", body: "x" }, other.auth);
check(notAdmin.status === 403, "only admins can upload gifts");

if (failed) {
  console.error(`\n${failed} direct upload check(s) failed`);
  process.exit(1);
}
console.log("\nDirect upload checks passed");
