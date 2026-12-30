// Side-by-side check: every route this API answers itself must give the same
// answer as the website. Needs both running on the same database with the
// website's demo data (`npm run db:seed` at the repository root):
//   WEBSITE=http://localhost:3000 API=http://localhost:4000 node test/parity.mjs
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const API = process.env.API || "http://localhost:4000";
const PASSWORD = "Password123!";
let failures = 0;

function check(name, ok, detail = "") {
  console.log(`${ok ? "✓" : "✗"} ${name}${!ok && detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
}

async function token(identifier) {
  const res = await fetch(`${API}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
    body: JSON.stringify({ identifier, password: PASSWORD }),
  });
  const data = await res.json();
  if (!data.token) throw new Error(`sign-in for ${identifier} failed: ${res.status}`);
  return data.token;
}

async function call(base, tok, path, { method = "GET", body } = {}) {
  const res = await fetch(`${base}${path}`, {
    method,
    headers: { "content-type": "application/json", "x-fliq-client": "mobile", ...(tok ? { authorization: `Bearer ${tok}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, servedBy: res.headers.get("x-served-by"), data: await res.json().catch(() => null) };
}

// Fields that legitimately differ between two calls a moment apart.
function normalize(value) {
  return JSON.parse(JSON.stringify(value ?? null), (k, v) => (k === "lastSeenAt" ? undefined : v));
}

async function same(name, tok, path) {
  const [w, a] = await Promise.all([call(WEBSITE, tok, path), call(API, tok, path)]);
  const sameBody = JSON.stringify(normalize(w.data)) === JSON.stringify(normalize(a.data));
  check(`${name}: served by the API`, a.servedBy === "fliq-api", `served by ${a.servedBy ?? "the website (passed through)"}`);
  check(`${name}: same answer as the website`, w.status === a.status && sameBody, `website ${w.status}, API ${a.status}`);
  return a.data;
}

async function main() {
  const demo = await token("demo@fliq.app");
  const noah = await token("noah@fliq.app");
  const me = (await call(WEBSITE, noah, "/api/auth/me")).data?.user?.username;
  check("test account signs in", Boolean(me));

  const health = await call(API, null, "/api/health");
  check("health check says ok", health.status === 200 && health.data?.ok === true);
  const passed = await call(API, null, "/api/discover");
  check("other routes pass through to the website", passed.status === 200 && passed.servedBy !== "fliq-api", `status ${passed.status}`);
  const fixed = await call(API, demo, "/api/users/me");
  check("/api/users/me stays on the website", fixed.servedBy !== "fliq-api" && fixed.status < 500, `status ${fixed.status}`);

  await same("signed-in user", demo, "/api/auth/me");
  await same("signed-out user", null, "/api/auth/me");
  const sounds = await same("sound library", noah, "/api/sounds");
  await same("sound search, signed out", null, "/api/sounds?q=a");
  await same("sound Favorites", noah, "/api/sounds?saved=1");
  const firstSound = sounds?.sounds?.[0]?.id;
  if (firstSound) await same("a sound's page", noah, `/api/sounds/${firstSound}`);
  const feed = await same("For You feed", noah, "/api/videos/feed");
  await same("For You feed, signed out", null, "/api/videos/feed");
  await same("For You feed, page 2", noah, "/api/videos/feed?offset=6");
  await same("Following feed", noah, "/api/videos/feed?tab=following");

  const video = feed?.videos?.find((v) => v.user.username !== me);
  check("feed has a video to test with", Boolean(video));
  if (!video) return;
  const author = video.user.username;

  await same("profile", noah, `/api/users/${author}`);
  await same("profile, signed out", null, `/api/users/${author}`);
  await same("profile videos", noah, `/api/users/${author}/videos`);
  await same("own liked videos", noah, `/api/users/${me}/videos?tab=liked`);
  const privateList = await call(API, noah, `/api/users/${author}/videos?tab=liked`);
  check("someone else's liked list is private", privateList.status === 403 && privateList.data?.error === "This list is private");
  const missing = await call(API, noah, "/api/users/nobody_by_this_name/videos");
  check("unknown user gives the website's 404", missing.status === 404 && missing.data?.error === "User not found");
  await same("comments", noah, `/api/videos/${video.id}/comments`);

  // Likes: made through the API, seen by the website, undone, seen again.
  const liked = await call(API, noah, `/api/videos/${video.id}/like`, { method: "POST" });
  check("like", liked.status === 200 && liked.data?.liked === true && liked.servedBy === "fliq-api");
  const afterLike = await call(WEBSITE, noah, `/api/users/${me}/videos?tab=liked`);
  check("website sees the like", afterLike.data?.videos?.some((v) => v.id === video.id));
  await same("own liked videos after a like", noah, `/api/users/${me}/videos?tab=liked`);
  const unliked = await call(API, noah, `/api/videos/${video.id}/like`, { method: "DELETE" });
  check("unlike", unliked.status === 200 && unliked.data?.liked === false);
  const signedOutLike = await call(API, null, `/api/videos/${video.id}/like`, { method: "POST" });
  check("liking needs sign-in (401 like the website)", signedOutLike.status === 401 && signedOutLike.data?.error === "Not authenticated");

  // Follows.
  const wasFollowing = (await call(API, noah, `/api/users/${author}`)).data?.followStatus;
  const followed = await call(API, noah, `/api/users/${author}/follow`, { method: "POST" });
  check("follow", followed.status === 200 && ["accepted", "pending"].includes(followed.data?.status));
  await same("profile after follow", noah, `/api/users/${author}`);
  const unfollowed = await call(API, noah, `/api/users/${author}/follow`, { method: "DELETE" });
  check("unfollow", unfollowed.status === 200 && unfollowed.data?.status === "none");
  if (wasFollowing === "accepted") await call(API, noah, `/api/users/${author}/follow`, { method: "POST" });
  const self = await call(API, noah, `/api/users/${me}/follow`, { method: "POST" });
  check("can't follow yourself", self.status === 400 && self.data?.error === "You can't follow yourself");

  // Views, shares, comments.
  const view = await call(API, noah, `/api/videos/${video.id}/view`, { method: "POST", body: { watchSeconds: 4, completed: true } });
  check("view counted", view.status === 200 && view.data?.ok === true);
  const share = await call(API, noah, `/api/videos/${video.id}/share`, { method: "POST", body: { target: "external" } });
  check("share recorded", share.status === 200 && share.data?.link === `/video/${video.id}`);
  const text = `parity check ${Date.now()}`;
  const posted = await call(API, noah, `/api/videos/${video.id}/comments`, { method: "POST", body: { text } });
  check("comment posted", posted.status === 201 && posted.data?.comment?.text === text);
  const seen = await call(WEBSITE, noah, `/api/videos/${video.id}/comments`);
  check("website shows the new comment", seen.data?.comments?.some((c) => c.text === text));
  const empty = await call(API, noah, `/api/videos/${video.id}/comments`, { method: "POST", body: { text: "" } });
  check("empty comment rejected like the website", empty.status === 422 && empty.data?.error === "Write something first");
  const spam = await call(API, noah, `/api/videos/${video.id}/comments`, { method: "POST", body: { text: "@a @b @c @d @e @f @g buy now" } });
  check("spam blocked like the website", spam.status === 422);
  await same("comments after posting", noah, `/api/videos/${video.id}/comments`);

  await same("creator analytics, 7 days", demo, "/api/analytics/overview");
  await same("creator analytics, 28 days", demo, "/api/analytics/overview?range=28");
  await same("creator analytics, custom", noah, "/api/analytics/overview?range=custom&from=2026-11-01&to=2026-12-01");
  const signedOut = await call(API, null, "/api/analytics/overview");
  check("analytics needs sign-in", signedOut.status === 401 && signedOut.servedBy === "fliq-api", `status ${signedOut.status}`);
  await inboxChecks(demo, noah);
  await liveChecks(demo, noah);
}

// Phase 7: direct messages, notifications, unread badges and push phones.
async function inboxChecks(a, b) {
  const aName = (await call(API, a, "/api/auth/me")).data.user.username;
  const bName = (await call(API, b, "/api/auth/me")).data.user.username;
  const opened = await call(API, b, `/api/conversations/with/${aName}`, { method: "POST" });
  const convo = opened.data?.conversationId;
  check("open a chat on the API", opened.status === 200 && opened.servedBy === "fliq-api" && Boolean(convo), `status ${opened.status}`);
  const web = await call(WEBSITE, b, `/api/conversations/with/${aName}`, { method: "POST" });
  check("website opens the same chat", web.data?.conversationId === convo);
  const toSelf = await call(API, b, `/api/conversations/with/${bName}`, { method: "POST" });
  check("can't message yourself", toSelf.status === 403 && toSelf.data?.error === "You can't message yourself");
  const nobody = await call(API, b, "/api/conversations/with/nobody_by_this_name", { method: "POST" });
  check("unknown user gives 404", nobody.status === 404);
  if (!convo) return;

  const text = `dm parity ${Date.now()}`;
  const sent = await call(API, b, `/api/conversations/${convo}/messages`, { method: "POST", body: { text } });
  check("message sent", sent.status === 201 && sent.data?.message?.text === text, `status ${sent.status}`);
  const empty = await call(API, b, `/api/conversations/${convo}/messages`, { method: "POST", body: { text: " " } });
  check("empty message refused like the website", empty.status === 422 && empty.data?.error === "Message can't be empty");
  const stranger = await call(API, b, "/api/conversations/not-mine/messages");
  check("someone else's chat is hidden", stranger.status === 404 && stranger.data?.error === "Conversation not found");
  const seen = await call(WEBSITE, a, `/api/conversations/${convo}/messages`);
  check("website shows the message", seen.data?.messages?.some((m) => m.text === text));
  await same("messages", a, `/api/conversations/${convo}/messages`);
  await same("chat list", a, "/api/conversations");
  await same("chat list (sender)", b, "/api/conversations");
  await same("message requests", a, "/api/conversations?tab=requests");
  await same("unread badges", a, "/api/unread-counts");
  const read = await call(API, a, `/api/conversations/${convo}/read`, { method: "POST" });
  check("mark chat read", read.status === 200 && read.data?.ok === true);
  await same("unread badges after reading", a, "/api/unread-counts");

  for (const tab of ["all", "likes", "comments", "followers", "mentions"]) await same(`notifications, ${tab}`, a, `/api/notifications?tab=${tab}`);
  const list = (await call(API, a, "/api/notifications")).data?.notifications ?? [];
  const plain = list.find((n) => !n.id.startsWith("grouped-"));
  if (plain) {
    const one = await call(API, a, `/api/notifications/${plain.id}/read`, { method: "POST" });
    check("mark one notification read", one.status === 200);
  }
  const notMine = await call(API, b, `/api/notifications/${plain?.id ?? "nope"}/read`, { method: "POST" });
  check("can't read someone else's notification", notMine.status === 404 && notMine.data?.error === "Not found");
  const all = await call(API, a, "/api/notifications/read-all", { method: "POST" });
  check("mark all read", all.status === 200 && all.servedBy === "fliq-api");
  await same("unread badges after read-all", a, "/api/unread-counts");
  const relay = await call(API, a, "/api/pk/nope/relay");
  check("PK relay for an unknown battle gives 404", relay.status === 404 && relay.servedBy === "fliq-api", `status ${relay.status}`);

  const tok = `parity-push-token-${Date.now()}`;
  const added = await call(API, b, "/api/push/devices", { method: "POST", body: { token: tok, platform: "android" } });
  check("phone registered for push", added.status === 200 && added.servedBy === "fliq-api");
  const badPush = await call(API, b, "/api/push/devices", { method: "POST", body: { token: "short", platform: "android" } });
  check("bad push token refused", badPush.status === 422 && badPush.data?.error === "Invalid push token");
  const db = new PrismaClient();
  check("push phone saved", (await db.pushDevice.count({ where: { token: tok } })) === 1);
  const removed = await call(API, b, "/api/push/devices", { method: "DELETE", body: { token: tok } });
  check("phone unregistered", removed.status === 200 && (await db.pushDevice.count({ where: { token: tok } })) === 0);
  await db.$disconnect();
}

// Phase 6: LIVE rooms, chat, stage, room passes, gifts and wallet.
async function liveChecks(host, viewer) {
  const started = await call(API, host, "/api/live", {
    method: "POST",
    body: { title: "Parity live", category: "Chat", giftsEnabled: true, guestsEnabled: true, videoProvider: "agora" },
  });
  const liveId = started.data?.stream?.id;
  check("a phone LIVE starts on the API", started.status === 201 && started.servedBy === "fliq-api" && Boolean(liveId), `status ${started.status}, served by ${started.servedBy}`);
  const again = await call(API, host, "/api/live", { method: "POST", body: { title: "Second", category: "Chat", videoProvider: "agora" } });
  const [wBad, aBad] = await Promise.all(
    [WEBSITE, API].map((base) => call(base, host, "/api/live", { method: "POST", body: { category: "Chat" } })),
  );
  check("LIVE without a title refused like the website", aBad.servedBy === "fliq-api" && aBad.status === 422 && JSON.stringify(wBad.data) === JSON.stringify(aBad.data));
  check("starting twice returns the same LIVE", again.status === 200 && again.data?.stream?.id === liveId);
  if (!liveId) return;
  try {
    await same("LIVE list", viewer, "/api/live");
    await same("LIVE list, signed out", null, "/api/live");
    await same("scheduled LIVEs", viewer, "/api/live?status=scheduled");
    await same("one LIVE", viewer, `/api/live/${liveId}`);
    await same("one LIVE, as host", host, `/api/live/${liveId}`);
    await same("missing LIVE", viewer, "/api/live/nope");
    await same("stage, as viewer", viewer, `/api/live/${liveId}/stage`);
    await same("stage, as host", host, `/api/live/${liveId}/stage`);
    await same("gift catalog", null, "/api/gifts");

    const joined = await call(API, viewer, `/api/live/${liveId}/join`, { method: "POST" });
    check("join", joined.status === 200 && joined.servedBy === "fliq-api" && joined.data?.viewerCount >= 1);
    const text = `live parity ${Date.now()}`;
    const chat = await call(API, viewer, `/api/live/${liveId}/chat`, { method: "POST", body: { type: "chat", text } });
    check("chat message", chat.status === 201 && chat.data?.event?.text === text);
    const react = await call(API, viewer, `/api/live/${liveId}/chat`, { method: "POST", body: { type: "reaction", emoji: "❤️" } });
    check("reaction", react.status === 201 && react.data?.event?.type === "reaction");
    const onWebsite = await call(WEBSITE, host, `/api/live/${liveId}/chat`);
    check("website sees the chat message", onWebsite.data?.events?.some((e) => e.text === text));
    await same("chat events", host, `/api/live/${liveId}/chat`);
    const bad = await call(API, viewer, `/api/live/${liveId}/chat`, { method: "POST", body: { type: "shout" } });
    check("bad chat rejected like the website", bad.status === 422 && bad.data?.error === "Invalid message");

    const [wPass, aPass] = await Promise.all([call(WEBSITE, viewer, `/api/live/${liveId}/rtc`), call(API, viewer, `/api/live/${liveId}/rtc`)]);
    const strip = (p) => ({ ...p, token: typeof p?.token === "string" && p.token.length > 20 });
    check(
      "room pass matches the website (viewer can only watch)",
      aPass.servedBy === "fliq-api" && aPass.status === 200 && JSON.stringify(strip(wPass.data)) === JSON.stringify(strip(aPass.data)) && aPass.data.role === "subscriber",
      `website ${wPass.status}, API ${aPass.status}`,
    );
    const hostPass = await call(API, host, `/api/live/${liveId}/rtc`);
    check("host's room pass can send video", hostPass.data?.role === "publisher");

    // Gifts: the ledger refuses without coins, then a credited gift goes through once.
    const gifts = (await call(API, null, "/api/gifts")).data?.gifts ?? [];
    const cheapest = gifts.filter((g) => g.id !== "heart-me").sort((a, b) => a.coinCost - b.coinCost)[0];
    check("there is a gift to send", Boolean(cheapest));
    if (cheapest) {
      const db = new PrismaClient();
      const me = (await call(API, viewer, "/api/auth/me")).data.user;
      await call(API, viewer, "/api/wallet");
      await db.userWallet.update({ where: { userId: me.id }, data: { balance: 0 } });
      const broke = await call(API, viewer, `/api/live/${liveId}/gifts`, { method: "POST", body: { giftId: cheapest.id } });
      check("no coins: gift refused (402 like the website)", broke.status === 402 && broke.data?.error === "Not enough coins for this gift");
      await db.userWallet.update({ where: { userId: me.id }, data: { balance: cheapest.coinCost * 2 } });
      const requestId = `parity-${Date.now()}`;
      const sent = await call(API, viewer, `/api/live/${liveId}/gifts`, { method: "POST", body: { giftId: cheapest.id, requestId } });
      check("gift sent", sent.status === 201 && sent.data?.transaction?.coinAmount === cheapest.coinCost, `status ${sent.status}`);
      const again = await call(API, viewer, `/api/live/${liveId}/gifts`, { method: "POST", body: { giftId: cheapest.id, requestId } });
      check("the same tap twice is charged once", again.status === 200 && again.data?.duplicate === true && again.data?.transaction?.id === sent.data?.transaction?.id);
      const wallet = await same("wallet after the gift", viewer, "/api/wallet");
      check("one gift's coins were taken", wallet?.balance === cheapest.coinCost);
      await same("host's wallet", host, "/api/wallet");
      const received = await same("gifts received, as host", host, `/api/live/${liveId}/gifts`);
      check(
        "the host sees who sent what and for how many coins",
        received?.coins === cheapest.coinCost && received?.gifts?.[0]?.user?.id === me.id && received.gifts[0].gift.name === cheapest.name && received.topGifters?.[0]?.coins === cheapest.coinCost,
      );
      await same("gifts received, not the host", viewer, `/api/live/${liveId}/gifts`);
      const giftEvent = (await call(API, host, `/api/live/${liveId}/chat`)).data?.events?.find((e) => e.type === "gift");
      check("the gift in chat carries its coins", giftEvent?.giftCoins === cheapest.coinCost);
      const own = await call(API, host, `/api/live/${liveId}/gifts`, { method: "POST", body: { giftId: cheapest.id } });
      check("can't gift your own LIVE", own.status === 400 && own.data?.error === "You can't gift your own live");
      await db.$disconnect();
    }

    await same("wallet history", viewer, "/api/wallet/transactions");
    await same("host's wallet history", host, "/api/wallet/transactions");
    await same("wallet history, page 2", viewer, "/api/wallet/transactions?offset=30");

    await roomToolChecks(host, viewer, liveId, text);
    // Each server keeps a room's top gifters for up to 1.5 s (live-goals.ts).
    await new Promise((r) => setTimeout(r, 1700));
    await guestChecks(host, viewer, liveId);
    await pkChecks(host, liveId);

    const left = await call(API, viewer, `/api/live/${liveId}/join`, { method: "DELETE" });
    check("leave", left.status === 200 && left.servedBy === "fliq-api");
  } finally {
    const ended = await call(API, host, `/api/live/${liveId}/end`, { method: "POST" });
    const keys = Object.keys(ended.data?.summary ?? {}).sort().join(",");
    check(
      "the LIVE ends on the API with a summary",
      ended.status === 200 && ended.servedBy === "fliq-api" && keys === "chatCount,coinsEarned,durationSec,newFollowers,peakViewerCount,reactionCount,totalViewers,uniqueViewers",
      `status ${ended.status}, keys ${keys}`,
    );
    await same("ended LIVE", viewer, `/api/live/${liveId}`);
  }
  await scheduledChecks(host);
}

async function guestChecks(host, viewer, liveId) {
  const viewerName = (await call(API, viewer, "/api/auth/me")).data.user.username;
  const ava = await token("ava@fliq.app");

  const notHost = await call(API, viewer, `/api/live/${liveId}/guests/invite`, { method: "POST", body: { username: "ava_miller" } });
  check("only the host can invite", notHost.status === 403 && notHost.servedBy === "fliq-api");
  const hostAsks = await call(API, host, `/api/live/${liveId}/guests/request`, { method: "POST" });
  check("host can't ask to join their own stage", hostAsks.status === 400 && hostAsks.data?.error === "You're already hosting");

  const asked = await call(API, viewer, `/api/live/${liveId}/guests/request`, { method: "POST" });
  check("viewer asks to join the stage", asked.status === 201 && asked.data?.participant?.status === "requested", `status ${asked.status}`);
  const askedAgain = await call(API, viewer, `/api/live/${liveId}/guests/request`, { method: "POST" });
  check("asking twice keeps one request", askedAgain.status === 200 && askedAgain.data?.participant?.id === asked.data?.participant?.id);
  await same("stage with a request, as host", host, `/api/live/${liveId}/stage`);

  const accepted = await call(API, host, `/api/live/${liveId}/guests/invite`, { method: "POST", body: { username: viewerName } });
  check("host accepts the request: viewer is on stage", accepted.status === 201 && accepted.data?.participant?.status === "accepted");
  const dup = await call(API, host, `/api/live/${liveId}/guests/invite`, { method: "POST", body: { username: viewerName } });
  check("inviting someone on stage again is refused", dup.status === 409);

  const muted = await call(API, host, `/api/live/${liveId}/guests/${viewerName}/mute`, { method: "POST" });
  check("host mutes a guest", muted.status === 200 && muted.data?.mutedByHost === true);
  await same("stage with a muted guest", viewer, `/api/live/${liveId}/stage`);
  const unmuted = await call(API, host, `/api/live/${liveId}/guests/${viewerName}/mute`, { method: "DELETE" });
  check("host unmutes a guest", unmuted.status === 200 && unmuted.data?.mutedByHost === false);
  const guestMutes = await call(API, viewer, `/api/live/${liveId}/guests/${viewerName}/mute`, { method: "POST" });
  check("a guest can't mute", guestMutes.status === 403);

  const invited = await call(API, host, `/api/live/${liveId}/guests/invite`, { method: "POST", body: { username: "ava_miller" } });
  check("host invites a viewer", invited.status === 201 && invited.data?.participant?.status === "invited", `status ${invited.status}`);
  const declined = await call(API, ava, `/api/live/${liveId}/guests/respond`, { method: "POST", body: { accept: false } });
  check("invite declined", declined.status === 200 && declined.data?.participant?.status === "declined");
  const none = await call(API, ava, `/api/live/${liveId}/guests/respond`, { method: "POST", body: { accept: true } });
  check("no invite left to answer", none.status === 404 && none.data?.error === "No pending invite for this live");
  await call(API, host, `/api/live/${liveId}/guests/invite`, { method: "POST", body: { username: "ava_miller" } });
  const joinedStage = await call(API, ava, `/api/live/${liveId}/guests/respond`, { method: "POST", body: { accept: true } });
  check("invite accepted: on stage", joinedStage.status === 200 && joinedStage.data?.participant?.status === "accepted");
  const onWebsite = await call(WEBSITE, host, `/api/live/${liveId}/chat`);
  check("website sees the 'joined as a guest' message", onWebsite.data?.events?.some((e) => e.text === "joined as a guest"));
  await same("stage with two guests", host, `/api/live/${liveId}/stage`);

  const removed = await call(API, host, `/api/live/${liveId}/guests/ava_miller`, { method: "DELETE" });
  check("host removes a guest", removed.status === 200 && removed.data?.ok === true);
  const gone = await call(API, host, `/api/live/${liveId}/guests/ava_miller`, { method: "DELETE" });
  check("removing them again: not a guest", gone.status === 404 && gone.data?.error === "This user isn't an active guest");
  const leftStage = await call(API, viewer, `/api/live/${liveId}/guests/${viewerName}`, { method: "DELETE" });
  check("a guest leaves the stage", leftStage.status === 200);
  const reask = await call(API, viewer, `/api/live/${liveId}/guests/request`, { method: "POST" });
  const cancel = await call(API, viewer, `/api/live/${liveId}/guests/request`, { method: "DELETE" });
  check("a request can be taken back", reask.status === 201 && cancel.status === 200 && cancel.data?.ok === true);
  await same("stage after everyone left", host, `/api/live/${liveId}/stage`);
}

async function pkChecks(host, liveId) {
  const ava = await token("ava@fliq.app");
  await same("PK candidates without a LIVE", ava, "/api/pk/candidates");
  const room = await call(API, ava, "/api/live", { method: "POST", body: { title: "Ava PK", category: "Chat", giftsEnabled: true, videoProvider: "agora" } });
  const roomId = room.data?.stream?.id;
  check("a second host goes LIVE", room.status === 201 && Boolean(roomId));
  if (!roomId) return;
  try {
    await same("PK candidates", host, "/api/pk/candidates");
    const self = await call(API, host, "/api/pk", { method: "POST", body: { opponentRoomId: liveId } });
    check("can't battle yourself", self.status === 400 && self.data?.error === "You can't battle yourself");
    const badLength = await call(API, host, "/api/pk", { method: "POST", body: { opponentRoomId: roomId, durationSec: 7 } });
    check("odd PK length refused", badLength.status === 422);

    const challenged = await call(API, host, "/api/pk", { method: "POST", body: { opponentRoomId: roomId, durationSec: 180 } });
    const pkId = challenged.data?.battle?.id;
    check("host challenges to a PK", challenged.status === 201 && challenged.servedBy === "fliq-api" && Boolean(pkId), `status ${challenged.status}`);
    const twice = await call(API, host, "/api/pk", { method: "POST", body: { opponentRoomId: roomId } });
    check("no second PK while one is pending", twice.status === 409);
    const wrong = await call(API, host, `/api/pk/${pkId}/respond`, { method: "POST", body: { accept: true } });
    check("only the challenged host can answer", wrong.status === 404);
    const started = await call(API, ava, `/api/pk/${pkId}/respond`, { method: "POST", body: { accept: true } });
    check("PK accepted: clock starts", started.status === 200 && started.data?.battle?.status === "active");
    await same("stage during a PK", host, `/api/live/${liveId}/stage`);
    await same("other room's stage during a PK", ava, `/api/live/${roomId}/stage`);
    const ended = await call(API, ava, `/api/pk/${pkId}/end`, { method: "POST" });
    check("PK ended early", ended.status === 200 && ended.data?.battle?.status === "ended", `status ${ended.status} ${ended.data?.battle?.status}`);

    const second = await call(API, ava, "/api/pk", { method: "POST", body: { opponentRoomId: liveId } });
    const cancelled = await call(API, ava, `/api/pk/${second.data?.battle?.id}/end`, { method: "POST" });
    check("an unanswered PK invite can be cancelled", second.status === 201 && cancelled.status === 200 && cancelled.data?.ok === true);
  } finally {
    await call(API, ava, `/api/live/${roomId}/end`, { method: "POST" });
  }
}

async function roomToolChecks(host, viewer, liveId, chatText) {
  const events = (await call(API, host, `/api/live/${liveId}/chat`)).data?.events ?? [];
  const msg = events.find((e) => e.text === chatText);
  const noPin = await call(API, viewer, `/api/live/${liveId}/pin`, { method: "POST", body: { eventId: msg?.id } });
  check("viewers can't pin", noPin.status === 403 && noPin.servedBy === "fliq-api");
  const pinned = await call(API, host, `/api/live/${liveId}/pin`, { method: "POST", body: { eventId: msg?.id } });
  check("host pins a message", pinned.status === 200 && pinned.data?.pinnedMessage?.text === chatText, `status ${pinned.status}`);
  const seen = await call(WEBSITE, viewer, `/api/live/${liveId}`);
  check("website sees the pin", JSON.stringify(seen.data ?? {}).includes(chatText));
  const unpinned = await call(API, host, `/api/live/${liveId}/pin`, { method: "DELETE" });
  check("host unpins", unpinned.status === 200);

  const viewerName = (await call(API, viewer, "/api/auth/me")).data.user.username;
  const notHost = await call(API, viewer, `/api/live/${liveId}/moderators`, { method: "POST", body: { username: viewerName } });
  check("only the host adds moderators", notHost.status === 403 && notHost.data?.error === "Only the host can assign moderators");
  const added = await call(API, host, `/api/live/${liveId}/moderators`, { method: "POST", body: { username: viewerName } });
  check("host adds a moderator", added.status === 201 && added.data?.moderator?.user?.username === viewerName, `status ${added.status}`);
  await same("moderators", host, `/api/live/${liveId}/moderators`);
  if (msg) {
    const deleted = await call(API, viewer, `/api/live/${liveId}/chat/${msg.id}`, { method: "DELETE" });
    check("a moderator deletes a chat message", deleted.status === 200 && deleted.servedBy === "fliq-api", `status ${deleted.status}`);
    const gone = await call(WEBSITE, host, `/api/live/${liveId}/chat`);
    check("website shows it as deleted", gone.data?.events?.some((e) => e.id === msg.id && e.deleted === true && !e.text));
  }
  const removed = await call(API, host, `/api/live/${liveId}/moderators/${viewerName}`, { method: "DELETE" });
  check("host removes the moderator", removed.status === 200);
  const reconnect = await call(API, viewer, `/api/live/${liveId}/reconnect`, { method: "POST" });
  check("only the host reports reconnects", reconnect.status === 403);
  const hostReconnect = await call(API, host, `/api/live/${liveId}/reconnect`, { method: "POST" });
  check("host reconnect logged", hostReconnect.status === 200 && hostReconnect.servedBy === "fliq-api");
  const notScheduled = await call(API, viewer, `/api/live/${liveId}/remind`, { method: "POST" });
  check("can't set a reminder for a LIVE that's on air", notScheduled.status === 400);
}

async function scheduledChecks(host) {
  const when = new Date(Date.now() + 3600_000).toISOString();
  const past = await call(API, host, "/api/live", { method: "POST", body: { title: "Later", category: "Chat", scheduledFor: new Date(Date.now() - 60_000).toISOString() } });
  check("scheduling in the past is refused", past.status === 422 && past.data?.error === "Pick a time in the future");
  const scheduled = await call(API, host, "/api/live", { method: "POST", body: { title: "Later", category: "Chat", scheduledFor: when } });
  const id = scheduled.data?.stream?.id;
  check("a LIVE is scheduled", scheduled.status === 201 && scheduled.data?.stream?.status === "scheduled");
  if (!id) return;
  await same("scheduled LIVEs include it", host, "/api/live?status=scheduled");
  const viewer = await token("noah@fliq.app");
  const reminded = await call(API, viewer, `/api/live/${id}/remind`, { method: "POST" });
  check("viewer sets a reminder", reminded.status === 200 && reminded.data?.reminding === true && reminded.servedBy === "fliq-api");
  const unreminded = await call(API, viewer, `/api/live/${id}/remind`, { method: "DELETE" });
  check("and removes it", unreminded.status === 200 && unreminded.data?.reminding === false);
  const notHost = await call(API, viewer, `/api/live/${id}/go-live`, { method: "POST" });
  check("only the host can start it", notHost.status === 403);
  const live = await call(API, host, `/api/live/${id}/go-live`, { method: "POST" });
  check("the scheduled LIVE starts", live.status === 200 && live.data?.stream?.status === "live");
  const twice = await call(API, host, `/api/live/${id}/go-live`, { method: "POST" });
  check("it can't start twice", twice.status === 400);
  const ended = await call(API, host, `/api/live/${id}/end`, { method: "POST" });
  check("and ends", ended.status === 200);
}

main()
  .catch((err) => {
    console.error(err);
    failures++;
  })
  .finally(() => {
    console.log(failures ? `\n${failures} check(s) failed` : "\nAll parity checks passed");
    process.exit(failures ? 1 : 0);
  });
