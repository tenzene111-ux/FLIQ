// Checks FLIQ DNA against a running website or API: where videos come from
// (family tree, history the database won't let anyone change), the owner's
// remix rights and "ask first" requests, credits and agreed shares, gifts
// split by those shares, source links, and copyright claims and disputes.
//   WEBSITE=http://localhost:3000 node scripts/test/dna-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

// Sign-in allows 20 tries a minute from one address, and CI runs several
// check scripts back to back, so wait and retry when it says "slow down".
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
  throw new Error(`Sign-in kept being rate limited for ${identifier}`);
}
const creator = await signIn("demo@fliq.app"); // makes the original
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const liam = await signIn("liam@fliq.app");
const team = await signIn("team@fliq.app"); // FLIQ's team (admin)
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};

const MP4 = Buffer.from("000000186674797069736f6d0000020069736f6d69736f32", "hex");
async function post(who, caption, extra = {}) {
  const form = new FormData();
  form.set("postType", "video");
  form.set("caption", caption);
  form.set("duration", "12");
  form.set("status", "published");
  for (const [k, v] of Object.entries(extra)) form.set(k, v);
  form.set("video", new Blob([MP4], { type: "video/mp4" }), "clip.mp4");
  const res = await fetch(`${WEBSITE}/api/videos`, { method: "POST", headers: who.auth, body: form });
  return { status: res.status, data: await json(res) };
}
const dna = async (who, id) => (await call(who, "GET", `/videos/${id}/dna`)).data.dna;
const tag = Date.now().toString(36);

// --- Origin, tree and history -------------------------------------------
const original = (await post(creator, `DNA original ${tag}`)).data.video;
check(!!original?.id, "an original posts");
let d = await dna(null, original.id);
check(d?.origin.kind === "original" && d.history[0]?.type === "created", "signed out: an original's DNA shows where it starts");
check(d?.verify.ok === true && d.verify.lines >= 1, "its history checks out");
check(d?.split === null && d.credits.length === 0, "gift shares stay private to the people in them");
check(d?.link.endsWith(`/video/${original.id}`) && d.creditText.includes(`@${creator.user.username}`), "attribution link and credit text");

const duet = await post(noah, `DNA duet ${tag}`, { duetOfId: original.id });
check(duet.status === 201 && duet.data.video?.duetOf?.id === original.id, "anyone can duet while remixes are open");
d = await dna(null, duet.data.video.id);
check(d?.origin.kind === "duet" && d.origin.parent?.id === original.id, "the duet's DNA names the original");
check(d?.tree.rootId === original.id && d.tree.nodes.some((n) => n.id === duet.data.video.id && n.parentId === original.id), "family tree from the original down to the duet");
const remixedLine = (await dna(null, original.id)).history.find((h) => h.type === "remixed");
check(remixedLine?.data.childVideoId === duet.data.video.id, "the original's history notes the duet");

