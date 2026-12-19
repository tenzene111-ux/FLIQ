// Checks FLIQ FUTURE time capsules against a running website or API:
// sign-in and privacy rules, sealed contents, encryption, shared capsules,
// changes and cancelling, and opening and delivering on time.
//   WEBSITE=http://localhost:3000 node scripts/test/capsules-check.mjs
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
const owner = await signIn("demo@fliq.app");
const friend = await signIn("noah@fliq.app");
const helper = await signIn("liam@fliq.app");
const stranger = await signIn("ava@fliq.app");
const call = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};
const inHours = (h) => new Date(Date.now() + h * 3600 * 1000).toISOString();
const note = (text) => ({ kind: "text", text });

// Signed out: nothing.
check((await call(null, "GET", "/capsules")).status === 401, "signed out can't list capsules");
check(
  (await call(null, "POST", "/capsules", { title: "x", items: [note("y")], unlockAt: inHours(2) })).status === 401,
  "signed out can't make a capsule",
);

// Bad input.
check(
  (await call(owner, "POST", "/capsules", { title: "Too soon", items: [note("x")], unlockAt: inHours(0.1) })).status === 422,
  "an unlock time under 1 hour away is refused",
);
check(
  (await call(owner, "POST", "/capsules", { title: "Empty", items: [], unlockAt: inHours(2) })).status === 422,
  "a capsule with nothing inside is refused",
);
check(
  (
    await call(owner, "POST", "/capsules", {
      title: "Not mine",
      items: [{ kind: "image", url: "https://example.com/cat.jpg" }],
      unlockAt: inHours(2),
    })
  ).status === 422,
  "files from outside FLIQ's capsule uploads are refused",
);
check(
  (await call(owner, "POST", "/capsules", { title: "Nobody", items: [note("x")], audience: "people", unlockAt: inHours(2) }))
    .status === 422,
  "a capsule for chosen people needs at least one person",
);
{
  // Helpers who add to it also get it when it opens, so helpers alone are enough.
  const helpersOnly = await call(owner, "POST", "/capsules", {
    title: "Helpers only",
    items: [note("x")],
    audience: "people",
    unlockAt: inHours(2),
    people: [{ username: helper.user.username, role: "contributor" }],
  });
  check(helpersOnly.status === 201 || helpersOnly.status === 200, "a capsule can go to helpers only", helpersOnly.data);
  if (helpersOnly.data?.capsule?.id) await call(owner, "DELETE", `/capsules/${helpersOnly.data.capsule.id}`);
}

// Photos, audio and video: only when the server has file storage set up.
const upload = await call(owner, "POST", "/uploads/direct", { kind: "capsule", contentType: "audio/mp4" });
const files = [];
if (upload.status === 200) {
  check(upload.data.mediaType === "audio", "audio clips can be uploaded for a capsule");
  files.push({ kind: "audio", url: upload.data.publicUrl });
  const photo = await call(owner, "POST", "/uploads/direct", { kind: "capsule", contentType: "image/jpeg" });
  files.push({ kind: "image", url: photo.data.publicUrl });
  const others = await call(helper, "POST", "/uploads/direct", { kind: "capsule", contentType: "video/mp4" });
  check(
    (await call(owner, "POST", "/capsules", { title: "x", items: [{ kind: "video", url: others.data.publicUrl }], unlockAt: inHours(2) }))
      .status === 422,
    "someone else's upload can't be put in your capsule",
  );
} else {
  console.log("- file storage is off on this server: skipping photo/audio/video checks");
}

// A shared capsule: noah receives it, mia may add to it.
const made = await call(owner, "POST", "/capsules", {
  title: "Open on graduation day",
  occasion: "graduation",
  items: [note("We did it!"), ...files],
  audience: "people",
  people: [
    { username: friend.user.username, role: "recipient" },
    { username: helper.user.username, role: "contributor" },
  ],
  unlockAt: inHours(48),
});
check(made.status === 201, "the owner seals a shared capsule with an occasion");
const id = made.data.capsule?.id;
check(made.data.capsule?.occasion === "graduation", "the occasion is kept");
check(made.data.capsule?.itemCount === 1 + files.length, "it holds every note and file");

const raw = await db.capsuleItem.findMany({ where: { capsuleId: id } });
check(raw.length > 0 && raw.every((i) => i.bodyEnc.startsWith("v1:") && !i.bodyEnc.includes("We did it")), "contents are stored encrypted");

const invites = await db.notification.findMany({ where: { capsuleId: id } });
check(invites.some((n) => n.recipientId === friend.user.id && n.type === "capsule_invite"), "the recipient is told a capsule is coming");
check(invites.some((n) => n.recipientId === helper.user.id && n.type === "capsule_collab"), "the contributor is invited to add to it");

