// Checks FLIQ PORTALS against a running website or API: making portals to
// each kind of experience, who may open them (everyone, followers, people who
// follow each other, invited people, secret link), that a portal never opens
// more than the experience itself allows, blocking, group-chat invites,
// cards on videos and profiles, journeys (order, progress, private
// journeys), history, switching off and deleting.
//   WEBSITE=http://localhost:3000 node scripts/test/portals-check.mjs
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
  throw new Error(`Sign-in stayed busy for ${identifier}`);
}
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api/portals${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
};
const keyOf = (link) => new URL(link).searchParams.get("k");

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const jess = await signIn("jessica@fliq.app");
const D = demo.user.id;
const N = noah.user.id;
const A = ava.user.id;
const J = jess.user.id;

// A clean start: earlier runs' portals, and the follows these checks depend on.
await db.portal.deleteMany({ where: { ownerId: { in: [D, N, A, J] } } });
await db.journey.deleteMany({ where: { ownerId: { in: [D, N, A, J] } } });
await db.portalVisit.deleteMany({ where: { userId: { in: [D, N, A, J] } } });
const savedFollows = await db.follow.findMany({ where: { OR: [{ followerId: { in: [N, J] }, followingId: D }, { followerId: D, followingId: { in: [N, J] } }] } });
await db.follow.deleteMany({ where: { id: { in: savedFollows.map((f) => f.id) } } });
await db.blockedUser.deleteMany({ where: { OR: [{ blockerId: J, blockedId: D }, { blockerId: D, blockedId: J }] } });