// --- Rights and "ask first" ------------------------------------------------
check((await call(noah, "PUT", `/videos/${original.id}/dna/rights`, { remixPolicy: "off" })).status === 404, "only the owner changes rights");
const rights = await call(creator, "PUT", `/videos/${original.id}/dna/rights`, { remixPolicy: "approval", remixSharePct: 20 });
check(rights.status === 200 && rights.data.changes?.remixPolicy?.to === "approval", "owner switches remixes to ask first");
check((await dna(null, original.id)).history.some((h) => h.type === "permissions"), "the change is in the history");
const blockedStitch = await post(ava, `DNA stitch ${tag}`, { stitchOfId: original.id });
check(blockedStitch.status === 403, "a stitch without the owner's OK is refused");
check((await dna(ava, original.id)).remix.find((r) => r.kind === "stitch")?.state === "ask", "ava is told to ask first");
check((await call(ava, "POST", `/videos/${original.id}/dna/remix-requests`, { kind: "nope" })).status === 422, "unknown remix kind refused");
const ask = await call(ava, "POST", `/videos/${original.id}/dna/remix-requests`, { kind: "stitch", note: "Love this, can I stitch it?" });
check(ask.status === 201 && ask.data.request?.sharePct === 20, "ava asks; the owner's usual share is offered");
check((await call(ava, "POST", `/videos/${original.id}/dna/remix-requests`, { kind: "stitch" })).status === 409, "asking twice is refused");
const incoming = await call(creator, "GET", "/dna/remix-requests?box=incoming");
check((incoming.data.requests ?? []).some((r) => r.id === ask.data.request.id), "the owner sees the request");
check((await call(noah, "POST", `/dna/remix-requests/${ask.data.request.id}/decide`, { approve: true })).status === 404, "only the owner answers it");
const yes = await call(creator, "POST", `/dna/remix-requests/${ask.data.request.id}/decide`, { approve: true, sharePct: 20 });
check(yes.data.request?.status === "approved", "owner says yes with a 20% share");
check((await dna(ava, original.id)).remix.find((r) => r.kind === "stitch")?.state === "approved", "ava sees the OK");
const stitch = await post(ava, `DNA stitch ${tag}`, { stitchOfId: original.id });
check(stitch.status === 201 && stitch.data.video?.stitchOf?.id === original.id, "with the OK, ava's stitch posts");
const used = await db.remixRequest.findUnique({ where: { id: ask.data.request.id } });
check(used?.status === "used" && used.usedVideoId === stitch.data.video.id, "the OK is used up by that stitch");
const stitchId = stitch.data.video.id;

// --- Credits and agreed shares --------------------------------------------
const inv = await call(ava, "POST", `/videos/${stitchId}/dna/contributors`, { username: noah.user.username, role: "editor", sharePct: 30 });
check(inv.status === 201, "owner credits noah as editor with 30%");
check((await call(ava, "POST", `/videos/${stitchId}/dna/contributors`, { username: liam.user.username, role: "music", sharePct: 50 })).status === 422,
  "shares can't leave the owner under 10% (20% original + 30% + 50%)");
check((await call(noah, "POST", `/videos/${stitchId}/dna/contributors`, { username: liam.user.username, role: "music" })).status === 404, "only the owner credits people");
d = await dna(null, stitchId);
check(!d.credits.some((c) => c.user.id === noah.user.id), "an unanswered credit isn't public");
check((await call(liam, "POST", `/videos/${stitchId}/dna/contributors/${noah.user.id}/answer`, { accept: true })).status === 403, "only noah can answer his credit");
check((await call(noah, "POST", `/videos/${stitchId}/dna/contributors/${noah.user.id}/answer`, { accept: true })).data.status === "accepted", "noah accepts");
check((await call(ava, "DELETE", `/videos/${stitchId}/dna/contributors/${noah.user.id}`)).status === 409, "the owner can't take back an accepted credit");
d = await dna(null, stitchId);
check(d.credits.some((c) => c.user.id === noah.user.id && c.role === "editor" && c.sharePct === null), "accepted credit is public, its share isn't");
const owner = await dna(ava, stitchId);
const pct = Object.fromEntries((owner.split ?? []).map((p) => [p.reason, p.pct]));
check(pct.owner === 50 && pct.contributor === 30 && pct.original === 20, "split: owner 50%, noah 30%, original's owner 20%");
const changed = await call(ava, "PATCH", `/videos/${stitchId}/dna/contributors/${noah.user.id}`, { sharePct: 25 });
check(changed.data.changed === true && (await db.videoContributor.findFirst({ where: { videoId: stitchId, userId: noah.user.id } }))?.status === "invited",
  "changing an agreed share sends it back for noah's OK");
await call(noah, "POST", `/videos/${stitchId}/dna/contributors/${noah.user.id}/answer`, { accept: true });

// --- Gifts split by the agreed shares --------------------------------------
const gifts = (await call(liam, "GET", "/gifts")).data.gifts ?? [];
const gift = [...gifts].sort((a, b) => a.coinCost - b.coinCost)[0];
const wallets = async () =>
  Object.fromEntries(
    await Promise.all([liam, ava, noah, creator].map(async (p) => [p.user.username, await db.userWallet.findUnique({ where: { userId: p.user.id } })])),
  );
