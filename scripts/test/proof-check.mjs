// Checks FLIQ PROOF against a running website or API: credentials FLIQ gives
// from real activity, skills vouched for only by real collaborators, the fraud
// rules (new accounts, vouching for each other, reports), signed public check
// codes that catch edits, share links that show only what was picked and can
// expire or be turned off, privacy on profiles, and the team's decisions.
//   WEBSITE=http://localhost:3000 node scripts/test/proof-check.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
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
  throw new Error(`Sign-in kept being rate limited for ${identifier}`);
}
const holder = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const liam = await signIn("liam@fliq.app");
const team = await signIn("team@fliq.app");
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};
const tag = Date.now().toString(36);
const ids = [holder, noah, ava, liam].map((p) => p.user.id);
const DAY = 24 * 60 * 60 * 1000;

async function clean() {
  await db.credential.deleteMany({ where: { holderId: { in: ids } } });
  await db.proofShare.deleteMany({ where: { ownerId: { in: ids } } });
  await db.proofSettings.deleteMany({ where: { userId: { in: ids } } });
  await db.coProject.deleteMany({ where: { title: { startsWith: "PROOF check" } } });
  await db.blockedUser.deleteMany({ where: { blockerId: liam.user.id, blockedId: holder.user.id } });
}
await clean();
// Seeded accounts are new; the vouching rules need people over 7 days old.
const oldEnough = new Date(Date.now() - 30 * DAY);
await db.user.updateMany({ where: { id: { in: ids } }, data: { createdAt: oldEnough } });
// The holder made a project with noah and ava (not liam).
const project = await db.coProject.create({
  data: {
    ownerId: holder.user.id,
    title: `PROOF check ${tag}`,
    doc: {},
    members: {
      create: [
        { userId: holder.user.id, permission: "owner", status: "active", creditRole: "co_creator" },
        { userId: noah.user.id, permission: "editor", status: "active", creditRole: "camera" },
        { userId: ava.user.id, permission: "editor", status: "active", creditRole: "writer" },
      ],
    },
  },
});

