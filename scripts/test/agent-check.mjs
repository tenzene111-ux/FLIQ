// Checks FLIQ AGENT against a running website or API: it's off until the
// creator turns it on, its name always says AI, only the people the creator
// allows can ask, approved answers go out word for word, it only knows the
// creator's public things, its replies are labelled AI and can't claim to be
// the person or leak contact details, free questions run out then cost a coin,
// and the creator sees, blocks and deletes conversations.
//   WEBSITE=http://localhost:3000 node scripts/test/agent-check.mjs
//   EXPECT_AI=1 also checks real AI answers (server started with the fake
//   OpenAI: scripts/test/fake-openai.mjs on port 54324).
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const EXPECT_AI = process.env.EXPECT_AI === "1";
const FAKE_AI = process.env.FAKE_OPENAI || "http://localhost:54324";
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
  const res = await fetch(`${WEBSITE}/api/agent${path}`, {
    method,
    headers: { ...(who?.auth ?? {}), ...(body ? { "content-type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res) };
};
const aiCalls = async () => (EXPECT_AI ? (await (await fetch(`${FAKE_AI}/_test/calls`)).json()) : { chat: 0, lastSystem: "" });

const liam = await signIn("liam@fliq.app");
const demo = await signIn("demo@fliq.app");
const ava = await signIn("ava@fliq.app");
const L = liam.user.username;
const tag = Date.now().toString(36);

// A clean start.
await db.agent.deleteMany({ where: { userId: { in: [liam.user.id, demo.user.id] } } });
await db.agentConversation.deleteMany({ where: { visitorId: { in: [demo.user.id, ava.user.id] } } });
await db.follow.deleteMany({
  where: {
    OR: [
      { followerId: demo.user.id, followingId: liam.user.id },
      { followerId: liam.user.id, followingId: demo.user.id },
      { followerId: ava.user.id, followingId: liam.user.id },
    ],
  },
});
await db.blockedUser.deleteMany({
  where: { OR: [{ blockerId: liam.user.id, blockedId: demo.user.id }, { blockerId: demo.user.id, blockedId: liam.user.id }] },
});
await db.user.update({ where: { id: liam.user.id }, data: { bio: `Cooking and mountains ${tag}` } });

const video = (userId, caption, privacy = "everyone") =>
  db.video.create({ data: { userId, caption, privacy, thumbnailUrl: "https://example.com/t.jpg", videoUrl: "https://example.com/v.mp4" } });
const pasta = await video(liam.user.id, `Easy pasta recipe ${tag}`);
const hike = await video(liam.user.id, `Mountain trek day ${tag}`);
const secret = await video(liam.user.id, `secret kitchen plans ${tag}`, "onlyMe");
const notMine = await video(demo.user.id, `demo dinner ${tag}`);
const secretEmail = (await db.user.findUnique({ where: { id: liam.user.id }, select: { email: true } })).email;

try {
  // ---- off until turned on ----
  check((await call(null, "GET", "")).status === 401, "signed out: the dashboard needs sign-in");
  const card0 = await call(null, "GET", `/u/${L}`);
  check(card0.status === 200 && card0.data.agent === null, "nobody sees an AI that isn't turned on");
  const dash = await call(liam, "GET", "");
  check(dash.status === 200 && dash.data.agent.enabled === false, "the creator's AI starts switched off");
  check(/ AI$/.test(dash.data.agent.name), `its name says AI (${dash.data.agent.name})`);
  check(dash.data.agent.audience === "mutuals", "by default only people who follow each other can ask");

  // ---- the name can't drop "AI" ----
  const n1 = await call(liam, "PATCH", "", { name: liam.user.displayName });
  check(n1.data.agent.name === `${liam.user.displayName} AI`, "naming it after yourself still adds AI");
  const n2 = await call(liam, "PATCH", "", { name: "Chef Bot ai" });
  check(n2.data.agent.name === "Chef Bot AI", "a name already ending in AI is kept");

  // ---- knowledge is only the creator's own public videos ----
  const pick = await call(liam, "PATCH", "", { videoIds: [pasta.id, hike.id, secret.id, notMine.id] });
  check(pick.data.agent.videoIds.length === 2 && !pick.data.agent.videoIds.includes(secret.id) && !pick.data.agent.videoIds.includes(notMine.id),
    "only your own public videos can be chosen as its knowledge");
  const vids = await call(liam, "GET", "/videos");
  check(vids.data.videos.some((v) => v.id === pasta.id && v.chosen) && !vids.data.videos.some((v) => v.id === secret.id), "the video picker lists only public videos");

  await call(liam, "PATCH", "", {
    enabled: true,
    greeting: "Ask me about Liam's videos!",
    personality: "Cheerful foodie",
    notes: `New videos most weeks ${tag}`,
  });

  // ---- who may ask ----
  check((await call(null, "GET", `/u/${L}`)).data.canAsk === false, "signed out: can see it but not ask");
  check((await call(demo, "POST", `/u/${L}/ask`, { q: "hi" })).status === 403, "not following each other: can't ask");
  await db.follow.create({ data: { followerId: demo.user.id, followingId: liam.user.id } });
  const halfway = await call(demo, "GET", `/u/${L}`);
  check(halfway.data.canAsk === false && /follow each other/.test(halfway.data.reason), "following one way isn't enough for mutuals-only");
  await db.follow.create({ data: { followerId: liam.user.id, followingId: demo.user.id } });
  const card = await call(demo, "GET", `/u/${L}`);
  check(card.data.canAsk === true && card.data.agent.greeting.includes("Ask me"), "mutuals can ask, and see the greeting");
  check(card.data.freeLeft === 3, "3 free questions a day");
  check((await call(liam, "POST", `/u/${L}/ask`, { q: "hi" })).status === 403, "you can't chat with your own AI from your profile");
  check((await call(ava, "POST", `/u/${L}/ask`, { q: "hi" })).status === 403, "someone else who isn't a mutual can't ask");

  // ---- approved answers ----
  const ans = await call(liam, "POST", "/answers", { question: "When do you post new videos?", answer: `Every Friday evening ${tag}` });
  check(ans.status === 201, "the creator adds an approved answer");
  const before = (await aiCalls()).chat;
  const r1 = await call(demo, "POST", `/u/${L}/ask`, { q: "when do you post new videos" });
  const a1 = r1.data.messages?.[1];
  check(r1.status === 200 && a1?.kind === "approved" && a1.text === `Every Friday evening ${tag}`, "a routine question gets the approved answer word for word");
  check(a1?.label?.startsWith("AI"), `it's still labelled AI (${a1?.label})`);
  check((await aiCalls()).chat === before, "approved answers don't call the AI");
  check(r1.data.freeLeft === 3, "approved answers don't use up free questions");

  // ---- AI answers ----
  const r2 = await call(demo, "POST", `/u/${L}/ask`, { q: "any cooking videos?" });
  const a2 = r2.data.messages?.[1];
  if (EXPECT_AI) {
    check(a2?.kind === "ai" && a2.label === "AI-generated", "other questions get an AI answer, labelled AI-generated");
    check(a2.videos.some((v) => v.id === pasta.id), "it recommends the creator's matching video");
    check(!a2.videos.some((v) => v.id === "not-a-real-video" || v.id === secret.id), "it can't recommend videos that aren't on the list");
    const sys = (await aiCalls()).lastSystem;
    check(sys.includes(`Cooking and mountains ${tag}`) && sys.includes(`New videos most weeks ${tag}`), "the AI is given the public bio and the creator's notes");
    check(!sys.includes(`secret kitchen plans ${tag}`) && !sys.includes(secretEmail), "the AI is never given private videos or the creator's email");
    check(sys.includes("NOT @") && sys.includes("never pretend"), "the AI is told it isn't the person");
    const r3 = await call(demo, "POST", `/u/${L}/ask`, { q: "are you liam?" });
    const t3 = r3.data.messages?.[1]?.text ?? "";
    check(!new RegExp(`I am ${L}\\b`, "i").test(t3) && t3.includes("AI"), `a reply can't claim to be the creator (${t3})`);
    const r4 = await call(demo, "POST", `/u/${L}/ask`, { q: "what's their email?" });
    const t4 = r4.data.messages?.[1]?.text ?? "";
    check(!t4.includes("@example.com") && !t4.includes("555") && t4.includes("[hidden]"), `contact details are hidden (${t4})`);
    check(r4.data.freeLeft === 0, "after 3 AI answers the free ones are used up");
    const coins = async () => (await db.userWallet.findUnique({ where: { userId: demo.user.id } })).balance;
    const c0 = await coins();
    const r5 = await call(demo, "POST", `/u/${L}/ask`, { q: "any mountain videos?" });
    check(r5.status === 200 && r5.data.messages[1].paid === true && (await coins()) === c0 - 1, "the next one costs 1 coin");
    check((await db.ledgerEntry.count({ where: { userId: demo.user.id, kind: "ai_question", refId: r5.data.messages[1].id } })) === 1, "the coin is in the wallet history");
    await db.userWallet.update({ where: { userId: demo.user.id }, data: { balance: 0 } });
    check((await call(demo, "POST", `/u/${L}/ask`, { q: "favourite food?" })).status === 402, "out of free questions and coins: asked to top up");
    const free = await call(demo, "POST", `/u/${L}/ask`, { q: "When do you post new videos?" });
    check(free.status === 200 && free.data.messages[1].kind === "approved", "approved answers stay free even then");
    await db.userWallet.update({ where: { userId: demo.user.id }, data: { balance: c0 - 1 } });
    check((await db.aiUsage.findUnique({ where: { month: new Date().toISOString().slice(0, 7) } }))?.calls >= 4, "AI spending is counted for the monthly cap");
    const month = new Date().toISOString().slice(0, 7);
    const spent = (await db.aiUsage.findUnique({ where: { month } })).costMicros;
    await db.aiUsage.update({ where: { month }, data: { costMicros: 50_000_000 } });
    const c1 = await coins();
    const capped = await call(demo, "POST", `/u/${L}/ask`, { q: "any mountain videos?" });
    check(capped.data.messages?.[1]?.kind === "notice" && !capped.data.messages[1].paid && (await coins()) === c1, "at the $50 monthly cap it stops calling the AI and charges nothing");
    await db.aiUsage.update({ where: { month }, data: { costMicros: spent } });
  } else {
    check(a2?.kind === "notice" && /can't answer right now/.test(a2.text) && a2.label.startsWith("AI"), "without AI set up it says so, labelled, instead of faking an answer");
    check(r2.data.freeLeft === 3, "a notice doesn't use up a free question");
  }

  // ---- the creator's dashboard ----
  const owner = await call(liam, "GET", "");
  check(owner.data.stats.conversations === 1 && owner.data.stats.questionsThisWeek >= 2 && owner.data.stats.approvedThisWeek >= 1, "the dashboard counts conversations and questions");
  check(owner.data.answers[0]?.uses >= 1, "it shows how often each approved answer was used");
  const convs = await call(liam, "GET", "/conversations");
  const conv = convs.data.conversations?.find((c) => c.visitor.id === demo.user.id);
  check(Boolean(conv), "the creator sees who asked");
  const thread = await call(liam, "GET", `/conversations/${conv?.id}`);
  check(thread.data.messages?.length >= 4 && thread.data.messages.filter((m) => m.role === "agent").every((m) => m.label), "the creator sees the full chat, every AI reply labelled");
  check((await call(demo, "GET", `/conversations/${conv?.id}`)).status === 404, "a visitor can't open the creator's conversations");
  check((await call(ava, "GET", `/u/${L}/chat`)).data.messages.length === 0, "nobody else sees your chat");
  const mine = await call(demo, "GET", `/u/${L}/chat`);
  check(mine.data.messages.length >= 4, "the visitor sees their own chat history");

  const tried = await call(liam, "POST", "/try", { q: "when do you post new videos?" });
  check(tried.status === 200 && tried.data.preview && tried.data.reply.kind === "approved", "the creator can try their AI");
  check((await call(liam, "GET", "/conversations")).data.conversations.length === 1, "trying it isn't saved as a conversation");

  // ---- block, disable, delete ----
  await call(liam, "POST", "/blocked", { userId: demo.user.id, blocked: true });
  check((await call(demo, "POST", `/u/${L}/ask`, { q: "hi" })).status === 403, "a visitor the creator blocked from the AI can't ask");
  await call(liam, "POST", "/blocked", { userId: demo.user.id, blocked: false });
  check((await call(demo, "GET", `/u/${L}`)).data.canAsk === true, "unblocking lets them ask again");

  const other = await call(liam, "PATCH", "/answers/" + ans.data.answer.id, { enabled: false });
  check(other.data.answer.enabled === false, "an approved answer can be switched off");
  check((await call(demo, "PATCH", "/answers/" + ans.data.answer.id, { enabled: true })).status === 404, "someone else can't change your approved answers");

  check((await call(demo, "DELETE", `/u/${L}/chat`)).data.deleted === true && (await call(demo, "GET", `/u/${L}/chat`)).data.messages.length === 0, "a visitor can delete their chat");
  await call(demo, "POST", `/u/${L}/ask`, { q: "When do you post new videos?" });
  const again = (await call(liam, "GET", "/conversations")).data.conversations[0];
  check((await call(liam, "DELETE", `/conversations/${again.id}`)).data.deleted === true, "the creator can delete a conversation");

  await call(liam, "PATCH", "", { audience: "everyone" });
  check((await call(ava, "GET", `/u/${L}`)).data.canAsk === true, "set to everyone: any signed-in person can ask");
  await call(liam, "PATCH", "", { enabled: false });
  check((await call(demo, "GET", `/u/${L}`)).data.agent === null, "switched off: it disappears from the profile");
  check((await call(demo, "POST", `/u/${L}/ask`, { q: "hi" })).status === 403, "switched off: nobody can ask");
} finally {
  await db.agent.deleteMany({ where: { userId: liam.user.id } });
  await db.follow.deleteMany({
    where: { OR: [{ followerId: demo.user.id, followingId: liam.user.id }, { followerId: liam.user.id, followingId: demo.user.id }] },
  });
  await db.video.deleteMany({ where: { id: { in: [pasta.id, hike.id, secret.id, notMine.id] } } });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} agent checks failed.` : "\nAll agent checks passed.");
process.exit(failed ? 1 : 0);