const asFriend = await call(friend, "GET", `/capsules/${id}`);
check(asFriend.status === 200 && asFriend.data.capsule.locked && asFriend.data.capsule.items.length === 0, "the recipient sees it sealed, with nothing inside showing");
check((await call(friend, "POST", `/capsules/${id}/items`, note("sneaky"))).status === 404, "a recipient can't add to it");

// The contributor adds a note; nobody else can read it before the date.
const added = await call(helper, "POST", `/capsules/${id}/items`, note("Proud of you"));
check(added.status === 201 && added.data.capsule.items.length === 1 && added.data.capsule.items[0].mine, "the contributor adds a note and sees only their own");
const asOwner = await call(owner, "GET", `/capsules/${id}`);
check(!asOwner.data.capsule.items.some((i) => i.text === "Proud of you"), "the owner can't read the contributor's note before the date");
check(asOwner.data.capsule.people?.length === 2, "the owner sees who is invited");

check((await call(stranger, "GET", `/capsules/${id}`)).status === 404, "someone else can't see it at all");
const strangerBox = await call(stranger, "GET", "/capsules?box=received");
check(!strangerBox.data.capsules?.some((c) => c.id === id), "it isn't in anyone else's list");
const sharedBox = await call(helper, "GET", "/capsules?box=shared");
check(sharedBox.data.capsules?.some((c) => c.id === id), "the contributor finds it under Shared");
check((await call(friend, "DELETE", `/capsules/${id}`)).status === 404, "only the owner can cancel it");
check((await call(helper, "PATCH", `/capsules/${id}`, { title: "Mine now" })).status === 404, "only the owner can change it");

// The owner changes it: a later date, and the stranger is added then removed.
check(
  (await call(owner, "PATCH", `/capsules/${id}`, { unlockAt: inHours(0.2) })).status === 422,
  "a change can't move the date under 1 hour away",
);
const changed = await call(owner, "PATCH", `/capsules/${id}`, {
  unlockAt: inHours(72),
  addPeople: [{ username: stranger.user.username, role: "recipient" }],
});
check(changed.status === 200 && changed.data.capsule.people.length === 3, "the owner adds a person and moves the date");
check((await call(stranger, "GET", `/capsules/${id}`)).status === 200, "the added person can now see it");
await call(owner, "PATCH", `/capsules/${id}`, { removePeople: [stranger.user.username] });
check((await call(stranger, "GET", `/capsules/${id}`)).status === 404, "a removed person can't see it any more");

// Its date arrives: it opens and is delivered.
await db.timeCapsule.update({ where: { id }, data: { unlockAt: new Date(Date.now() - 1000) } });
const opened = await call(friend, "GET", "/capsules?box=received");
const got = opened.data.capsules?.find((c) => c.id === id);
check(got && !got.locked && got.items.some((i) => i.text === "We did it!") && got.items.some((i) => i.text === "Proud of you"), "once the date passes everything inside shows");
if (files.length) check(got?.items.some((i) => i.kind === "audio" && i.url === files[0].url), "files come back as their addresses");
const notes = await db.notification.findMany({ where: { capsuleId: id, type: "capsule" } });
check(
  notes.some((n) => n.recipientId === friend.user.id && n.actorId === owner.user.id) &&
    notes.some((n) => n.recipientId === helper.user.id) &&
    notes.some((n) => n.recipientId === owner.user.id),
  "the owner and everyone invited are notified when it opens",
);
const msg = await db.message.findFirst({ where: { capsuleId: id, senderId: owner.user.id, type: "capsule" } });
check(Boolean(msg), "it also arrives as a message in the chat");
const members = await db.capsuleMember.findMany({ where: { capsuleId: id } });
check(members.every((m) => m.deliveredAt), "delivery is recorded for each person");
check(Boolean((await db.timeCapsule.findUnique({ where: { id } }))?.deliveryDoneAt), "the capsule is marked delivered");
const list = await call(friend, "GET", "/notifications");
check(list.data.notifications?.some((n) => n.type === "capsule" && n.capsuleId === id), "the notification links to the capsule");
await call(friend, "GET", `/capsules/${id}`);
const seen = await db.capsuleMember.findFirst({ where: { capsuleId: id, userId: friend.user.id } });
check(Boolean(seen?.openedAt), "opening it is recorded for the friend");
check((await call(helper, "POST", `/capsules/${id}/items`, note("late"))).status === 409, "nothing can be added once it's open");