await call(liam, "GET", "/wallet");
const before = await wallets();
check((await call(ava, "POST", `/videos/${stitchId}/dna/gift`, { giftId: gift.id })).status === 400, "no gifting your own video");
const rid = `dna-${tag}-gift1`;
const sent = await call(liam, "POST", `/videos/${stitchId}/dna/gift`, { giftId: gift.id, quantity: 10, requestId: rid });
check(sent.status === 201, "liam gifts the stitch");
const again = await call(liam, "POST", `/videos/${stitchId}/dna/gift`, { giftId: gift.id, quantity: 10, requestId: rid });
check(again.data.duplicate === true, "a retried gift isn't charged twice");
const after = await wallets();
const diamonds = sent.data.transaction?.diamondAmount ?? 0;
const got = (u) => (after[u]?.diamonds ?? 0) - (before[u]?.diamonds ?? 0);
check((before[liam.user.username]?.balance ?? 0) - (after[liam.user.username]?.balance ?? 0) === gift.coinCost * 10, "liam pays once");
check(got(noah.user.username) === Math.floor((diamonds * 25) / 100) && got(creator.user.username) === Math.floor((diamonds * 20) / 100),
  "noah gets 25% and the original's owner 20% of the diamonds");
check(got(ava.user.username) === diamonds - Math.floor((diamonds * 25) / 100) - Math.floor((diamonds * 20) / 100), "the owner gets the rest");
const shares = await db.revenueShare.findMany({ where: { giftTransactionId: sent.data.transaction.id } });
check(shares.length === 3 && shares.reduce((a, s) => a + s.diamonds, 0) === diamonds, "every part of the gift is recorded");
const earn = await call(ava, "GET", `/videos/${stitchId}/dna/earnings`);
check(earn.data.earnings?.gifts === 1 && earn.data.earnings.people.length === 3, "the owner sees who earned what");
check((await call(liam, "GET", `/videos/${stitchId}/dna/earnings`)).status === 403, "others can't see the earnings");
check((await call(noah, "GET", `/videos/${stitchId}/dna/earnings`)).data.earnings?.people.length === 1, "noah sees only his part");

// --- Source links ----------------------------------------------------------
check((await call(ava, "POST", `/videos/${stitchId}/dna/attributions`, { label: "Beat", url: "javascript:alert(1)" })).status === 422, "only web links");
check((await call(noah, "POST", `/videos/${stitchId}/dna/attributions`, { label: "Beat", url: "https://example.com/beat" })).status === 404, "only the owner adds links");
const link = await call(ava, "POST", `/videos/${stitchId}/dna/attributions`, { label: "Beat by a friend", url: "https://example.com/beat" });
check(link.status === 201, "owner adds a source link");
d = await dna(null, stitchId);
check(d.attributions.some((a) => a.url === "https://example.com/beat"), "the link shows to everyone");
check(d.creditText.includes(`stitch of @${creator.user.username}`) && d.creditText.includes(`@${noah.user.username}`), "credit text names the original and noah");

// --- History can't be changed ---------------------------------------------
let refused = 0;
await db.$executeRawUnsafe(`UPDATE "LineageEvent" SET type = 'created' WHERE "videoId" = $1`, stitchId).catch(() => refused++);
await db.$executeRawUnsafe(`DELETE FROM "LineageEvent" WHERE "videoId" = $1`, stitchId).catch(() => refused++);
check(refused === 2, "the database refuses to change or delete history");
await db.lineageEvent.create({ data: { videoId: stitchId, type: "created", data: { kind: "original" }, seq: 1, hash: "fake", prevHash: "fake" } });
const forged = await db.lineageEvent.findFirst({ where: { videoId: stitchId }, orderBy: { seq: "desc" } });
check(forged.seq > 1 && forged.hash !== "fake", "a line written directly still gets its real number and hash");
const verify = await call(null, "GET", `/videos/${stitchId}/dna/verify`);
check(verify.data.verify?.ok === true, "the history still checks out");

// --- Copyright claims and disputes ----------------------------------------
const copied = (await post(noah, `DNA copy ${tag}`)).data.video;
check((await call(noah, "POST", `/videos/${copied.id}/dna/claims`, { description: "x".repeat(30), originalUrl: "https://example.com", confirm: true })).status === 422,
  "no claiming your own video");
