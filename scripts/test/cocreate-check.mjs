// Checks FLIQ CO-CREATE against a running website or API: shared projects,
// invites and roles, saving the shared edit with version numbers, merging
// changes made at the same time and handing back real conflicts, version
// history and restore, comments, suggestions, agreed gift shares, and
// posting the finished video with everyone credited in FLIQ DNA.
//   WEBSITE=http://localhost:3000 node scripts/test/cocreate-check.mjs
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
const owner = await signIn("demo@fliq.app");
const editor = await signIn("noah@fliq.app");
const commenter = await signIn("ava@fliq.app");
const outsider = await signIn("liam@fliq.app");
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};
const upload = async (who, contentType = "video/mp4") => (await call(who, "POST", "/uploads/direct", { kind: "cocreate", contentType })).data;
const tag = Date.now().toString(36);

// --- A project and its people ---------------------------------------------
check((await call(null, "GET", "/cocreate")).status === 401, "signed out: no shared projects");
const made = await call(owner, "POST", "/cocreate", { title: `Beach film ${tag}` });
const pid = made.data.project?.id;
check(made.status === 201 && made.data.project.me.permission === "owner" && made.data.project.version === 0, "the owner starts a project");
check((await call(outsider, "GET", `/cocreate/${pid}`)).status === 404, "people who aren't in it can't see it");

const inv = await call(owner, "POST", `/cocreate/${pid}/members`, { username: editor.user.username, permission: "editor", creditRole: "camera" });
check(inv.status === 201 && inv.data.project.members.some((m) => m.user.id === editor.user.id && m.status === "invited"), "the owner invites an editor");
await call(owner, "POST", `/cocreate/${pid}/members`, { username: commenter.user.username, permission: "commenter", creditRole: "writer" });
check((await call(editor, "POST", `/cocreate/${pid}/members`, { username: outsider.user.username })).status === 403, "only the owner invites");
let n = await db.notification.findFirst({ where: { recipientId: editor.user.id, coProjectId: pid, type: "cocreate" } });
check(!!n && n.commentText.includes("invited you"), "invited people are told");
const invitedList = (await call(editor, "GET", "/cocreate")).data;
check(invitedList.invites?.some((p) => p.id === pid) && !invitedList.projects?.some((p) => p.id === pid), "the invite waits in their list");
check((await call(editor, "GET", `/cocreate/${pid}/doc`)).status === 403, "they can't open the edit before joining");
check((await call(editor, "POST", `/cocreate/${pid}/join`, { accept: true })).data.project?.me.status === "active", "the editor joins");
await call(commenter, "POST", `/cocreate/${pid}/join`, { accept: true });

// --- The shared edit --------------------------------------------------------
const clip = await upload(owner);
check(typeof clip.publicUrl === "string" && clip.publicUrl.includes("/cocreate/"), "clips upload to the project's folder");
const doc1 = { basePath: clip.publicUrl, baseSeconds: 12, filterId: "none", texts: [{ id: "t1", text: "Hello", x: 0.5, y: 0.3 }], stickers: [] };
let r = await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 0, doc: doc1 });
check(r.status === 200 && r.data.version === 1, "the owner saves the first edit (version 1)");
check((await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 1, doc: { ...doc1, basePath: "/data/phone/clip.mp4" } })).status === 422,
  "a file that wasn't uploaded is refused");
check((await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 1, doc: { ...doc1, basePath: `${clip.publicUrl.split("/cocreate/")[0]}/cocreate/${outsider.user.id}/x.mp4` } })).status === 422,
  "a file from someone outside the project is refused");
check((await call(commenter, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 1, doc: doc1 })).status === 403, "commenters can't edit");
let g = await call(editor, "GET", `/cocreate/${pid}/doc?editing=1`);
check(g.data.version === 1 && g.data.doc?.texts?.[0]?.text === "Hello", "the editor gets the same edit");
check((await call(editor, "GET", `/cocreate/${pid}/doc?since=1`)).data.changed === false, "checking for changes is cheap when nothing changed");
const seen = (await call(owner, "GET", `/cocreate/${pid}/doc`)).data.editingNow ?? [];
check(seen.some((u) => u.id === editor.user.id), "the owner sees who's editing right now");

// Two people change different parts at the same time: both are kept.
r = await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 1, doc: { ...doc1, filterId: "warm" } });
check(r.data.version === 2, "the owner changes the look (version 2)");
r = await call(editor, "PUT", `/cocreate/${pid}/doc`, {
  baseVersion: 1,
  doc: { ...doc1, texts: [...doc1.texts, { id: "t2", text: "Sunset", x: 0.5, y: 0.7 }] },
});
check(r.status === 200 && r.data.merged === true && r.data.version === 3, "the editor's change made at the same time is merged in");
check(r.data.doc?.filterId === "warm" && r.data.doc.texts.length === 2, "the merged edit keeps both people's changes");