// Delivery problems. Someone who has blocked the owner isn't sent it (and
// that's recorded for the owner); a delivery that ran out of tries is
// given up on so the capsule doesn't stay pending forever.
const block = await db.blockedUser.create({ data: { blockerId: friend.user.id, blockedId: owner.user.id } });
const blockedCap = await db.timeCapsule.create({
  data: {
    ownerId: owner.user.id,
    title: "Blocked since",
    audience: "people",
    unlockAt: new Date(Date.now() - 1000),
    items: { create: { kind: "text", bodyEnc: "v1:AAAA", addedById: owner.user.id } },
    members: { create: [{ userId: friend.user.id }, { userId: helper.user.id, deliveryAttempts: 5, deliveryError: "gave up" }] },
  },
});
await call(owner, "GET", "/capsules?box=mine");
const blockedMember = await db.capsuleMember.findFirst({ where: { capsuleId: blockedCap.id, userId: friend.user.id } });
check(Boolean(blockedMember?.deliveredAt) && /blocked/.test(blockedMember?.deliveryError ?? ""), "a person who blocked the owner isn't sent it, and the owner can see why");
check(
  (await db.notification.count({ where: { capsuleId: blockedCap.id, recipientId: friend.user.id, type: "capsule" } })) === 0,
  "they get no notification",
);
check(Boolean((await db.timeCapsule.findUnique({ where: { id: blockedCap.id } }))?.deliveryDoneAt), "deliveries that ran out of tries don't keep it pending");
const ownerView = await call(owner, "GET", `/capsules/${blockedCap.id}`);
check(ownerView.data.capsule?.people?.some((p) => p.deliveryProblem === "gave up"), "the owner sees a failed delivery");
await db.timeCapsule.delete({ where: { id: blockedCap.id } });
await db.blockedUser.delete({ where: { id: block.id } });

// Cancelling a sealed capsule tells its people. (Counted before and after, so
// notices left by earlier runs don't matter.)
const cancelWhere = { recipientId: friend.user.id, type: "capsule_cancelled", actorId: owner.user.id, commentText: "Changed my mind" };
const cancelBefore = await db.notification.count({ where: cancelWhere });
const toCancel = await call(owner, "POST", "/capsules", {
  title: "Changed my mind",
  items: [note("x")],
  audience: "people",
  people: [{ username: friend.user.username }],
  unlockAt: inHours(5),
});
check(toCancel.status === 201, `a capsule to cancel is sealed (status ${toCancel.status})`);
const cancelled = await call(owner, "DELETE", `/capsules/${toCancel.data.capsule?.id}`);
check(cancelled.status === 200 && cancelled.data.cancelled === true, "the owner cancels a sealed capsule");
const cancelAfter = await db.notification.count({ where: cancelWhere });
check(cancelAfter - cancelBefore === 1, `its people are told it was cancelled (${cancelAfter - cancelBefore} new notices)`);

// A public capsule shows on its owner's profile, still sealed.
const pub = await call(owner, "POST", "/capsules", { title: "For 2030", items: [note("Hello future")], audience: "public", unlockAt: inHours(3) });
const onProfile = await call(stranger, "GET", `/capsules?box=public&user=${owner.user.username}`);
check(onProfile.data.capsules?.some((c) => c.id === pub.data.capsule?.id && c.items.length === 0), "public capsules show on the owner's profile, still sealed");

// A recipient can take themselves off.
check((await call(friend, "POST", `/capsules/${id}/leave`)).status === 200, "a person can leave a capsule");
check((await db.capsuleMember.count({ where: { capsuleId: id, userId: friend.user.id } })) === 0, "they're no longer on it");

check((await call(owner, "DELETE", `/capsules/${id}`)).status === 200, "the owner deletes an opened capsule");
await call(owner, "DELETE", `/capsules/${pub.data.capsule?.id}`);
check((await db.timeCapsule.count({ where: { id } })) === 0, "it's gone");
check((await db.message.count({ where: { id: msg?.id ?? "none", capsuleId: null } })) === (msg ? 1 : 0), "its chat message stays but no longer links to it");

// Deleting an account: its sealed capsules are cancelled and their people told.
const tag = Math.random().toString(36).slice(2, 8);
const signup = await fetch(`${WEBSITE}/api/auth/signup`, {
  method: "POST",
  headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
  body: JSON.stringify({ email: `cap_${tag}@example.com`, username: `cap_${tag}`, password: "Password123!" }),
}).then(json);
const leaver = { auth: { authorization: `Bearer ${signup.token}` }, user: signup.user };
const leaving = await call(leaver, "POST", "/capsules", {
  title: `Bye ${tag}`,
  items: [note("x")],
  audience: "people",
  people: [{ username: friend.user.username }],
  unlockAt: inHours(10),
});
check(leaving.status === 201, "a new account seals a capsule");
check((await call(leaver, "DELETE", "/users/me")).status === 200, "that account is deleted");
check((await db.timeCapsule.count({ where: { id: leaving.data.capsule?.id ?? "none" } })) === 0, "its capsules go with it");
check(
  (await db.notification.count({ where: { recipientId: friend.user.id, type: "capsule_cancelled", commentText: `Bye ${tag}` } })) === 1,
  "the people it was for are told it won't open",
);

await db.$disconnect();
if (failed) {
  console.error(`\n${failed} capsule check(s) failed`);
  process.exit(1);
}
console.log("\nTime capsules work.");
