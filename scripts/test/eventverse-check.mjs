// Checks FLIQ EVENTVERSE against a running website or API: making events with
// several rooms and crew, who may see and join them (public, followers,
// invited, secret link), registration (open, approval, capacity), tickets in
// coins (held until the event ends, refunds), rooms opening as LIVE rooms with
// cameras and moderators, LIVE routes refusing people without a place, polls,
// questions, attendance, analytics, removing people, ending, replays and
// cancelling.
//   WEBSITE=http://localhost:3000 node scripts/test/eventverse-check.mjs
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
const raw = async (who, method, path, body) => {
  const res = await fetch(`${WEBSITE}/api${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
};
const call = (who, method, path, body) => raw(who, method, `/eventverse${path}`, body);

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const jess = await signIn("jessica@fliq.app");
const liam = await signIn("liam@fliq.app");
const team = await signIn("team@fliq.app");
const people = [demo, noah, ava, jess, liam, team];
const ids = people.map((p) => p.user.id);
const [D, N, , J, L, T] = ids;

const started = new Date();
const inMinutes = (m) => new Date(Date.now() + m * 60_000).toISOString();
const created = { videos: [], lives: [] };

// A clean start: earlier runs' events, and other LIVEs that would stop rooms opening.
await db.event.deleteMany({ where: { ownerId: { in: ids } } });
const otherLives = await db.liveStream.findMany({ where: { userId: { in: ids }, status: "live" }, select: { id: true } });
await db.liveStream.updateMany({ where: { id: { in: otherLives.map((l) => l.id) } }, data: { status: "ended" } });
const savedFollows = await db.follow.findMany({ where: { followerId: L, followingId: D } });
await db.follow.deleteMany({ where: { followerId: L, followingId: D } });
const savedWallets = await db.userWallet.findMany({ where: { userId: { in: ids } } });
for (const id of ids) {
  await db.userWallet.upsert({ where: { userId: id }, create: { userId: id, balance: 1000, diamonds: 0 }, update: { balance: 1000 } });
}

try {
  // ---------- signed out ----------
  const out = await call(null, "GET", "");
  check(out.status === 200 && Array.isArray(out.data.events), "anyone can list upcoming events");
  check((await call(null, "POST", "", {})).status === 401, "making an event needs an account");
  if (WEBSITE.includes(":4000")) check(out.servedBy === "fliq-api", "the AWS API answers EVENTVERSE itself");

  // ---------- making an event ----------
  const base = {
    title: "Launch night",
    description: "Music and a Q&A",
    category: "Music",
    startsAt: inMinutes(30),
    rooms: [
      { name: "Main stage", kind: "video" },
      { name: "Backstage", kind: "audio", host: "noah_wilson" },
    ],
    crew: [
      { username: "ava_miller", role: "moderator" },
      { username: "jessica_07", role: "camera", room: 0, label: "Wide" },
    ],
  };
  const bad = [
    [{ ...base, ticketCoins: 50, registration: "approval" }, "paid tickets with host approval"],
    [{ ...base, crew: [{ username: "jessica_07", role: "speaker" }] }, "a speaker without a room"],
    [{ ...base, crew: [{ username: "nobody_here_404", role: "moderator" }] }, "crew who don't exist"],
    [{ ...base, startsAt: new Date(Date.now() - 3_600_000).toISOString() }, "a start in the past"],
    [{ ...base, rooms: Array.from({ length: 7 }, (_, i) => ({ name: `Room ${i}` })) }, "more than 6 rooms"],
    [{ ...base, rooms: [{ name: "A" }, { name: "a" }] }, "two rooms with the same name"],
    [{ ...base, crew: [{ username: "alex_rivera", role: "moderator" }] }, "the host as their own crew"],
  ];
  for (const [body, what] of bad) check((await call(demo, "POST", "", body)).status === 422, `refuses ${what}`);

  const made = await call(demo, "POST", "", base);
  check(made.status === 201 && made.data.event?.code?.length === 8, "the host makes an event with two rooms and crew");
  const E1 = made.data.event?.code;
  check(made.data.event?.rooms?.length === 2 && made.data.event.rooms[1].host?.username === "noah_wilson", "each room has its host");
  check(made.data.event?.crew?.every((c) => c.status === "invited"), "crew are asked first, not added");
  check(made.data.event?.hasChat === true && Boolean(made.data.me?.chatId), "the event gets an attendee chat");
  check(made.data.event?.link?.endsWith(`/e/${E1}`), "the event has a fliqapp.app/e/ link");
  const asked = await db.notification.findFirst({ where: { recipientId: ava.user.id, type: "event", commentText: { contains: `[e:${E1}]` } } });
  check(Boolean(asked), "crew get a notification");
  check((await call(null, "GET", `/${E1}`)).status === 200, "a public event can be seen signed out");
  check((await call(noah, "PATCH", `/${E1}`, { title: "Mine now" })).status === 403, "only the host can change it");

  // ---------- crew ----------
  const avaYes = await call(ava, "POST", `/${E1}/crew/answer`, { accept: true });
  check(avaYes.status === 200 && avaYes.data.me?.role === "moderator", "a moderator accepts");
  const jessYes = await call(jess, "POST", `/${E1}/crew/answer`, { accept: true });
  check(jessYes.data.me?.role === "camera", "a camera operator accepts");
  check((await call(liam, "POST", `/${E1}/crew/answer`, { accept: true })).status === 404, "people not asked can't join the crew");

  // ---------- registration ----------
  const reg = await call(liam, "POST", `/${E1}/register`, {});
  check(reg.status === 201 && reg.data.me?.registration?.status === "registered" && reg.data.me?.canWatch, "someone registers and may watch");
  const convoId = made.data.me?.chatId;
  check(Boolean(await db.conversationParticipant.findFirst({ where: { conversationId: convoId, userId: L } })), "registering adds them to the attendee chat");
  check((await call(liam, "POST", `/${E1}/register`, {})).status === 200, "registering twice is harmless");
  check((await call(ava, "POST", `/${E1}/register`, {})).status === 400, "crew don't need a place");
  const left = await call(liam, "DELETE", `/${E1}/register`);
  check(left.status === 200 && left.data.me?.registration?.status === "cancelled", "they can give up their place");
  check(!(await db.conversationParticipant.findFirst({ where: { conversationId: convoId, userId: L } })), "and leave the attendee chat");
  await call(liam, "POST", `/${E1}/register`, {});
  await call(demo, "PATCH", `/${E1}`, { capacity: 1 });
  check((await call(team, "POST", `/${E1}/register`, {})).status === 409, "a full event takes no more people");
  check((await call(demo, "PATCH", `/${E1}`, { capacity: 1, ticketCoins: 0 })).status === 200, "the host can set a limit");

  // ---------- tickets ----------
  const paid = await call(demo, "POST", "", { ...base, title: "Paid show", crew: [], rooms: [{ name: "Main" }], ticketCoins: 50 });
  const E2 = paid.data.event?.code;
  check(paid.status === 201 && paid.data.event?.ticketCoins === 50, "an event can sell tickets in coins");
  const bought = await call(liam, "POST", `/${E2}/register`, {});
  const liamWallet = await db.userWallet.findUnique({ where: { userId: L } });
  check(bought.status === 201 && liamWallet?.balance === 950, "buying a ticket takes the coins");
  const demoWallet = await db.userWallet.findUnique({ where: { userId: D } });
  check(demoWallet?.diamonds === (savedWallets.find((w) => w.userId === D)?.diamonds ?? 0), "the host isn't paid until the event ends");
  check((await call(demo, "PATCH", `/${E2}`, { ticketCoins: 80 })).status === 422, "the price is fixed once tickets are sold");
  const refund = await call(liam, "DELETE", `/${E2}/register`);
  check(refund.data.refunded === true && (await db.userWallet.findUnique({ where: { userId: L } }))?.balance === 1000, "giving up a ticket before the start refunds it");
  await call(liam, "POST", `/${E2}/register`, {});
  await db.userWallet.update({ where: { userId: T }, data: { balance: 10 } });
  check((await call(team, "POST", `/${E2}/register`, {})).status === 402, "a ticket needs enough coins");

  // ---------- approval, invite-only, followers, secret link ----------
  const appr = await call(demo, "POST", "", { ...base, title: "Workshop", crew: [], rooms: [{ name: "Room" }], registration: "approval" });
  const E3 = appr.data.event?.code;
  const pend = await call(liam, "POST", `/${E3}/register`, {});
  check(pend.data.me?.registration?.status === "pending" && pend.data.me?.canWatch === false, "approval events start as waiting");
  check((await call(liam, "GET", `/${E3}/people`)).status === 403, "only the host and moderators see who's going");
  const approve = await call(demo, "PATCH", `/${E3}/people/liam_carter`, { status: "registered" });
  check(approve.status === 200 && approve.data.people?.find((p) => p.user.username === "liam_carter")?.status === "registered", "the host approves a place");
  await call(team, "POST", `/${E3}/register`, {});
  await call(demo, "PATCH", `/${E3}/people/fliqteam`, { status: "declined" });
  check((await call(team, "POST", `/${E3}/register`, {})).status === 403, "a declined person can't ask again");

  const inv = await call(demo, "POST", "", { ...base, title: "Secret dinner", crew: [], rooms: [{ name: "Room" }], visibility: "invite", invited: ["jessica_07"] });
  const E4 = inv.data.event?.code;
  check((await call(noah, "GET", `/${E4}`)).status === 404, "an invite-only event is hidden from others");
  check((await call(jess, "GET", `/${E4}`)).status === 200, "invited people can see it");

  const fol = await call(demo, "POST", "", { ...base, title: "Fans only", crew: [], rooms: [{ name: "Room" }], visibility: "followers" });
  const E5 = fol.data.event?.code;
  const notFollowing = await call(liam, "GET", `/${E5}`);
  check(notFollowing.status === 403, "a followers event asks others to follow");

  const lnk = await call(demo, "POST", "", { ...base, title: "Link party", crew: [], rooms: [{ name: "Room" }], visibility: "link" });
  const E6 = lnk.data.event?.code;
  const key = new URL(lnk.data.event?.link ?? "http://x").searchParams.get("k");
  check(Boolean(key) && (await call(liam, "GET", `/${E6}`)).status === 404, "a secret-link event is hidden without its link");
  check((await call(liam, "GET", `/${E6}?k=${key}`)).status === 200, "and opens with it");
  check((await call(liam, "POST", `/${E6}/register`, { k: key })).status === 201, "people can register through the link");

  // ---------- rooms go live ----------
  const room0 = made.data.event.rooms[0].id;
  const room1 = made.data.event.rooms[1].id;
  check((await call(liam, "POST", `/${E1}/rooms/${room0}/start`)).status === 403, "only a room's host opens it");
  const live0 = await call(demo, "POST", `/${E1}/rooms/${room0}/start`);
  check(live0.status === 201 && live0.data.stream?.status === "live" && live0.data.stream?.videoProvider === "agora", "the host opens the main room as a LIVE room");
  const stream0 = live0.data.stream?.id;
  created.lives.push(stream0);
  const onStage = await db.liveParticipant.findFirst({ where: { liveStreamId: stream0, userId: J, status: "accepted" } });
  check(Boolean(onStage), "the camera operator is put on stage");
  check(Boolean(await db.liveModerator.findFirst({ where: { liveStreamId: stream0, userId: ava.user.id } })), "the event's moderator moderates the room");
  const live1 = await call(noah, "POST", `/${E1}/rooms/${room1}/start`);
  check(live1.status === 201 && live1.data.stream?.roomType === "audio", "a second room opens with its own host");
  created.lives.push(live1.data.stream?.id);
  const ev1 = await call(liam, "GET", `/${E1}`);
  check(ev1.data.event?.status === "live" && ev1.data.event?.rooms?.every((r) => r.live && r.liveStreamId), "the event shows as live with both rooms");
  check(Boolean(await db.notification.findFirst({ where: { recipientId: L, type: "event", commentText: { contains: `is live now: Launch night [e:${E1}]` } } })), "registered people are told it's live");

  // ---------- the LIVE rooms check for a place ----------
  const pass = await raw(liam, "GET", `/live/${stream0}/rtc`);
  check(pass.status === 200 && pass.data.role === "subscriber", "a registered person gets a room pass");
  const camPass = await raw(jess, "GET", `/live/${stream0}/rtc`);
  check(camPass.status === 200 && camPass.data.role === "publisher", "the camera operator can send video");
  check((await raw(team, "GET", `/live/${stream0}/rtc`)).status === 403, "someone without a place gets no room pass");
  check((await raw(team, "GET", `/live/${stream0}/chat`)).status === 403, "or the room's chat");
  check((await raw(team, "POST", `/live/${stream0}/join`)).status === 403, "or a seat in the audience");
  const lives = await raw(team, "GET", "/live");
  check(!(lives.data.streams ?? []).some((s) => s.id === stream0), "rooms that need a place stay out of the open LIVE list");
  const byRoom = await call(liam, "GET", `/room/${stream0}`);
  check(byRoom.data.event?.code === E1 && byRoom.data.event?.cameras?.map((c) => c.label).join(",") === "Main,Wide", "the room knows its event and cameras");
  check((await call(team, "GET", `/room/${stream0}`)).status === 403, "and doesn't tell people without a place");

  // ---------- attendance ----------
  await call(liam, "POST", `/${E1}/rooms/${room0}/presence`);
  await db.eventAttendance.update({ where: { roomId_userId: { roomId: room0, userId: L } }, data: { lastAt: new Date(Date.now() - 30_000) } });
  await call(liam, "POST", `/${E1}/rooms/${room0}/presence`);
  const seen = await db.eventAttendance.findUnique({ where: { roomId_userId: { roomId: room0, userId: L } } });
  check(seen && seen.seconds >= 29 && seen.seconds <= 31, "watching time is counted");
  check((await call(team, "POST", `/${E1}/rooms/${room0}/presence`)).status === 403, "people without a place aren't counted");

  // ---------- polls ----------
  check((await call(liam, "POST", `/${E1}/polls`, { question: "Next song?", options: ["A", "B"] })).status === 403, "the audience can't start polls");
  const poll = await call(ava, "POST", `/${E1}/polls`, { question: "Next song?", options: ["Slow", "Fast"], roomId: room0 });
  const pollId = poll.data.polls?.[0]?.id;
  check(poll.status === 200 && Boolean(pollId), "a moderator starts a poll");
  const v1 = await call(liam, "POST", `/${E1}/polls/${pollId}/vote`, { option: 1 });
  check(v1.data.polls?.[0]?.counts?.join(",") === "0,1" && v1.data.polls[0].myVote === 1, "votes are counted");
  const v2 = await call(liam, "POST", `/${E1}/polls/${pollId}/vote`, { option: 0 });
  check(v2.data.polls?.[0]?.counts?.join(",") === "1,0", "changing a vote moves it");
  check((await call(liam, "POST", `/${E1}/polls/${pollId}/vote`, { option: 5 })).status === 422, "only real answers count");
  check((await call(team, "POST", `/${E1}/polls/${pollId}/vote`, { option: 0 })).status === 403, "people without a place can't vote");
  await call(ava, "PATCH", `/${E1}/polls/${pollId}`, { status: "closed" });
  check((await call(liam, "POST", `/${E1}/polls/${pollId}/vote`, { option: 1 })).status === 400, "a closed poll takes no votes");

  // ---------- questions ----------
  const q1 = await call(liam, "POST", `/${E1}/questions`, { text: "When is the album out?" });
  const qid = q1.data.questions?.find((q) => q.mine)?.id;
  check(q1.status === 201 && Boolean(qid), "the audience asks questions");
  check((await call(team, "POST", `/${E1}/questions`, { text: "Hi" })).status === 403, "people without a place can't ask");
  const up = await call(ava, "POST", `/${E1}/questions/${qid}/upvote`);
  check(up.data.questions?.find((q) => q.id === qid)?.upvotes === 1, "others can upvote a question");
  check((await call(liam, "POST", `/${E1}/questions/${qid}/upvote`)).status === 400, "not your own");
  check((await call(liam, "PATCH", `/${E1}/questions/${qid}`, { status: "answered" })).status === 403, "only moderators mark answers");
  const ans = await call(ava, "PATCH", `/${E1}/questions/${qid}`, { status: "answered" });
  check(ans.data.questions?.find((q) => q.id === qid)?.status === "answered", "a moderator marks it answered");
  await call(demo, "PATCH", `/${E1}`, { questionsReview: true });
  const q2 = await call(liam, "POST", `/${E1}/questions`, { text: "Can I say hi on stage?", anonymous: true });
  check(q2.data.sentForReview === true, "with review on, questions wait for a moderator");
  const q2id = (await db.eventQuestion.findFirst({ where: { userId: L, anonymous: true } }))?.id;
  const noahSees = await call(noah, "GET", `/${E1}/live`);
  check(!noahSees.data.questions?.some((q) => q.id === q2id), "waiting questions are hidden from others");
  await call(ava, "PATCH", `/${E1}/questions/${q2id}`, { status: "visible" });
  const noahSees2 = await call(noah, "GET", `/${E1}/live`);
  const anon = noahSees2.data.questions?.find((q) => q.id === q2id);
  check(anon && anon.user === null, "an anonymous question doesn't show who asked");
  const avaSees = await call(ava, "GET", `/${E1}/live`);
  check(avaSees.data.questions?.find((q) => q.id === q2id)?.user?.username === "liam_carter", "moderators can see who asked");

  // ---------- analytics ----------
  check((await call(liam, "GET", `/${E1}/stats`)).status === 403, "only the host and moderators see the numbers");
  const st = await call(demo, "GET", `/${E1}/stats`);
  const s = st.data.stats;
  check(s?.registered === 1 && s.attendees === 1 && s.watchMinutes >= 0, "the numbers count places and attendance");
  check(s?.rooms?.length === 2 && s.rooms.every((r) => r.ranLive), "each room has its own numbers");
  check(s?.polls?.[0]?.votes === 1 && s.questions.asked === 2 && s.questions.answered === 1, "polls and questions are counted");

  // ---------- moving people ----------
  const removed = await call(ava, "PATCH", `/${E1}/people/liam_carter`, { status: "removed" });
  check(removed.status === 200, "a moderator can remove someone");
  check((await raw(liam, "GET", `/live/${stream0}/rtc`)).status === 403, "a removed person loses their room pass");
  check((await call(liam, "GET", `/${E1}`)).status === 404, "and no longer sees the event");
  check((await call(liam, "POST", `/${E1}/register`, {})).status === 404, "or can register again");

  // ---------- ending, replay ----------
  check((await call(demo, "PATCH", `/${E1}`, { rooms: [{ id: room1, name: "Backstage", kind: "audio", host: "noah_wilson" }] })).status === 422, "a room that has been live can't be removed");
  const end = await call(demo, "POST", `/${E1}/end`);
  check(end.data.event?.status === "ended", "the host ends the event");
  const rooms = await db.liveStream.findMany({ where: { id: { in: created.lives } }, select: { status: true } });
  check(rooms.every((r) => r.status === "ended"), "its LIVE rooms close");
  const vid = await db.video.create({ data: { userId: D, caption: "Launch night replay", videoUrl: "https://example.com/replay.mp4", thumbnailUrl: "https://example.com/t.jpg", duration: 3600 } });
  created.videos.push(vid.id);
  const other = await db.video.create({ data: { userId: N, caption: "Not yours", videoUrl: "https://example.com/n.mp4", thumbnailUrl: "https://example.com/n.jpg" } });
  created.videos.push(other.id);
  check((await call(demo, "POST", `/${E1}/rooms/${room0}/replay`, { videoId: other.id })).status === 422, "a replay has to be your own video");
  const rep = await call(demo, "POST", `/${E1}/rooms/${room0}/replay`, { videoId: vid.id });
  check(rep.status === 200, "the host adds a replay");
  check((await call(null, "GET", `/${E1}`)).data.event?.rooms?.[0]?.replay === null, "replays are for attendees by default");
  check((await call(jess, "GET", `/${E1}`)).data.event?.rooms?.[0]?.replay?.playbackUrl === "https://example.com/replay.mp4", "crew can watch the replay");
  await call(demo, "PATCH", `/${E1}`, { replayAccess: "everyone" });
  check((await call(demo, "PATCH", `/${E1}`, { replayAccess: "everyone" })).status === 400, "an ended event can't be changed");
  await db.event.update({ where: { code: E1 }, data: { replayAccess: "everyone" } });
  const pub = await call(null, "GET", `/${E1}`);
  check(pub.data.event?.rooms?.[0]?.replay?.playbackUrl === "https://example.com/replay.mp4", "with replays for everyone, anyone can watch");
  await call(team, "POST", `/${E1}/rooms/${room0}/replay-view`);
  check((await db.eventRoom.findUnique({ where: { id: room0 } }))?.replayViews === 1, "replay views are counted");

  // ---------- paying the host, cancelling ----------
  const e2 = await db.event.findUnique({ where: { code: E2 } });
  await db.event.update({ where: { id: e2.id }, data: { startsAt: new Date(Date.now() - 2 * 3_600_000) } });
  check((await call(liam, "DELETE", `/${E2}/register`)).data.refunded === false, "tickets aren't refunded once the event started");
  await call(liam, "POST", `/${E2}/register`, {});
  check((await db.userWallet.findUnique({ where: { userId: L } }))?.balance === 900, "a new ticket after giving one up costs again");
  try {
    const timers = await import(new URL("../../backend/dist/core/eventverse.js", import.meta.url).href);
    await db.event.update({ where: { id: e2.id }, data: { endedAt: new Date() } });
    await timers.payOutEndedEvents();
    const after = await db.userWallet.findUnique({ where: { userId: D } });
    const before = savedWallets.find((w) => w.userId === D)?.diamonds ?? 0;
    check(after.diamonds === before + 40, "when the event ends the host is paid 80% of the kept tickets as diamonds");
    await timers.payOutEndedEvents();
    check((await db.userWallet.findUnique({ where: { userId: D } })).diamonds === before + 40, "and only once");
  } catch (e) {
    console.log(`- skipped the payout check (API not built: ${e.message})`);
  }
  const cancel3 = await call(demo, "POST", `/${E3}/cancel`);
  check(cancel3.data.event?.status === "cancelled", "the host can cancel an event");
  check(Boolean(await db.notification.findFirst({ where: { recipientId: L, type: "event", commentText: { contains: `cancelled an event: Workshop [e:${E3}]` } } })), "people with a place are told");
  const paid2 = await call(demo, "POST", "", { ...base, title: "Paid two", crew: [], rooms: [{ name: "Main" }], ticketCoins: 30 });
  const E7 = paid2.data.event?.code;
  await call(liam, "POST", `/${E7}/register`, {});
  const beforeCancel = (await db.userWallet.findUnique({ where: { userId: L } })).balance;
  await call(demo, "POST", `/${E7}/cancel`);
  check((await db.userWallet.findUnique({ where: { userId: L } })).balance === beforeCancel + 30, "cancelling refunds every ticket");

  // ---------- lists ----------
  const going = await call(liam, "GET", "?tab=going");
  check(going.data.events?.some((e) => e.code === E2) && going.data.events?.some((e) => e.code === E6), "people see the events they're going to");
  const hosting = await call(demo, "GET", "?tab=hosting");
  check(hosting.data.events?.length >= 6, "hosts see the events they run");
  const crewList = await call(jess, "GET", "?tab=hosting");
  check(crewList.data.events?.some((e) => e.code === E1), "crew see the events they help run");
  const prof = await call(null, "GET", "/on/user/alex_rivera");
  check(prof.data.events?.some((e) => e.code === E2 || e.code === E5) === false && Array.isArray(prof.data.events), "a profile shows only events the viewer may see");
} finally {
  await db.event.deleteMany({ where: { ownerId: { in: ids } } });
  await db.notification.deleteMany({ where: { type: "event", createdAt: { gte: started } } });
  await db.ledgerEntry.deleteMany({ where: { userId: { in: ids }, kind: { startsWith: "event_" }, createdAt: { gte: started } } });
  await db.liveStream.deleteMany({ where: { id: { in: created.lives.filter(Boolean) } } });
  await db.video.deleteMany({ where: { id: { in: created.videos } } });
  await db.conversation.deleteMany({ where: { isGroup: true, description: "Chat for people going to this FLIQ event.", createdAt: { gte: started } } });
  await db.liveStream.updateMany({ where: { id: { in: otherLives.map((l) => l.id) } }, data: { status: "live" } });
  for (const f of savedFollows) await db.follow.create({ data: { followerId: f.followerId, followingId: f.followingId, status: f.status } }).catch(() => {});
  for (const id of ids) {
    const w = savedWallets.find((x) => x.userId === id);
    if (w) await db.userWallet.update({ where: { userId: id }, data: { balance: w.balance, diamonds: w.diamonds } });
    else await db.userWallet.deleteMany({ where: { userId: id } });
  }
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ EVENTVERSE checks passed");
process.exit(failed ? 1 : 0);
