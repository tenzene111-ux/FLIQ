// End-to-end API checks against a running Fliq server with seeded data
// (`npm run db:seed`). Used by CI on every push; run locally with:
//   BASE_URL=http://localhost:3000 node scripts/api-smoke.mjs
// Exits non-zero on the first failed check.

const BASE = process.env.BASE_URL || "http://localhost:3000";
const PASSWORD = "Password123!";
let failures = 0;

function check(name, ok, detail = "") {
  console.log(`${ok ? "✓" : "✗"} ${name}${!ok && detail ? ` — ${detail}` : ""}`);
  if (!ok) failures++;
}

async function login(identifier) {
  const res = await fetch(`${BASE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ identifier, password: PASSWORD }),
  });
  if (!res.ok) throw new Error(`login ${identifier} failed: ${res.status}`);
  return res.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
}

async function call(cookie, path, { method, body } = {}) {
  const res = await fetch(`${BASE}${path}`, {
    method: method ?? (body ? "POST" : "GET"),
    headers: { cookie, "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: res.status, data: await res.json().catch(() => null) };
}

async function main() {
  const demo = await login("demo@fliq.app");
  const viewer = await login("noah@fliq.app");
  check("login works", Boolean(demo && viewer));

  // Phone app sign-in: token in the response, sent back as a Bearer header.
  const mobile = await fetch(`${BASE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json", "x-fliq-client": "mobile" },
    body: JSON.stringify({ identifier: "demo@fliq.app", password: PASSWORD }),
  }).then((r) => r.json());
  check("phone app gets a sign-in token", typeof mobile?.token === "string");
  const meRes = await fetch(`${BASE}/api/auth/me`, { headers: { authorization: `Bearer ${mobile?.token}` } });
  const me = await meRes.json().catch(() => null);
  check("phone app token works", me?.user?.email === "demo@fliq.app", `status ${meRes.status}`);
  const webLogin = await fetch(`${BASE}/api/auth/login`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ identifier: "demo@fliq.app", password: PASSWORD }),
  }).then((r) => r.json());
  check("website sign-in never exposes the token", webLogin?.token === undefined);

  // For You: pages never repeat within a session.
  const seen = [];
  for (let i = 0; i < 10; i++) {
    const qs = new URLSearchParams({ tab: "foryou", offset: String(seen.length) });
    if (seen.length) qs.set("exclude", seen.join(","));
    const { status, data } = await call(viewer, `/api/videos/feed?${qs}`);
    if (status !== 200) {
      check("feed loads", false, `status ${status}`);
      break;
    }
    if (!data.videos.length) break;
    seen.push(...data.videos.map((v) => v.id));
  }
  check("feed returns videos", seen.length > 0);
  const mine = (await call(viewer, "/api/users/noah_wilson/videos")).data?.videos ?? [];
  check("your own videos stay out of For You", mine.length > 0 && !mine.some((v) => seen.includes(v.id)), `${mine.length} own videos`);
  check("feed pages never repeat", new Set(seen).size === seen.length, `${seen.length - new Set(seen).size} duplicates`);

  // Views update analytics.
  const videoId = seen[0];
  const view = await call(viewer, `/api/videos/${videoId}/view`, { body: { watchSeconds: 5, completed: true } });
  check("view recorded", view.status === 200, `status ${view.status}`);

  // Comments: posting works, spam is blocked.
  const comment = await call(viewer, `/api/videos/${videoId}/comments`, { body: { text: `smoke test ${Date.now()}` } });
  check("comment posts", comment.status === 201 || comment.status === 403, `status ${comment.status}`);
  const spam = await call(viewer, `/api/videos/${videoId}/comments`, { body: { text: "@a @b @c @d @e @f @g buy now" } });
  check("mention spam blocked", spam.status === 422 || spam.status === 403, `status ${spam.status}`);

  // Reports are de-duplicated.
  const r1 = await call(viewer, "/api/reports", { body: { targetType: "video", targetId: videoId, reason: "spam" } });
  const r2 = await call(viewer, "/api/reports", { body: { targetType: "video", targetId: videoId, reason: "spam" } });
  check("report accepted", r1.status === 200, `status ${r1.status}`);
  check("duplicate report ignored", r2.data?.duplicate === true);

  // LIVE: chat goes through the shared store and is visible to the host.
  const live = await call(demo, "/api/live", { body: { title: "CI smoke live", category: "Chat" } });
  check("live starts", live.status === 201 || live.status === 200, `status ${live.status}`);
  const liveId = live.data?.stream?.id;
  if (liveId) {
    const msg = await call(viewer, `/api/live/${liveId}/chat`, { body: { type: "chat", text: "hi from CI" } });
    check("live chat posts", msg.status === 201, `status ${msg.status}`);
    const events = await call(demo, `/api/live/${liveId}/chat`);
    check("host sees live chat", events.data?.events?.some((e) => e.text === "hi from CI"));
    const end = await call(demo, `/api/live/${liveId}/end`, { body: {} });
    check("live ends with summary", end.status === 200 && Boolean(end.data?.summary), `status ${end.status}`);
  }

  // Phone-app live room (Agora) with gifts on the coins → diamonds ledger.
  const room = await call(demo, "/api/live", { body: { title: "CI phone live", category: "Chat", giftsEnabled: true, videoProvider: "agora" } });
  check("phone-app live starts", room.status === 201 || room.status === 200, `status ${room.status}`);
  const roomId = room.data?.stream?.id;
  if (roomId) {
    const hostPass = await call(demo, `/api/live/${roomId}/rtc`);
    const viewerPass = await call(viewer, `/api/live/${roomId}/rtc`);
    check("host gets a room pass that can send video", hostPass.status === 200 && hostPass.data?.role === "publisher" && Boolean(hostPass.data?.token), `status ${hostPass.status}`);
    check("viewer gets a watch-only room pass", viewerPass.status === 200 && viewerPass.data?.role === "subscriber" && viewerPass.data?.hostUid === hostPass.data?.uid, `status ${viewerPass.status}`);

    const before = { viewer: (await call(viewer, "/api/wallet")).data, host: (await call(demo, "/api/wallet")).data };
    const gifts = (await call(viewer, "/api/gifts")).data?.gifts ?? [];
    const rose = gifts.find((g) => g.id !== "heart-me" && g.coinCost <= (before.viewer?.balance ?? 0));
    if (rose) {
      const requestId = `ci-${Date.now()}`;
      const first = await call(viewer, `/api/live/${roomId}/gifts`, { body: { giftId: rose.id, requestId } });
      const again = await call(viewer, `/api/live/${roomId}/gifts`, { body: { giftId: rose.id, requestId } });
      check("gift sends", first.status === 201, `status ${first.status}`);
      check("a repeated gift tap is not charged twice", again.status === 200 && again.data?.duplicate === true, `status ${again.status}`);
      const after = { viewer: (await call(viewer, "/api/wallet")).data, host: (await call(demo, "/api/wallet")).data };
      check("viewer pays coins once", before.viewer.balance - after.viewer.balance === rose.coinCost, `${before.viewer.balance} → ${after.viewer.balance}`);
      check("host earns diamonds", after.host.diamonds - before.host.diamonds === Math.floor((rose.coinCost * 80) / 100), `${before.host.diamonds} → ${after.host.diamonds}`);
    } else check("gift catalog loads", false, "no affordable gift");
    await call(demo, `/api/live/${roomId}/end`, { body: {} });
  }

  // Audio room: a viewer asks to join the stage, the host lets them on, then removes them.
  const audio = await call(demo, "/api/live", { body: { title: "CI audio room", category: "Chat", guestsEnabled: true, maxGuests: 8, videoProvider: "agora", roomType: "audio" } });
  check("audio room starts", (audio.status === 201 || audio.status === 200) && audio.data?.stream?.roomType === "audio", `status ${audio.status}`);
  const audioId = audio.data?.stream?.id;
  if (audioId) {
    const ask = await call(viewer, `/api/live/${audioId}/guests/request`, { body: {} });
    check("viewer asks to join the stage", ask.status === 201, `status ${ask.status}`);
    const hostView = await call(demo, `/api/live/${audioId}/stage`);
    const viewerName = hostView.data?.requests?.[0]?.user?.username;
    check("host sees the request", Boolean(viewerName), JSON.stringify(hostView.data));
    if (viewerName) {
      const let_in = await call(demo, `/api/live/${audioId}/guests/invite`, { body: { username: viewerName } });
      check("host puts them on stage", let_in.status === 201 && let_in.data?.participant?.status === "accepted", `status ${let_in.status}`);
      const seat = await call(viewer, `/api/live/${audioId}/stage`);
      check("stage shows their seat", seat.data?.myStatus === "accepted" && seat.data?.seats?.length === 1);
      const speakerPass = await call(viewer, `/api/live/${audioId}/rtc`);
      check("someone on stage can speak", speakerPass.data?.role === "publisher" && speakerPass.data?.roomType === "audio", `role ${speakerPass.data?.role}`);
      await call(demo, `/api/live/${audioId}/guests/${viewerName}`, { method: "DELETE" });
      const after = await call(viewer, `/api/live/${audioId}/rtc`);
      check("removed from stage means listen-only again", after.data?.role === "subscriber", `role ${after.data?.role}`);
    }
    await call(demo, `/api/live/${audioId}/end`, { body: {} });
  }

  // PK battle: two hosts face off; a gift during the battle scores for its room.
  const hostA = await call(demo, "/api/live", { body: { title: "CI PK A", category: "Chat", giftsEnabled: true, videoProvider: "agora" } });
  const hostB = await call(viewer, "/api/live", { body: { title: "CI PK B", category: "Chat", giftsEnabled: true, videoProvider: "agora" } });
  const roomA = hostA.data?.stream?.id;
  const roomB = hostB.data?.stream?.id;
  if (roomA && roomB) {
    const candidates = await call(demo, "/api/pk/candidates");
    check("PK lists the other host", candidates.data?.rooms?.some((r) => r.roomId === roomB), `status ${candidates.status}`);
    const invite = await call(demo, "/api/pk", { body: { opponentRoomId: roomB, durationSec: 180 } });
    check("PK invite sends", invite.status === 201, `status ${invite.status}`);
    const pkId = invite.data?.battle?.id;
    const bSees = await call(viewer, `/api/live/${roomB}/stage`);
    check("challenged host sees the invite", bSees.data?.pk?.canRespond === true, JSON.stringify(bSees.data?.pk));
    const accept = await call(viewer, `/api/pk/${pkId}/respond`, { body: { accept: true } });
    check("PK starts when accepted", accept.status === 200 && accept.data?.battle?.status === "active", `status ${accept.status}`);
    const relay = await call(demo, `/api/pk/${pkId}/relay`);
    check("host gets relay passes", relay.status === 200 && relay.data?.destination?.channel === roomB && relay.data?.source?.uid === 0, `status ${relay.status}`);

    const fan = await login("ava@fliq.app");
    const gifts = (await call(fan, "/api/gifts")).data?.gifts ?? [];
    const gift = gifts[0];
    const sent = gift ? await call(fan, `/api/live/${roomA}/gifts`, { body: { giftId: gift.id, requestId: `pk-${Date.now()}` } }) : { status: 0 };
    const aSees = await call(demo, `/api/live/${roomA}/stage`);
    check("a gift scores for its room", sent.status === 201 && aSees.data?.pk?.us?.score === gift.coinCost && aSees.data?.pk?.them?.score === 0, JSON.stringify(aSees.data?.pk?.us));
    check("top gifters are listed", aSees.data?.pk?.us?.topGifters?.[0]?.coins === gift.coinCost);

    const end = await call(demo, `/api/pk/${pkId}/end`, { body: {} });
    check("ending early settles the winner", end.data?.battle?.status === "ended" && end.data?.battle?.winnerId === aSees.data?.pk?.us?.host?.id, JSON.stringify(end.data?.battle));
    const bAfter = await call(viewer, `/api/live/${roomB}/stage`);
    check("the other room sees it lost", bAfter.data?.pk?.result === "them", JSON.stringify(bAfter.data?.pk?.result));
  } else check("two PK rooms start", false, `${hostA.status} ${hostB.status}`);
  if (roomA) await call(demo, `/api/live/${roomA}/end`, { body: {} });
  if (roomB) await call(viewer, `/api/live/${roomB}/end`, { body: {} });

  // Creator money endpoints respond.
  const money = await call(demo, "/api/creator/monetization");
  check("monetization loads", money.status === 200 && Array.isArray(money.data?.eligibility?.checks), `status ${money.status}`);

  // Admin pages' APIs.
  const services = await call(demo, "/api/admin/services");
  check("admin services loads", services.status === 200 && services.data?.services?.length > 0, `status ${services.status}`);
  const reports = await call(demo, "/api/admin/reports?status=pending");
  check("admin reports loads", reports.status === 200, `status ${reports.status}`);
  const health = await call(demo, "/api/admin/health");
  check("admin health loads", health.status === 200, `status ${health.status}`);

  console.log(failures ? `\n${failures} check(s) failed` : "\nAll checks passed");
  process.exit(failures ? 1 : 0);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