try {
  // --- Credentials FLIQ gives ------------------------------------------------
  check((await call(null, "GET", "/proof/me")).status === 401, "signed out: no credentials page");
  let me = (await call(holder, "GET", "/proof/me")).data;
  const first = me.credentials?.find((c) => c.claims?.rule === "first_video");
  check(!!first && first.status === "active" && first.issuer === "system" && first.visibility === "private", "FLIQ gives a 'First video' achievement from real posts, private by default");
  check(me.credentials.every((c) => typeof c.score === "undefined") && typeof me.score === "undefined", "there is no score anywhere");
  const collabIds = (me.collaborators ?? []).map((c) => c.user.id);
  check(collabIds.includes(noah.user.id) && collabIds.includes(ava.user.id) && !collabIds.includes(liam.user.id), "collaboration history lists only people they really made something with");

  let v = await call(null, "GET", `/proof/verify/${first.code}`);
  check(v.status === 200 && v.data.valid === true && v.data.holder?.username === holder.user.username, "anyone with the code can check it's real");
  check(!("email" in (v.data.holder ?? {})), "the check page shows no private details");
  check(!(await call(null, "GET", `/proof/users/${holder.user.username}`)).data.credentials?.some((c) => c.id === first.id), "a private credential isn't on the profile");
  check((await call(holder, "PATCH", `/proof/credentials/${first.id}`, { visibility: "public" })).status === 200, "the holder makes it public");
  check((await call(null, "GET", `/proof/users/${holder.user.username}`)).data.credentials?.some((c) => c.id === first.id), "now it shows on the profile");
  check((await call(noah, "PATCH", `/proof/credentials/${first.id}`, { visibility: "private" })).status === 404, "only the holder can change who sees it");

  // Signatures catch edits made behind FLIQ's back.
  await db.credential.update({ where: { id: first.id }, data: { title: "First 1,000 videos" } });
  v = await call(null, "GET", `/proof/verify/${first.code}`);
  check(v.data.valid === false && v.data.status === "tampered", "an edited credential fails the check");
  await db.credential.update({ where: { id: first.id }, data: { title: "First video" } });
  check((await call(null, "GET", `/proof/verify/${first.code}`)).data.valid === true, "put back, it checks out again");

  // --- Skills vouched for by real collaborators ------------------------------------
  const skillTitle = `Video editing ${tag}`;
  check((await call(holder, "POST", "/proof/skills", { title: skillTitle, ask: [liam.user.username] })).status === 403, "you can't ask someone you never worked with");
  check((await call(holder, "POST", "/proof/skills", { title: skillTitle, ask: [holder.user.username] })).status === 400, "you can't vouch for yourself");
  const made = await call(holder, "POST", "/proof/skills", { title: skillTitle, detail: "Cuts and colour", ask: [noah.user.username, ava.user.username] });
  const skill = made.data.credential;
  check(made.status === 201 && skill.status === "pending" && skill.asked.length === 2, "asking two collaborators to vouch for a skill");
  check((await call(holder, "POST", "/proof/skills", { title: skillTitle.toUpperCase(), ask: [noah.user.username] })).status === 409, "the same skill can't be listed twice");
  v = await call(null, "GET", `/proof/verify/${skill.code}`);
  check(v.data.valid === false && v.data.status === "pending" && !v.data.credential, "a skill nobody vouched for yet checks as not verified, with no details");
  check(!(await call(null, "GET", `/proof/users/${holder.user.username}`)).data.credentials?.some((c) => c.id === skill.id), "unverified skills stay off the profile");
  check((await call(noah, "GET", "/proof/me")).data.askedOfMe?.some((a) => a.credentialId === skill.id), "the people asked see the request");
  check((await call(liam, "POST", `/proof/credentials/${skill.id}/vouch`, {})).status === 403, "someone not asked can't vouch");

  await db.user.update({ where: { id: noah.user.id }, data: { createdAt: new Date() } });
  check((await call(noah, "POST", `/proof/credentials/${skill.id}/vouch`, {})).status === 403, "fraud rule: brand-new accounts can't vouch");
  await db.user.update({ where: { id: noah.user.id }, data: { createdAt: oldEnough } });

  let r = await call(noah, "POST", `/proof/credentials/${skill.id}/vouch`, { note: "Edited our beach film" });
  check(r.status === 200 && r.data.status === "pending", "one vouch isn't enough yet");
  check((await call(noah, "POST", `/proof/credentials/${skill.id}/vouch`, {})).status === 409, "nobody vouches twice");
  r = await call(ava, "POST", `/proof/credentials/${skill.id}/vouch`, {});
  check(r.status === 200 && r.data.status === "active", "a second collaborator's vouch verifies the skill");
  v = await call(null, "GET", `/proof/verify/${skill.code}`);
  const years = (new Date(v.data.credential?.expiresAt) - Date.now()) / (365 * DAY);
  check(v.data.valid === true && v.data.credential.vouchedBy.length === 2 && years > 2.9 && years < 3.1, "verified skills are signed, show who vouched, and expire after 3 years");
  check((await call(null, "GET", `/proof/users/${holder.user.username}`)).data.credentials?.some((c) => c.id === skill.id), "the verified skill shows on the profile");

  check((await call(noah, "DELETE", `/proof/credentials/${skill.id}/vouch`)).status === 200, "a voucher can take their vouch back");
  check((await call(null, "GET", `/proof/verify/${skill.code}`)).data.valid === false, "with one vouch left the skill is no longer verified");
  check((await call(liam, "POST", `/proof/credentials/${skill.id}/decline`)).status === 404, "only people asked can decline");

  // Fraud rule: two people vouching for each other.
  const back = await call(ava, "POST", "/proof/skills", { title: `Writing ${tag}`, ask: [holder.user.username] });
  r = await call(holder, "POST", `/proof/credentials/${back.data.credential?.id}/vouch`, {});
  check(r.status === 200 && r.data.status === "flagged", "fraud rule: vouching back for someone who vouched for you puts it on hold");
  check((await call(noah, "GET", "/proof/admin/flags")).status === 403, "only the FLIQ team sees the flags");
  let flags = (await call(team, "GET", "/proof/admin/flags")).data.flags ?? [];
  const ring = flags.find((f) => f.credential.id === back.data.credential?.id && f.reason === "reciprocal");
  check(!!ring, "the team sees the flag");
  check((await call(team, "POST", `/proof/admin/flags/${ring?.id}`, { decision: "cleared" })).status === 200, "the team clears it");
  check((await db.credential.findUnique({ where: { id: back.data.credential.id } }))?.status === "pending", "cleared, it waits for a second vouch as normal");

  // --- Share links --------------------------------------------------------------
  check((await call(holder, "POST", "/proof/shares", { credentialIds: [skill.id] })).status === 400, "you can't share a credential that isn't verified");
  const sh = await call(holder, "POST", "/proof/shares", { credentialIds: [first.id], includeCollabs: true, label: "For the job", expiresInDays: 7 });
  const token = sh.data.share?.token;
  check(sh.status === 201 && !!token, "the holder makes a share link with what they picked");
  let open = await call(null, "GET", `/proof/share/${token}`);
  check(open.status === 200 && open.data.credentials.length === 1 && open.data.credentials[0].id === first.id, "the link shows only the picked credential");
  check(open.data.collaborators?.some((c) => c.user.id === noah.user.id) && !("email" in open.data.holder), "and their collaborations, with no private details");
  check((await call(holder, "GET", "/proof/me")).data.shares?.find((s) => s.token === token)?.views === 1, "the holder sees how many times it was opened");
  const sh2 = await call(holder, "POST", "/proof/shares", { credentialIds: [first.id] });
  await db.proofShare.update({ where: { id: sh2.data.share.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
  check((await call(null, "GET", `/proof/share/${sh2.data.share.token}`)).status === 410, "an expired link stops working");
  check((await call(noah, "DELETE", `/proof/shares/${sh.data.share.id}`)).status === 404, "only the owner can turn a link off");
  check((await call(holder, "DELETE", `/proof/shares/${sh.data.share.id}`)).status === 200, "the owner turns it off");
  check((await call(null, "GET", `/proof/share/${token}`)).status === 410, "a turned-off link stops working");

  // --- Privacy ------------------------------------------------------------------------
  check((await call(null, "GET", `/proof/users/${holder.user.username}`)).data.collaborators === null, "collaborations are private unless the holder shows them");
  await call(holder, "PATCH", "/proof/settings", { collabVisibility: "public" });
  check((await call(null, "GET", `/proof/users/${holder.user.username}`)).data.collaborators?.length >= 2, "shown publicly when the holder chooses");
  await call(holder, "PATCH", "/proof/settings", { showOnProfile: false });
  check((await call(null, "GET", `/proof/users/${holder.user.username}`)).data.credentials?.length === 0, "the holder can hide all credentials from the profile");
  await call(holder, "PATCH", "/proof/settings", { showOnProfile: true, collabVisibility: "private" });
  await db.blockedUser.create({ data: { blockerId: liam.user.id, blockedId: holder.user.id } });
  check((await call(liam, "GET", `/proof/users/${holder.user.username}`)).status === 404, "blocked people can't see each other's credentials");
  await db.blockedUser.deleteMany({ where: { blockerId: liam.user.id, blockedId: holder.user.id } });

  // --- Reports and revocation ------------------------------------------------------------
  check((await call(holder, "POST", `/proof/credentials/${first.id}/report`, { reason: "Testing my own credential here" })).status === 400, "you can't report your own credential");
  check((await call(noah, "POST", `/proof/credentials/${first.id}/report`, { reason: "short" })).status === 400, "a report needs a reason");
  for (const who of [noah, ava, liam]) await call(who, "POST", `/proof/credentials/${first.id}/report`, { reason: "I don't think this is real at all" });
  check((await call(noah, "POST", `/proof/credentials/${first.id}/report`, { reason: "I don't think this is real at all" })).status === 409, "one open report per person");
  v = await call(null, "GET", `/proof/verify/${first.code}`);
  check(v.data.valid === false && v.data.status === "flagged", "reports from three people put it on hold");
  flags = (await call(team, "GET", "/proof/admin/flags")).data.flags ?? [];
  const rep = flags.find((f) => f.credential.id === first.id);
  check((await call(team, "POST", `/proof/admin/flags/${rep?.id}`, { decision: "upheld", note: "Checked: not real" })).status === 200, "the team upholds the reports");
  v = await call(null, "GET", `/proof/verify/${first.code}`);
  check(v.data.status === "revoked" && v.data.revokedReason === "Checked: not real", "a revoked credential says so and why");
  check((await call(team, "GET", "/proof/admin/flags")).data.flags?.every((f) => f.credential.id !== first.id), "all its reports are closed");
  check((await call(holder, "DELETE", `/proof/credentials/${first.id}`)).status === 400, "FLIQ-given credentials can't be deleted, only hidden");
  check((await call(ava, "DELETE", `/proof/credentials/${back.data.credential.id}`)).status === 200, "people can delete their own skills");

  // --- Achievements from the team ----------------------------------------------------------
  check((await call(noah, "POST", "/proof/admin/achievements", { username: noah.user.username, title: "Self award" })).status === 403, "people can't give themselves achievements");
  const aw = await call(team, "POST", "/proof/admin/achievements", { username: noah.user.username, title: `FLIQ Partner ${tag}`, expiresInDays: 30 });
  check(aw.status === 201 && aw.data.credential.issuer === "team" && aw.data.credential.status === "active", "the team gives an achievement");
  check((await call(null, "GET", `/proof/verify/${aw.data.credential.code}`)).data.valid === true, "it checks out");
  await db.credential.update({ where: { id: aw.data.credential.id }, data: { expiresAt: new Date(Date.now() - 1000) } });
  check((await call(null, "GET", `/proof/verify/${aw.data.credential.code}`)).data.status === "expired", "past its date it shows as expired");
  check((await call(team, "POST", `/proof/admin/credentials/${aw.data.credential.id}/revoke`, { reason: "Partnership ended" })).status === 200, "the team can revoke any credential");
  check((await call(null, "GET", `/proof/verify/${aw.data.credential.code}`)).data.status === "revoked", "revoked shows on the check page");

  // --- Project credentials from CO-CREATE -------------------------------------------------------
  const video = await db.video.findFirst({ where: { userId: holder.user.id, status: "published", NOT: { id: { in: (await db.coProject.findMany({ where: { videoId: { not: null } }, select: { videoId: true } })).map((p) => p.videoId) } } }, select: { id: true } });
  await db.coProject.update({ where: { id: project.id }, data: { status: "published", videoId: video.id } });
  me = (await call(noah, "GET", "/proof/me")).data;
  const proj = me.credentials?.find((c) => c.kind === "project" && c.claims?.projectId === project.id);
  check(!!proj && proj.status === "active" && proj.title.startsWith("Camera on"), "finishing a CO-CREATE project gives each member a project credential with their role");
  await db.coProject.update({ where: { id: project.id }, data: { videoId: null, status: "active" } });
  me = (await call(noah, "GET", "/proof/me")).data;
  check(me.credentials?.find((c) => c.id === proj?.id)?.status === "revoked", "if the project's video goes, its credential is revoked");
} finally {
  await clean();
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ PROOF checks passed");
process.exit(failed ? 1 : 0);