check((await call(liam, "POST", `/videos/${copied.id}/dna/claims`, { description: "too short", originalUrl: "https://example.com", confirm: true })).status === 422,
  "a claim needs a real description");
check((await call(liam, "POST", `/videos/${copied.id}/dna/claims`, { description: "This is my dance routine from my channel.", originalVideoId: original.id, confirm: true })).status === 403,
  "you can only point to an original you posted");
const claim = await call(liam, "POST", `/videos/${copied.id}/dna/claims`, {
  description: "This is my dance routine, copied from my channel.",
  originalUrl: "https://example.com/my-dance",
  confirm: true,
});
check(claim.status === 201 && claim.data.claim?.status === "open", "liam opens a claim");
check((await call(liam, "POST", `/videos/${copied.id}/dna/claims`, { description: "This is my dance routine again, copied.", originalUrl: "https://example.com", confirm: true })).status === 409,
  "one open claim per person");
check((await dna(noah, copied.id)).claims.some((c) => c.id === claim.data.claim.id), "the owner sees the claim");
check(((await dna(ava, copied.id)).claims ?? []).length === 0, "others don't");
check((await call(noah, "GET", "/dna/claims?box=against")).data.claims?.some((c) => c.id === claim.data.claim.id), "it's in the owner's claims list");
check((await call(noah, "POST", `/dna/claims/${claim.data.claim.id}/counter`, { text: "I made this routine myself last year." })).data.status === "countered", "the owner answers");
check((await call(noah, "POST", `/admin/dna/claims/${claim.data.claim.id}/resolve`, { decision: "rejected" })).status === 403, "only FLIQ's team decides");
const queue = await call(team, "GET", "/admin/dna/claims");
check(queue.data.claims?.some((c) => c.id === claim.data.claim.id && c.counterText), "the team sees both sides");
const upheld = await call(team, "POST", `/admin/dna/claims/${claim.data.claim.id}/resolve`, { decision: "upheld", note: "Matches the earlier upload." });
check(upheld.data.status === "upheld", "the team upholds it");
check((await db.video.findUnique({ where: { id: copied.id } }))?.status === "removed", "the copied video is taken down");
check((await call(ava, "GET", `/videos/${copied.id}/dna`)).status === 404, "others can't open it now");
d = await dna(liam, copied.id);
check(d?.history.some((h) => h.type === "claim_resolved" && h.data.decision === "upheld"), "the claimant sees the decision in its history");
check((await call(team, "POST", `/admin/dna/claims/${claim.data.claim.id}/resolve`, { decision: "rejected" })).status === 409, "a closed claim stays closed");
const note = await db.notification.findFirst({ where: { recipientId: noah.user.id, type: "dna", videoId: copied.id }, orderBy: { createdAt: "desc" } });
check(!!note?.commentText?.includes("taken down"), "the owner is told");

// Withdrawing.
const second = await call(noah, "POST", `/videos/${stitchId}/dna/claims`, { description: "Testing a claim that I then withdraw.", originalUrl: "https://example.com/x", confirm: true });
check((await call(ava, "POST", `/dna/claims/${second.data.claim?.id}/withdraw`)).status === 404, "the video's owner can't withdraw someone's claim");
const third = await call(liam, "POST", `/videos/${stitchId}/dna/claims`, { description: "Testing a claim that I then withdraw.", originalUrl: "https://example.com/x", confirm: true });
check((await call(liam, "POST", `/dna/claims/${third.data.claim?.id}/withdraw`)).data.status === "withdrawn", "the claimant can withdraw");

// Private videos stay private.
const secret = (await post(creator, `DNA secret ${tag}`, { privacy: "onlyMe" })).data.video;
check((await call(noah, "GET", `/videos/${secret.id}/dna`)).status === 404 && (await call(creator, "GET", `/videos/${secret.id}/dna`)).status === 200,
  "a private video's DNA is only for its owner");

await db.$disconnect();
if (failed) {
  console.log(`\n${failed} DNA check(s) failed`);
  process.exit(1);
}
console.log("\nAll DNA checks passed");
