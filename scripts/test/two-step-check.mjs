// Checks 2-step verification and editing a posted video against a running
// website or API.
//   WEBSITE=http://localhost:3000 node scripts/test/two-step-check.mjs
import crypto from "node:crypto";
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
// A new address each time, so this many sign-ins doesn't hit the limit per address.
let calls = 0;
const address = () => `two-step-${Date.now()}-${calls++}`;
const call = async (token, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: {
      "x-forwarded-for": address(),
      "x-fliq-client": "mobile",
      ...(token ? { authorization: `Bearer ${token}` } : {}),
      ...(body ? { "content-type": "application/json" } : {}),
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await res.json().catch(() => ({})) };
};

const appCode = (secret, step) => {
  const bits = [...secret].map((c) => "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".indexOf(c).toString(2).padStart(5, "0")).join("");
  const key = Buffer.from(bits.match(/.{8}/g).map((g) => parseInt(g, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(step));
  const mac = crypto.createHmac("sha1", key).update(counter).digest();
  return String((mac.readUInt32BE(mac[19] & 15) & 0x7fffffff) % 1e6).padStart(6, "0");
};
const step = () => Math.floor(Date.now() / 30_000);
const wrongFor = (code) => String((Number(code) + 1) % 1e6).padStart(6, "0");

// ---- 2-step verification ----
const name = `twostep${Date.now().toString(36)}`;
const password = "Password123!";
const made = await call(null, "POST", "/auth/signup", { email: `${name}@example.com`, password, username: name, displayName: "Two Step" });
const token = made.data.token;
const userId = made.data.user?.id;
if (!token) throw new Error(`Couldn't sign up (${made.status})`);
const row = () => db.twoStep.findUnique({ where: { userId } });
const freshTries = () => db.twoStep.update({ where: { userId }, data: { tries: 0, lastAppStep: 0 } });
const login = (body = {}) => call(null, "POST", "/auth/login", { identifier: name, password, twoStep: true, ...body });
const second = (ticket, method, code) => call(null, "POST", "/auth/two-step/login", { ticket, method, ...(code ? { code } : {}) });

try {
  check((await call(null, "GET", "/auth/two-step")).status === 401, "signed out: no 2-step settings");
  check((await call(token, "GET", "/auth/two-step")).data.on === false, "2-step starts off");
  check((await login()).data.token, "off: the password alone signs in");
  check((await call(token, "POST", "/auth/two-step/setup", { password: "nope", method: "app" })).status === 400, "setting up needs the right password");

  const setup = (await call(token, "POST", "/auth/two-step/setup", { password, method: "app" })).data;
  check(/^[A-Z2-7]{32}$/.test(setup.secret) && setup.link.includes(setup.secret) && setup.qr.startsWith("data:image/png"), "setup gives a key, a link and a QR code");
  check(!(await row()).appSecret.includes(setup.secret), "the key is stored encrypted");
  check((await login()).data.token, "not on until a code is entered");
  const good = appCode(setup.secret, step());
  check((await call(token, "POST", "/auth/two-step/enable", { method: "app", code: wrongFor(good) })).status === 400, "a wrong code doesn't turn it on");
  const on = await call(token, "POST", "/auth/two-step/enable", { method: "app", code: good });
  check(on.status === 200 && on.data.backupCodes?.length === 8, "a right code turns it on and gives 8 backup codes");
  check((await call(token, "GET", "/auth/me")).data.user?.id === userId, "this phone stays signed in");

  // Supabase takes a password (or an emailed link) straight from anyone, so it
  // must not be a way around the code.
  const supabase = made.data.supabase?.accessToken;
  if (supabase) {
    check((await call(supabase, "GET", "/auth/two-step")).status === 401, "a Supabase session doesn't count for this account any more");
    const direct = await fetch(`${process.env.SUPABASE_URL}/auth/v1/token?grant_type=password`, {
      method: "POST",
      headers: { apikey: process.env.SUPABASE_PUBLISHABLE_KEY, "content-type": "application/json" },
      body: JSON.stringify({ email: `${name}@example.com`, password }),
    });
    check(!direct.ok, "and Supabase no longer takes the password");
  }

  const asked = await login();
  const ticket = asked.data.twoStep?.ticket;
  check(ticket && !asked.data.token && !asked.data.user, "on: the password alone doesn't sign in");
  check((await login({ twoStep: undefined })).status === 403, "an old app version is told to update");
  check((await login({ password: "wrong" })).status === 401, "a wrong password never gets to the code");
  check((await call(ticket, "GET", "/auth/me")).data.user == null, "the ticket isn't a session");
  check((await second(ticket, "app", good)).status === 400, "a code can't be used twice");
  await freshTries();
  const inside = await second(ticket, "app", appCode(setup.secret, step()));
  check(inside.data.token && inside.data.user?.id === userId, "password and code sign in");
  check(!inside.data.supabase, "no Supabase session is handed out");
  check((await second("rubbish", "app", good)).status === 410, "a made-up ticket is refused");
  check((await second(ticket, "email")).status === 400, "no emailed code unless email is on");
  check((await second(ticket, "backup", on.data.backupCodes[0])).data.token, "a backup code signs in");
  check((await second(ticket, "backup", on.data.backupCodes[0])).status === 400, "but only once");
  const both = await Promise.all([1, 2, 3].map(() => second(ticket, "backup", on.data.backupCodes[1])));
  check(both.filter((r) => r.data.token).length === 1, "the same backup code three times at once signs in once");

  await freshTries();
  const guesses = await Promise.all(Array.from({ length: 9 }, () => second(ticket, "app", wrongFor(appCode(setup.secret, step())))));
  check(guesses.filter((r) => r.status === 400).length === 5 && guesses.filter((r) => r.status === 429).length === 4, "5 wrong codes, then a wait");
  check((await second(ticket, "app", appCode(setup.secret, step()))).status === 429, "even the right code waits then");
  await freshTries();

  const sent = await call(token, "POST", "/auth/two-step/setup", { password, method: "email" });
  check(/^\d{6}$/.test(sent.data.devCode ?? ""), "email setup sends a code");
  const emailOn = await call(token, "POST", "/auth/two-step/enable", { method: "email", code: sent.data.devCode });
  check(emailOn.status === 200 && emailOn.data.backupCodes === null, "email turned on; backup codes stay the same");
  const mail = await second(ticket, "email");
  check(mail.data.sent && (await second(ticket, "email", mail.data.devCode)).data.token, "an emailed code signs in");
  check((await second(ticket, "email", mail.data.devCode)).status === 400, "but only once");

  await call(token, "POST", "/auth/change-password", { currentPassword: password, newPassword: `${password}x` });
  check((await second(ticket, "backup", on.data.backupCodes[2])).status === 410, "changing the password ends old tickets");
  await call(token, "POST", "/auth/change-password", { currentPassword: `${password}x`, newPassword: password });

  const fresh = await call(token, "POST", "/auth/two-step/backup-codes", { password });
  const again = (await login()).data.twoStep.ticket;
  check((await second(again, "backup", on.data.backupCodes[2])).status === 400 && (await second(again, "backup", fresh.data.backupCodes[0])).data.token, "new backup codes replace the old ones");
  check((await call(token, "POST", "/auth/two-step/disable", { password: "nope" })).status === 400, "turning off needs the password");
  const less = await call(token, "POST", "/auth/two-step/disable", { password, method: "app" });
  check(less.data.on === true && less.data.methods.join() === "email", "one method off leaves the other");
  check((await call(token, "POST", "/auth/two-step/disable", { password })).data.on === false && (await login()).data.token, "off: the password alone signs in again");
  if (supabase) check((await login()).data.supabase, "and Supabase sessions come back");
} finally {
  await db.user.delete({ where: { id: userId } });
}

// ---- Editing a posted video ----
const demo = (await call(null, "POST", "/auth/login", { identifier: "demo@fliq.app", password })).data;
const noah = (await call(null, "POST", "/auth/login", { identifier: "noah@fliq.app", password })).data;
const video = await db.video.findFirstOrThrow({ where: { userId: demo.user.id, status: "published", privacy: "everyone" }, include: { hashtags: true } });
const patch = (who, body) => call(who, "PATCH", `/videos/${video.id}`, body);
const mark = `edit${Date.now().toString(36)}`;
try {
  check((await patch(noah.token, { privacy: "onlyMe" })).status === 403, "nobody else can edit the post");
  const hidden = await patch(demo.token, { privacy: "onlyMe" });
  check(hidden.data.video?.privacy === "onlyMe" && hidden.data.video.caption === video.caption, "who can watch changes, the caption stays");
  check((await call(noah.token, "GET", `/videos/${video.id}`)).status === 404, "others can't open it any more");
  await patch(demo.token, { privacy: "everyone", allowComments: false });
  check((await call(noah.token, "POST", `/videos/${video.id}/comments`, { text: "hello there" })).status >= 400, "comments off is respected");
  const text = `New words #${mark} @noah.beats ${mark}`;
  const noahName = noah.user.username;
  const named = text.replace("noah.beats", noahName);
  const told = () => db.notification.count({ where: { recipientId: noah.user.id, videoId: video.id, type: "mention" } });
  const before = await told();
  const edited = await patch(demo.token, { caption: named });
  check(edited.data.video?.caption === named && edited.data.video.hashtags.includes(mark), "the caption and its hashtags change");
  await patch(demo.token, { caption: `${named} again` });
  check((await told()) === before + 1, "a newly mentioned person hears once");
  check((await patch(demo.token, { caption: "@a1 @a2 @a3 @a4 @a5 @a6 @a7" })).status === 422, "spam captions are refused");
  check((await patch(demo.token, { status: "draft", privacy: "nonsense" })).status === 422, "bad values are refused");
  await db.notification.deleteMany({ where: { recipientId: noah.user.id, videoId: video.id, type: "mention" } });
} finally {
  await db.videoHashtag.deleteMany({ where: { videoId: video.id } });
  await db.videoHashtag.createMany({ data: video.hashtags.map((h) => ({ videoId: h.videoId, hashtagId: h.hashtagId })) });
  await db.video.update({ where: { id: video.id }, data: { caption: video.caption, privacy: video.privacy, allowComments: video.allowComments } });
  await db.hashtag.deleteMany({ where: { tag: mark } });
}

await db.$disconnect();
console.log(failed ? `\n${failed} failed` : "\nAll good");
process.exit(failed ? 1 : 0);
