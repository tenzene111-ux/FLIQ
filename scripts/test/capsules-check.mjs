// Checks FLIQ FUTURE time capsules against a running website or API:
// sign-in and privacy rules, locked contents, and opening on time.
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

async function signIn(identifier) {
  const res = await fetch(`${WEBSITE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
    body: JSON.stringify({ identifier, password: "Password123!" }),
  });
  const data = await json(res);
  return { auth: { authorization: `Bearer ${data.token}` }, user: data.user };
}
const owner = await signIn("demo@fliq.app");
const friend = await signIn("noah@fliq.app");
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

// Signed out: nothing.
check((await call(null, "GET", "/capsules")).status === 401, "signed out can't list capsules");
check(
  (await call(null, "POST", "/capsules", { title: "x", note: "y", unlockAt: inHours(2) })).status === 401,
  "signed out can't make a capsule",
);

// Bad input.
check(
  (await call(owner, "POST", "/capsules", { title: "Too soon", note: "x", unlockAt: inHours(0.1) })).status === 422,
  "an unlock time under 1 hour away is refused",
);
check(
  (await call(owner, "POST", "/capsules", { title: "Empty", unlockAt: inHours(2) })).status === 422,
  "a capsule with no note or media is refused",
);
check(
  (
    await call(owner, "POST", "/capsules", {
      title: "Not mine",
      mediaUrl: "https://example.com/cat.jpg",
      mediaType: "image",
      unlockAt: inHours(2),
    })
  ).status === 422,
  "media from outside FLIQ's capsule uploads is refused",
);
check(
  (await call(owner, "POST", "/capsules", { title: "Nobody", note: "x", audience: "people", unlockAt: inHours(2) }))
    .status === 422,
  "a capsule for chosen people needs at least one person",
);

// A capsule for noah.
const made = await call(owner, "POST", "/capsules", {
  title: "Open on graduation day",
  note: "We did it!",
  audience: "people",
  recipients: [friend.user.username],
  unlockAt: inHours(48),
});
check(made.status === 201, "the owner seals a capsule for a friend");
const id = made.data.capsule?.id;
check(made.data.capsule?.locked === true && made.data.capsule?.note === null, "a sealed capsule hides its note");

const asOwner = await call(owner, "GET", `/capsules/${id}`);
check(asOwner.status === 200 && asOwner.data.capsule.note === null, "even the owner can't read it before the date");
const box = await call(friend, "GET", "/capsules?box=received");
check(box.data.capsules?.some((c) => c.id === id && c.locked), "the friend sees it locked in For me");
check((await call(stranger, "GET", `/capsules/${id}`)).status === 404, "someone else can't see it at all");
const strangerBox = await call(stranger, "GET", "/capsules?box=received");
check(!strangerBox.data.capsules?.some((c) => c.id === id), "it isn't in anyone else's list");
check((await call(friend, "DELETE", `/capsules/${id}`)).status === 404, "only the owner can delete it");

// Its date arrives.
await db.timeCapsule.update({ where: { id }, data: { unlockAt: new Date(Date.now() - 1000) } });
const opened = await call(friend, "GET", "/capsules?box=received");
const mine = opened.data.capsules?.find((c) => c.id === id);
check(mine && !mine.locked && mine.note === "We did it!", "once the date passes the note shows");
const notes = await db.notification.findMany({ where: { capsuleId: id } });
check(
  notes.some((n) => n.recipientId === friend.user.id && n.actorId === owner.user.id) &&
    notes.some((n) => n.recipientId === owner.user.id),
  "the owner and the friend are notified when it opens",
);
const list = await call(friend, "GET", "/notifications");
check(list.data.notifications?.some((n) => n.type === "capsule" && n.capsuleId === id), "the notification links to the capsule");
await call(friend, "GET", `/capsules/${id}`);
const seen = await db.capsuleRecipient.findFirst({ where: { capsuleId: id, userId: friend.user.id } });
check(Boolean(seen?.openedAt), "opening it is recorded for the friend");

// A public capsule shows up for everyone.
const pub = await call(owner, "POST", "/capsules", { title: "For 2030", note: "Hello future", audience: "public", unlockAt: inHours(3) });
const pubBox = await call(stranger, "GET", "/capsules?box=public");
check(pubBox.data.capsules?.some((c) => c.id === pub.data.capsule?.id && c.note === null), "public capsules are listed, still sealed");

check((await call(owner, "DELETE", `/capsules/${id}`)).status === 200, "the owner deletes a capsule");
await call(owner, "DELETE", `/capsules/${pub.data.capsule?.id}`);
check((await db.timeCapsule.count({ where: { id } })) === 0, "it's gone");

await db.$disconnect();
if (failed) {
  console.error(`\n${failed} capsule check(s) failed`);
  process.exit(1);
}
console.log("\nTime capsules work.");