// Both change the same text differently: a real conflict comes back.
const cur = (await call(owner, "GET", `/cocreate/${pid}/doc`)).data;
const withText = (t) => ({ ...cur.doc, texts: cur.doc.texts.map((x) => (x.id === "t1" ? { ...x, text: t } : x)) });
r = await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 3, doc: withText("Hi everyone") });
check(r.data.version === 4, "the owner rewrites a text");
r = await call(editor, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 3, doc: withText("Hey there") });
check(r.status === 409 && r.data.conflicts?.[0]?.path === "texts/t1" && r.data.conflicts[0].mine.text === "Hey there" && r.data.conflicts[0].theirs.text === "Hi everyone",
  "editing the same text at the same time comes back as a conflict, with both sides");
check((await call(owner, "GET", `/cocreate/${pid}/doc`)).data.version === 4, "nothing is saved until someone picks");
r = await call(editor, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 3, doc: withText("Hey there"), prefer: "mine" });
check(r.data.version === 5 && r.data.doc.texts.find((x) => x.id === "t1").text === "Hey there", "picking \"keep mine\" saves it");
check((await call(editor, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 9, doc: cur.doc })).status === 409, "a version from the future is refused");

// --- Version history ------------------------------------------------------
const versions = (await call(commenter, "GET", `/cocreate/${pid}/versions`)).data.versions ?? [];
check(versions.length === 6 && versions[0].version === 5 && versions[0].current && versions.at(-1).summary === "Started the project", "everyone sees the version history");
check(versions.find((v) => v.version === 2)?.summary === "Changed the look" && versions.find((v) => v.version === 2)?.author?.id === owner.user.id,
  "each version says what changed and who did it");
check((await call(commenter, "GET", `/cocreate/${pid}/versions/2`)).data.doc?.filterId === "warm", "an old version can be looked at");
check((await call(commenter, "POST", `/cocreate/${pid}/versions/2/restore`)).status === 403, "commenters can't restore");
r = await call(editor, "POST", `/cocreate/${pid}/versions/2/restore`);
check(r.data.version === 6 && r.data.doc.texts.length === 1, "an editor restores version 2 as a new version");
check((await call(owner, "GET", `/cocreate/${pid}/versions`)).data.versions[0].summary === "Restored version 2", "the restore is in the history too");

// --- Comments and suggestions --------------------------------------------
r = await call(commenter, "POST", `/cocreate/${pid}/comments`, { text: "Cut the first second?", atSecond: 1.5 });
check(r.status === 201, "a commenter comments at a moment in the video");
n = await db.notification.findFirst({ where: { recipientId: owner.user.id, coProjectId: pid, commentText: { contains: "Cut the first second" } } });
check(!!n, "the others hear about the comment");
let comments = (await call(owner, "GET", `/cocreate/${pid}/comments`)).data.comments ?? [];
check(comments.length === 1 && comments[0].atSecond === 1.5 && comments[0].version === 6, "comments remember the moment and the version");
check((await call(owner, "POST", `/cocreate/${pid}/comments/${comments[0].id}/resolve`, { resolved: true })).data.resolved === true, "an editor marks it done");
check((await call(outsider, "POST", `/cocreate/${pid}/comments`, { text: "hi" })).status === 404, "outsiders can't comment");

const now = (await call(commenter, "GET", `/cocreate/${pid}/doc`)).data;
r = await call(commenter, "POST", `/cocreate/${pid}/suggestions`, {
  note: "Trim the start",
  baseVersion: now.version,
  doc: { ...now.doc, trimStart: 1 },
});
check(r.status === 201 && r.data.suggestion.summary === "Changed the trim", "a commenter suggests a change");
const sid = r.data.suggestion.id;
await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: now.version, doc: { ...now.doc, stickers: [{ id: "s1", emoji: "🔥", x: 0.2, y: 0.2 }] } });
check((await call(commenter, "POST", `/cocreate/${pid}/suggestions/${sid}/accept`)).status === 403, "commenters can't take suggestions");
r = await call(editor, "POST", `/cocreate/${pid}/suggestions/${sid}/accept`);
check(r.status === 200 && r.data.doc.trimStart === 1 && r.data.doc.stickers.length === 1, "an editor takes it, merged with the change made since");
const sugg = (await call(commenter, "GET", `/cocreate/${pid}/suggestions`)).data.suggestions ?? [];
check(sugg[0]?.status === "accepted" && sugg[0].decidedBy?.id === editor.user.id, "the suggestion shows who took it");
check((await call(owner, "GET", `/cocreate/${pid}/versions`)).data.versions[0].summary.startsWith(`Took @${commenter.user.username}'s suggestion`), "the history credits the suggestion");

// A suggestion that clashes needs a pick.
const now2 = (await call(commenter, "GET", `/cocreate/${pid}/doc`)).data;
const s2 = (await call(commenter, "POST", `/cocreate/${pid}/suggestions`, { note: "", baseVersion: now2.version, doc: { ...now2.doc, filterId: "cool" } })).data.suggestion.id;
await call(owner, "PUT", `/cocreate/${pid}/doc`, { baseVersion: now2.version, doc: { ...now2.doc, filterId: "mono" } });
r = await call(owner, "POST", `/cocreate/${pid}/suggestions/${s2}/accept`);
check(r.status === 409 && r.data.conflicts?.[0]?.path === "filterId", "a suggestion that clashes with a newer change asks which wins");
r = await call(owner, "POST", `/cocreate/${pid}/suggestions/${s2}/accept`, { prefer: "current" });
check(r.status === 200 && r.data.doc.filterId === "mono", "keeping the current change settles it");

