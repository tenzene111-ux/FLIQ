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

async function signIn(identifier) {
  const res = await fetch(`${WEBSITE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
    body: JSON.stringify({ identifier, password: "Password123!" }),
  });
  const data = await json(res);
  return { auth: { authorization: `Bearer ${data.token}` }, user: data.user };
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

if (failed) {
  console.error(`\n${failed} direct upload check(s) failed`);
  process.exit(1);
}
console.log("\nDirect upload checks passed");