const created = { videos: [], convos: [], lives: [], capsules: [] };
try {
  {
    const r = await call(null, "GET", "");
    check(r.status === 401, "signed out: my portals need sign-in");
    if (WEBSITE.includes(":4000")) check(r.servedBy === "fliq-api", "the AWS API answers portals itself");
  }

  const video = await db.video.findFirst({ where: { userId: D, status: "published", privacy: "everyone" }, orderBy: { createdAt: "desc" } });
  const second = await db.video.findFirst({ where: { userId: D, status: "published", privacy: "everyone", id: { not: video.id } } });
  const noahVideo = await db.video.findFirst({ where: { userId: N, status: "published", privacy: "everyone" } });

  // ---- making and opening ----
  const p1 = await call(demo, "POST", "", { kind: "video", targetId: video.id, note: "Start here" });
  check(p1.status === 201 && p1.data.portal?.code?.length === 8, "a creator makes a portal to their video");
  check(Boolean(p1.data.portal?.title) && p1.data.portal?.target?.kind === "video", "it gets a title and shows what it leads to");
  const code1 = p1.data.portal?.code;
  check(p1.data.portal?.link?.endsWith(`/p/${code1}`), "it has a fliqapp.app/p/… link");
  {
    const r = await call(null, "GET", `/p/${code1}`);
    check(r.status === 200 && r.data.portal?.can?.ok === true && r.data.portal?.target?.open?.videoId === video.id, "signed out, a public portal shows its card");
    const lower = await call(noah, "GET", `/p/${code1.toLowerCase()}`);
    check(lower.status === 200, "codes work in any letter case");
  }
  {
    const r = await call(noah, "POST", `/p/${code1}/open`, { from: { kind: "video", id: noahVideo.id } });
    check(r.status === 200 && r.data.action === "open" && r.data.target?.id === video.id, "going through it opens the video");
    const h = await call(noah, "GET", "/history");
    check(h.data.history?.[0]?.portal?.code === code1 && h.data.history?.[0]?.from?.id === noahVideo.id, "history keeps where they came from");
    const mine = await call(demo, "GET", "");
    check(mine.data.portals?.find((p) => p.code === code1)?.opens === 1, "the creator sees how many times it was opened");
    check(mine.data.kinds?.includes("event") && mine.data.kinds?.includes("world") && mine.data.coming?.length === 0, "kinds include FLIQ REALM worlds, and nothing is still to come");
  }
  {
    const r = await call(demo, "POST", "", { kind: "world", targetId: "x" });
    check(r.status === 400 && /published world/.test(r.data.error), "a portal to a world that doesn't exist is refused");
    const bad = await call(demo, "POST", "", { kind: "video", targetId: "nope" });
    check(bad.status === 400, "a portal to something that doesn't exist is refused");
  }

  // ---- who may open ----
  const pf = await call(demo, "POST", "", { kind: "video", targetId: video.id, access: "followers", title: "Followers only" });
  {
    const r = await call(noah, "GET", `/p/${pf.data.portal.code}`);
    check(r.status === 200 && r.data.portal?.can?.ok === false && r.data.portal?.can?.need === "follow" && !r.data.portal?.target, "followers-only: others see why, not what's inside");
    const o = await call(noah, "POST", `/p/${pf.data.portal.code}/open`, {});
    check(o.status === 403, "followers-only: others can't go through");
    await db.follow.create({ data: { followerId: N, followingId: D } });
    const r2 = await call(noah, "GET", `/p/${pf.data.portal.code}`);
    check(r2.data.portal?.can?.ok === true, "after following, it opens");
  }
  const pm = await call(demo, "POST", "", { kind: "video", targetId: video.id, access: "mutuals" });
  {
    const r = await call(noah, "POST", `/p/${pm.data.portal.code}/open`, {});
    check(r.status === 403, "mutuals: following one way isn't enough");
    await db.follow.create({ data: { followerId: D, followingId: N } });
    const r2 = await call(noah, "POST", `/p/${pm.data.portal.code}/open`, {});
    check(r2.status === 200, "mutuals: following each other opens it");
  }
  const pi = await call(demo, "POST", "", { kind: "video", targetId: video.id, access: "invited", invited: ["ava_miller"] });
  {
    check(pi.data.portal?.invited?.includes("ava_miller"), "a private portal lists who's invited");
    const r = await call(noah, "GET", `/p/${pi.data.portal.code}`);
    check(r.status === 404, "private portal: anyone not invited gets 'not found'");
    const r2 = await call(ava, "GET", `/p/${pi.data.portal.code}`);
    check(r2.status === 200 && r2.data.portal?.can?.ok, "private portal: the invited person opens it");
    const n = await db.notification.findFirst({ where: { recipientId: A, actorId: D, type: "portal" }, orderBy: { createdAt: "desc" } });
    check(Boolean(n?.commentText?.includes(`[p:${pi.data.portal.code}]`)), "the invited person is told");
    await call(ava, "POST", `/p/${pi.data.portal.code}/open`, {});
    const before = await call(ava, "GET", "/history");
    await call(demo, "PATCH", `/${pi.data.portal.id}`, { invited: [] });
    const after = await call(ava, "GET", "/history");
    const reopen = await call(ava, "POST", `/p/${pi.data.portal.code}/open`, {});
    check(
      before.data.history?.some((h) => h.portal.code === pi.data.portal.code) &&
        !after.data.history?.some((h) => h.portal.code === pi.data.portal.code) &&
        reopen.status === 404,
      "taking someone off a private portal removes it from their history too",
    );
    await call(demo, "PATCH", `/${pi.data.portal.id}`, { invited: ["ava_miller"] });
    const bad = await call(demo, "POST", "", { kind: "video", targetId: video.id, access: "invited", invited: ["nobody_here_123"] });
    check(bad.status === 400, "inviting an unknown username is refused");
  }
  const pl = await call(demo, "POST", "", { kind: "video", targetId: video.id, access: "link" });
  {
    const k = keyOf(pl.data.portal.link);
    check(Boolean(k), "a secret-link portal's link carries its key");
    const r = await call(noah, "GET", `/p/${pl.data.portal.code}`);
    check(r.status === 404, "secret link: the code alone doesn't open it");
    const r2 = await call(noah, "GET", `/p/${pl.data.portal.code}?k=${k}`);
    check(r2.status === 200 && r2.data.portal?.can?.ok, "secret link: the full link opens it");
    const rot = await call(demo, "PATCH", `/${pl.data.portal.id}`, { newLink: true });
    const r3 = await call(noah, "GET", `/p/${pl.data.portal.code}?k=${k}`);
    check(rot.status === 200 && r3.status === 404, "a new link stops the old one");
  }

  // ---- a portal never opens more than the experience allows ----
  {
    const fv = await db.video.create({
      data: { userId: D, caption: "Followers only clip", videoUrl: "https://example.com/v.mp4", thumbnailUrl: "https://example.com/v.jpg", privacy: "followers", status: "published" },
    });
    created.videos.push(fv.id);
    const p = await call(demo, "POST", "", { kind: "video", targetId: fv.id });
    check(p.status === 201, "a creator can make a portal to their own followers-only video");
    const r = await call(jess, "GET", `/p/${p.data.portal.code}`);
    check(r.data.portal?.can?.ok === false && !r.data.portal?.target && r.data.portal?.fallback?.kind === "profile", "a non-follower can't see the video through it, and is offered the creator's profile");
    const o = await call(jess, "POST", `/p/${p.data.portal.code}/open`, {});
    check(o.status === 409, "and can't go through it");
    const other = await call(noah, "POST", "", { kind: "video", targetId: fv.id });
    check(other.status === 400, "nobody else can make a portal to a followers-only video");
    const theirs = await call(demo, "POST", "", { kind: "video", targetId: noahVideo.id });
    check(theirs.status === 201, "anyone can make a portal to someone's public video");
    await call(demo, "DELETE", `/${theirs.data.portal.id}`);
  }
  {
    await db.blockedUser.create({ data: { blockerId: J, blockedId: D } });
    const r = await call(jess, "GET", `/p/${code1}`);
    check(r.status === 404, "blocked people can't open each other's portals");
    await db.blockedUser.deleteMany({ where: { blockerId: J, blockedId: D } });
  }

  // ---- group chats and communities ----
  {
    const g = await db.conversation.create({
      data: { isGroup: true, name: "Portal test group", participants: { create: [{ userId: D, role: "owner" }, { userId: A, role: "member" }] } },
    });
    created.convos.push(g.id);
    const notAdmin = await call(ava, "POST", "", { kind: "chat", targetId: g.id });
    check(notAdmin.status === 400, "only a group's owner or admins can make a portal to it");
    const p = await call(demo, "POST", "", { kind: "chat", targetId: g.id });
    check(p.status === 201, "a group's owner makes an invite portal");
    const r = await call(noah, "GET", `/p/${p.data.portal.code}`);
    check(r.data.portal?.can?.action === "join", "someone outside sees 'join'");
    const o = await call(noah, "POST", `/p/${p.data.portal.code}/open`, {});
    check(o.data.action === "join" && !(await db.conversationParticipant.findFirst({ where: { conversationId: g.id, userId: N } })), "opening doesn't join without asking");
    const j = await call(noah, "POST", `/p/${p.data.portal.code}/open`, { join: true });
    check(j.data.action === "open" && Boolean(await db.conversationParticipant.findFirst({ where: { conversationId: g.id, userId: N, role: "member" } })), "joining adds them as a member");
    await db.conversationParticipant.updateMany({ where: { conversationId: g.id, userId: D }, data: { role: "member" } });
    const late = await call(jess, "GET", `/p/${p.data.portal.code}`);
    check(late.data.portal?.can?.ok === false, "the invite stops working when its maker no longer runs the group");
    const ch = await db.conversation.create({
      data: { isGroup: true, isChannel: true, name: "Portal test community", participants: { create: [{ userId: N, role: "owner" }] } },
    });
    created.convos.push(ch.id);
    const pc = await call(demo, "POST", "", { kind: "community", targetId: ch.id });
    check(pc.status === 201, "anyone can make a portal to a community");
    const rc = await call(ava, "POST", `/p/${pc.data.portal.code}/open`, { join: true });
    check(rc.data.action === "open", "a community portal lets people join");
    const wrong = await call(demo, "POST", "", { kind: "community", targetId: g.id });
    check(wrong.status === 400, "a group chat isn't accepted as a community");
  }

  // ---- LIVE, events, capsules, interactive stories, profiles ----
  {
    const ev = await db.liveStream.create({
      data: { userId: D, title: "Portal test event", category: "Music", status: "scheduled", scheduledFor: new Date(Date.now() + 86_400_000) },
    });
    created.lives.push(ev.id);
    const p = await call(demo, "POST", "", { kind: "event", targetId: ev.id });
    const r = await call(noah, "GET", `/p/${p.data.portal.code}`);
    check(r.data.portal?.can?.action === "wait" && Boolean(r.data.portal?.target?.startsAt), "an event portal shows when it starts");
    await db.liveStream.update({ where: { id: ev.id }, data: { status: "live" } });
    const r2 = await call(noah, "GET", `/p/${p.data.portal.code}`);
    check(r2.data.portal?.can?.action === "open" && r2.data.portal?.target?.open?.room?.id === ev.id, "once it's LIVE, it opens the LIVE room");
    await db.liveStream.update({ where: { id: ev.id }, data: { status: "ended" } });
    const r3 = await call(noah, "GET", `/p/${p.data.portal.code}`);
    check(r3.data.portal?.can?.ok === false && r3.data.portal?.fallback?.kind === "profile", "when it's over, it offers the host's profile");
    const plain = await db.liveStream.create({ data: { userId: D, title: "No time set", category: "Chat", status: "scheduled" } });
    created.lives.push(plain.id);
    const notEvent = await call(demo, "POST", "", { kind: "event", targetId: plain.id });
    check(notEvent.status === 400, "an event needs a start time");
  }
  {
    const cap = await db.timeCapsule.create({ data: { ownerId: D, title: "Portal test capsule", audience: "self", unlockAt: new Date(Date.now() + 86_400_000) } });
    created.capsules.push(cap.id);
    const p = await call(demo, "POST", "", { kind: "capsule", targetId: cap.id });
    const r = await call(noah, "GET", `/p/${p.data.portal.code}`);
    check(p.status === 201 && r.data.portal?.can?.ok === false, "a time capsule keeps its own audience behind a portal");
    const other = await call(noah, "POST", "", { kind: "capsule", targetId: cap.id });
    check(other.status === 400, "nobody else can make a portal to your capsule");
  }
  {
    const r = await call(demo, "POST", "", { kind: "interactive", targetId: second.id });
    check(r.status === 400, "an interactive portal needs a video with choices");
    const prof = await call(demo, "POST", "", { kind: "profile", targetId: N });
    check(prof.status === 201 && prof.data.portal?.target?.open?.username === "noah_wilson", "a portal to a creator's profile");
  }

  // ---- cards on videos and profiles ----
  {
    const r = await call(demo, "PATCH", `/${p1.data.portal.id}`, { onVideoId: second.id, onProfile: true });
    check(r.status === 200, "a creator puts a portal card on their video and profile");
    const on = await call(noah, "GET", `/on/video/${second.id}`);
    check(on.data.portals?.length === 1 && on.data.portals[0].code === code1, "viewers see the card on the video");
    const hidden = await call(demo, "PATCH", `/${pi.data.portal.id}`, { onVideoId: second.id });
    const on2 = await call(noah, "GET", `/on/video/${second.id}`);
    check(hidden.status === 200 && on2.data.portals?.length === 1, "a private portal's card only shows to people it's shared with");
    const theirs = await call(demo, "PATCH", `/${p1.data.portal.id}`, { onVideoId: noahVideo.id });
    check(theirs.status === 400, "you can't put cards on someone else's video");
    const prof = await call(jess, "GET", "/on/user/alex_rivera");
    check(prof.data.portals?.some((p) => p.code === code1), "the card shows on the creator's profile");
  }

  // ---- journeys ----
  let jcode;
  {
    const hiddenStep = await call(demo, "POST", "", { kind: "video", targetId: second.id, access: "invited", title: "Part 2" });
    const j = await call(demo, "POST", "/journeys", {
      title: "Start with me",
      description: "Two stops",
      access: "invited",
      invited: ["noah_wilson"],
      steps: [{ portalId: p1.data.portal.id, label: "Watch this first" }, { portalId: hiddenStep.data.portal.id }],
      onProfile: true,
    });
    check(j.status === 201 && j.data.journey?.steps?.length === 2, "a creator builds a journey of portals in order");
    jcode = j.data.journey?.code;
    const stranger = await call(ava, "GET", `/j/${jcode}`);
    check(stranger.status === 404, "a private journey is hidden from people not invited");
    const r = await call(noah, "GET", `/j/${jcode}`);
    check(r.status === 200 && r.data.journey?.steps?.length === 2 && r.data.journey.steps[0].label === "Watch this first", "an invited person sees every step");
    const s2 = r.data.journey?.steps?.[1]?.portal?.code;
    const direct = await call(noah, "GET", `/p/${s2}`);
    check(direct.status === 404, "a step that's private on its own stays hidden outside the journey");
    const via = await call(noah, "GET", `/p/${s2}?j=${jcode}`);
    check(via.status === 200 && via.data.journey?.step === 1 && via.data.journey?.total === 2 && via.data.journey?.prev?.code === code1, "inside the journey it opens, with step 2 of 2 and the way back");
    const first = await call(noah, "GET", `/p/${code1}?j=${jcode}`);
    check(first.data.journey?.next?.code === s2, "step 1 knows what's next");
    await call(noah, "POST", `/p/${code1}/open`, { j: jcode });
    await call(noah, "POST", `/p/${s2}/open`, { j: jcode });
    const again = await call(noah, "GET", `/j/${jcode}`);
    check(again.data.journey?.progress?.done === true && again.data.journey.progress.step === 1, "progress is saved so they can carry on");
    const mine = await call(demo, "GET", "");
    const mj = mine.data.journeys?.find((x) => x.code === jcode);
    check(mj?.starts === 1 && mj?.finishes === 1, "the creator sees how many started and finished");
    const prof = await call(noah, "GET", "/on/user/alex_rivera");
    check(prof.data.journeys?.some((x) => x.code === jcode), "the journey shows on the profile for invited people");
    const prof2 = await call(ava, "GET", "/on/user/alex_rivera");
    check(!prof2.data.journeys?.some((x) => x.code === jcode), "and not for others");
    const theirs = await call(noah, "POST", "/journeys", { title: "Steal", steps: [{ portalId: p1.data.portal.id }] });
    check(theirs.status === 400, "a journey can only use your own portals");
    const reorder = await call(demo, "PATCH", `/journeys/${j.data.journey.id}`, {
      steps: [{ portalId: hiddenStep.data.portal.id }, { portalId: p1.data.portal.id }],
    });
    check(reorder.data.journey?.steps?.[0]?.portalId === hiddenStep.data.portal.id, "steps can be reordered");
  }

  // ---- switching off, history, deleting ----
  {
    await call(demo, "PATCH", `/${p1.data.portal.id}`, { enabled: false });
    const r = await call(noah, "GET", `/p/${code1}`);
    const own = await call(demo, "GET", `/p/${code1}`);
    check(r.status === 404 && own.status === 200, "a switched-off portal stops opening, except for its maker");
    const cleared = await call(noah, "DELETE", "/history");
    const h = await call(noah, "GET", "/history");
    check(cleared.status === 200 && h.data.history?.length === 0, "history can be cleared");
    const del = await call(demo, "DELETE", `/${p1.data.portal.id}`);
    const gone = await call(demo, "GET", `/p/${code1}`);
    check(del.status === 200 && gone.status === 404, "a deleted portal is gone");
    const notMine = await call(noah, "DELETE", `/${pf.data.portal.id}`);
    check(notMine.status === 404, "nobody else can delete your portal");
  }
} finally {
  await db.portal.deleteMany({ where: { ownerId: { in: [D, N, A, J] } } });
  await db.journey.deleteMany({ where: { ownerId: { in: [D, N, A, J] } } });
  await db.portalVisit.deleteMany({ where: { userId: { in: [D, N, A, J] } } });
  await db.notification.deleteMany({ where: { type: "portal", actorId: { in: [D, N, A, J] } } });
  await db.video.deleteMany({ where: { id: { in: created.videos } } });
  await db.conversation.deleteMany({ where: { id: { in: created.convos } } });
  await db.liveStream.deleteMany({ where: { id: { in: created.lives } } });
  await db.timeCapsule.deleteMany({ where: { id: { in: created.capsules } } });
  await db.follow.deleteMany({ where: { OR: [{ followerId: { in: [N, J] }, followingId: D }, { followerId: D, followingId: { in: [N, J] } }] } });
  for (const f of savedFollows) {
    await db.follow.create({ data: { followerId: f.followerId, followingId: f.followingId, status: f.status } }).catch(() => {});
  }
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ PORTALS checks passed");
process.exit(failed ? 1 : 0);