// --- Roles and shares -----------------------------------------------------
r = await call(owner, "PATCH", `/cocreate/${pid}/members/${commenter.user.id}`, { permission: "editor" });
check(r.data.project?.members.find((m) => m.user.id === commenter.user.id)?.permission === "editor", "the owner makes the commenter an editor");
check((await call(editor, "PATCH", `/cocreate/${pid}/members/${commenter.user.id}`, { permission: "viewer" })).status === 403, "only the owner changes roles");
check((await call(owner, "POST", `/cocreate/${pid}/members/${editor.user.id}/share`, { sharePct: 95 })).status === 422, "the owner always keeps at least 10%");
r = await call(owner, "POST", `/cocreate/${pid}/members/${editor.user.id}/share`, { sharePct: 30 });
check(r.data.project?.members.find((m) => m.user.id === editor.user.id)?.shareStatus === "proposed", "the owner offers the editor 30%");
await call(owner, "POST", `/cocreate/${pid}/members/${commenter.user.id}/share`, { sharePct: 20 });
check((await call(owner, "POST", `/cocreate/${pid}/members/${editor.user.id}/share`, { sharePct: 75 })).status === 422, "shares can't add up past 90%");
check((await call(editor, "POST", `/cocreate/${pid}/share/answer`, { accept: true })).data.project?.me.shareStatus === "accepted", "the editor agrees to the share");
await call(commenter, "POST", `/cocreate/${pid}/share/answer`, { accept: false });
check((await call(owner, "GET", `/cocreate/${pid}`)).data.project.ownerSharePct === 70, "only agreed shares count (owner keeps 70%)");

// --- Posting it -------------------------------------------------------------
const MP4 = Buffer.from("000000186674797069736f6d0000020069736f6d69736f32", "hex");
const form = new FormData();
form.set("postType", "video");
form.set("caption", `Made together ${tag}`);
form.set("duration", "12");
form.set("status", "published");
form.set("video", new Blob([MP4], { type: "video/mp4" }), "clip.mp4");
const posted = await json(await fetch(`${WEBSITE}/api/videos`, { method: "POST", headers: owner.auth, body: form }));
const vid = posted.video?.id;
const someoneElses = await json(await fetch(`${WEBSITE}/api/videos`, { method: "POST", headers: editor.auth, body: form }));
check((await call(owner, "POST", `/cocreate/${pid}/publish`, { videoId: someoneElses.video?.id })).status === 404, "only your own video can be the project's");
check((await call(editor, "POST", `/cocreate/${pid}/publish`, { videoId: vid })).status === 403, "only the owner posts it");
r = await call(owner, "POST", `/cocreate/${pid}/publish`, { videoId: vid });
check(r.status === 200 && r.data.project?.status === "published", "the owner posts it");
const credits = await db.videoContributor.findMany({ where: { videoId: vid } });
const ed = credits.find((c) => c.userId === editor.user.id);
const co = credits.find((c) => c.userId === commenter.user.id);
check(credits.length === 2 && ed?.status === "accepted" && ed.sharePct === 30 && ed.role === "camera", "the editor is credited with their agreed 30%");
check(co?.status === "accepted" && co.sharePct === 0 && co.role === "writer", "the other is credited without a share (they said no)");
const dna = (await call(null, "GET", `/videos/${vid}/dna`)).data.dna;
check(dna?.history?.some((h) => h.type === "cocreated" && h.text.includes("3 people")) && dna.verify.ok, "the video's locked history says it was made together");
check((await call(editor, "PUT", `/cocreate/${pid}/doc`, { baseVersion: 0, doc: {} })).status === 409, "a posted project's edit is final");
check((await call(owner, "POST", `/cocreate/${pid}/publish`, { videoId: vid })).status === 409, "it can't be posted twice");

// --- Leaving and deleting --------------------------------------------------
check((await call(owner, "POST", `/cocreate/${pid}/leave`)).status === 409, "the owner can't just leave");
check((await call(commenter, "POST", `/cocreate/${pid}/leave`)).data.left === true, "a member leaves");
check((await call(commenter, "GET", `/cocreate/${pid}`)).status === 404, "after leaving it's gone from them");
check((await call(editor, "DELETE", `/cocreate/${pid}`)).status === 403, "only the owner deletes a project");
const temp = (await call(owner, "POST", "/cocreate", { title: `Temp ${tag}` })).data.project.id;
check((await call(owner, "DELETE", `/cocreate/${temp}`)).data.deleted === true && !(await db.coProject.findUnique({ where: { id: temp } })), "the owner deletes a project");

await db.$disconnect();
if (failed) {
  console.log(`\n${failed} CO-CREATE check(s) failed`);
  process.exit(1);
}
console.log("\nAll CO-CREATE checks passed");
