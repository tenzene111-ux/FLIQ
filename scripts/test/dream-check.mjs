// Checks FLIQ DREAM against running servers: prompts with copyright and
// safety checks, the background pipeline (storyboard, pictures, video) run by
// the AWS API's worker, refusals and blocked pictures, coins and refunds,
// free daily uses, sharing (private, link, public), story progress with
// choices, reports, cancelling and deleting.
//   WEBSITE=http://localhost:3000 MAKER=http://localhost:4000 node scripts/test/dream-check.mjs
// MAKER is the server with the AI keys (the API in CI); reads and shares are
// also checked through WEBSITE. The fake providers are scripts/test/fake-openai.mjs.
import { PrismaClient } from "@prisma/client";

const WEBSITE = process.env.WEBSITE || "http://localhost:3000";
const MAKER = process.env.MAKER || WEBSITE;
const FAKE = process.env.FAKE_AI || "http://localhost:54324";
// The worker below runs in this process, against the same fake providers.
process.env.OPENAI_API_KEY ??= "sk-test";
process.env.OPENAI_API_BASE ??= `${FAKE}/v1`;
process.env.GEMINI_API_KEY ??= "gm-test";
process.env.GEMINI_API_BASE ??= `${FAKE}/v1beta`;

const db = new PrismaClient();
let failed = 0;
const check = (ok, what) => {
  console.log(`${ok ? "✓" : "✗"} ${what}`);
  if (!ok) failed++;
};
const json = async (res) => res.json().catch(() => ({}));

async function signIn(identifier) {
  for (let attempt = 0; attempt < 12; attempt++) {
    const res = await fetch(`${MAKER}/api/auth/login`, {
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
// Each call looks like it comes from its own address, so these checks don't
// trip the per-minute limit on new dreams (6 a minute for real people).
let n = 0;
const at = (base) => async (who, method, path, body) => {
  const res = await fetch(`${base}/api/dream${path}`, {
    method,
    headers: {
      ...(who?.auth ?? {}),
      ...(body ? { "content-type": "application/json" } : {}),
      "x-forwarded-for": `10.77.${Math.floor(n / 250) % 250}.${(n++ % 250) + 1}`,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  return { status: res.status, data: await json(res), servedBy: res.headers.get("x-served-by") };
};
const call = at(MAKER);
const web = at(WEBSITE);

const worker = await import(new URL("../../backend/dist/core/dream.js", import.meta.url).href);
/** Runs jobs until none are left (the API's own worker may help). */
async function drain() {
  for (let i = 0; i < 30; i++) {
    await worker.runDreamJobs({ wait: true });
    const left = await db.dreamJob.count({ where: { status: { in: ["queued", "running"] }, dream: { userId: { in: ids } } } });
    if (!left) return;
    await db.dreamJob.updateMany({ where: { status: "queued", dream: { userId: { in: ids } } }, data: { runAfter: new Date() } });
    await new Promise((r) => setTimeout(r, 300));
  }
}

const demo = await signIn("demo@fliq.app");
const noah = await signIn("noah@fliq.app");
const ava = await signIn("ava@fliq.app");
const jess = await signIn("jessica@fliq.app");
const people = [demo, noah, ava, jess];
const ids = people.map((p) => p.user.id);
const [D] = ids;
const started = new Date();
const wallet = async (id) => (await db.userWallet.findUnique({ where: { userId: id } }))?.balance;

const savedWallets = await db.userWallet.findMany({ where: { userId: { in: ids } } });
const cleanUp = () => db.dream.deleteMany({ where: { userId: { in: ids } } });
await cleanUp();
for (const id of ids) await db.userWallet.upsert({ where: { userId: id }, create: { userId: id, balance: 1000 }, update: { balance: 1000 } });

try {
  // ---------- asking ----------
  check((await call(null, "GET", "")).status === 401, "signed out people can't list dreams");
  check((await call(null, "GET", "/DNOPE12")).status === 404, "unknown dreams are not found");
  const start = await call(demo, "GET", "");
  check(start.data.prices?.freeStoriesLeft === 3 && start.data.prices.imageCoins === 15 && start.data.prices.storiesOn, "today's free stories and prices are shown");
  if (MAKER.includes(":4000")) check(start.servedBy === "fliq-api", "the AWS API answers FLIQ DREAM itself");
  check((await call(demo, "POST", "", { prompt: "short" })).status === 400, "a prompt needs a few words");
  const ip = await call(demo, "POST", "", { prompt: "Pikachu and friends go on an adventure in the mountains" });
  check(ip.status === 422 && /belongs to someone else/.test(ip.data.error), "famous characters are refused (copyright)");
  const unsafe = await call(demo, "POST", "", { prompt: "A story where fliq-test-unsafe things happen to people" });
  check(unsafe.status === 422, "unsafe prompts are refused by the safety check");
  check((await db.dream.count({ where: { userId: D } })) === 0, "refused prompts don't make anything or use a free story");

  // ---------- the pipeline ----------
  const first = await call(demo, "POST", "", { prompt: "A small fox with a glowing tail saves her valley from endless night", style: "storybook" });
  check(first.status === 201 && first.data.dream.status === "queued" && first.data.dream.coinsCharged === 0, "the first illustrated dream today is free and queued");
  check(first.data.dream.ai?.includes("Made with AI"), "dreams are labelled as made with AI");
  const code = first.data.dream.code;
  check((await db.dreamJob.count({ where: { dream: { code }, kind: "storyboard" } })) === 1, "a background job is queued for the story");
  await drain();
  const done = (await call(demo, "GET", `/${code}`)).data.dream;
  check(done?.status === "ready" && done.title === "The Lantern Fox" && done.startScene === "s1", "the worker writes the storyboard");
  check(done?.scenes.length === 4 && !done.scenes.some((s) => s.key === "s9"), "scenes nobody can reach are dropped");
  check(done?.scenes.every((s) => s.imageStatus === "done" && s.imageUrl), "every scene gets a picture");
  check(done?.scenes.filter((s) => s.choices.length === 0).length === 2, "the story has two endings");
  const job = await db.dreamJob.findMany({ where: { dream: { code } } });
  check(job.length === 5 && job.every((j) => j.status === "done"), "one story job and one picture job per scene, all done");
  check((await db.dream.findUnique({ where: { code } })).costMicros > 0, "the provider cost is tracked for the spending cap");

  const second = await call(demo, "POST", "", { prompt: "CUTOFF A robot gardener grows a forest on the moon", style: "anime" });
  check(second.data.dream?.coinsCharged === 15 && (await wallet(D)) === 985, "the next illustrated dream costs 15 coins");
  const refused = await call(demo, "POST", "", { prompt: "REFUSE this idea about a dragon who sings" });
  check((await wallet(D)) === 970, "coins are taken when it's queued");
  await drain();
  const cut = (await call(demo, "GET", `/${second.data.dream.code}`)).data.dream;
  check(cut?.status === "ready" && cut.scenes?.length >= 3, "a story cut off half way is asked for again and comes out whole");
  const r = (await call(demo, "GET", `/${refused.data.dream.code}`)).data.dream;
  check(r?.status === "blocked" && /famous character/.test(r.error) && (await wallet(D)) === 985, "a story the model refuses is blocked and refunded");
  const blockedPic = await call(demo, "POST", "", { prompt: "BLOCKPIC a fox in a strange storm over the sea", media: "images" });
  await drain();
  const bp = (await call(demo, "GET", `/${blockedPic.data.dream.code}`)).data.dream;
  check(bp?.status === "ready" && bp.scenes[0].imageStatus === "blocked" && bp.scenes[1].imageStatus === "done", "an unsafe picture is blocked; the rest of the story stays");
  check((await call(demo, "POST", `/${blockedPic.data.dream.code}/retry`)).status === 409, "blocked pictures aren't retried");

  // ---------- daily limits ----------
  const text = await call(demo, "POST", "", { prompt: "A lighthouse keeper who talks to whales", media: "text" });
  check(text.status === 402, "after the free stories, plain stories wait until tomorrow");

  // ---------- sharing and playing ----------
  check((await web(noah, "GET", `/${code}`)).status === 404, "dreams are private at first");
  const linked = await call(demo, "PATCH", `/${code}`, { visibility: "link" });
  const key = new URL(linked.data.dream.link).searchParams.get("k");
  check(Boolean(key) && (await web(noah, "GET", `/${code}?k=${key}`)).status === 200, "a secret link shares it");
  check((await web(noah, "GET", `/${code}?k=wrong`)).status === 404, "a wrong link key doesn't");
  const newLink = await call(demo, "POST", `/${code}/new-link`);
  check((await web(noah, "GET", `/${code}?k=${key}`)).status === 404 && newLink.data.dream.link.includes("k="), "the link can be replaced");
  await call(demo, "PATCH", `/${code}`, { visibility: "public" });
  const seen = await web(noah, "GET", `/${code}`);
  check(seen.status === 200 && seen.data.dream.prompt === null && seen.data.dream.scenes.length === 4, "public dreams show to everyone, without the prompt");
  check((await web(noah, "GET", "/explore")).data.dreams?.some((d) => d.code === code), "public dreams are listed in Explore");
  check((await call(noah, "POST", `/${code}/progress`, { path: ["s1", "s4"] })).status === 400, "progress must follow the story's choices");
  const play = await call(noah, "POST", `/${code}/progress`, { path: ["s1", "s2", "s4"] });
  check(play.data.progress?.finished === true, "reaching an ending finishes the story");
  check((await web(noah, "GET", `/${code}`)).data.dream.progress?.path.length === 3, "where you got to is saved");
  check((await db.dream.findUnique({ where: { code } })).plays === 1, "plays by other people are counted");
  check((await call(noah, "PATCH", `/${code}`, { visibility: "private" })).status === 404, "only the maker changes sharing");

  // ---------- video ----------
  check((await call(noah, "POST", `/${code}/scenes/s3/video`)).status === 404, "only the maker can make a video");
  const vid = await call(demo, "POST", `/${code}/scenes/s3/video`);
  check(vid.status === 200 && vid.data.dream.scenes.find((s) => s.key === "s3").videoStatus === "queued" && (await db.ledgerEntry.count({ where: { userId: D, kind: "dream_charge", amount: -100 } })) === 1, "a scene video costs 100 coins");
  check((await call(demo, "POST", `/${code}/scenes/s3/video`)).status === 409, "the same scene can't be paid twice");
  await drain();
  const v = (await call(demo, "GET", `/${code}`)).data.dream.scenes.find((s) => s.key === "s3");
  check(v?.videoStatus === "done" && v.videoUrl?.endsWith(".mp4"), "the worker makes the video with Gemini and saves it");

  // ---------- reports, cancel, delete ----------
  for (const who of [noah, ava, jess]) await call(who, "POST", `/${code}/report`, { reason: "copyright" });
  const hidden = await db.dream.findUnique({ where: { code } });
  check(hidden.hidden && hidden.visibility === "private", "three reports hide a dream");
  check(!(await web(noah, "GET", "/explore")).data.dreams?.some((d) => d.code === code), "hidden dreams leave Explore");
  check((await call(demo, "PATCH", `/${code}`, { visibility: "public" })).status === 409, "and can't be made public again");
  check((await db.report.count({ where: { reportedUserId: D, details: { contains: code } } })) === 3, "reports reach the team's queue");

  const later = await call(noah, "POST", "", { prompt: "A paper boat that sails between rooftops" });
  const before = await wallet(ids[1]);
  const second2 = await call(noah, "POST", "", { prompt: "A clockmaker who can pause the rain" });
  check((await wallet(ids[1])) === before - 15, "noah pays for a second illustrated dream");
  const cancelled = await call(noah, "POST", `/${second2.data.dream.code}/cancel`);
  check(cancelled.data.refunded === 15 && cancelled.data.dream.status === "cancelled" && (await wallet(ids[1])) === before, "cancelling before it starts refunds the coins");
  await drain();
  check((await db.dreamScene.count({ where: { dream: { code: second2.data.dream.code } } })) === 0, "a cancelled dream is never made");
  check((await call(noah, "DELETE", `/${later.data.dream.code}`)).status === 200, "dreams can be deleted");
  check((await call(noah, "GET", `/${later.data.dream.code}`)).status === 404, "deleted dreams are gone");
  check((await db.notification.count({ where: { type: "dream", recipientId: D, createdAt: { gte: started } } })) >= 3, "makers are notified when dreams are ready or fail");
} finally {
  await cleanUp();
  await db.notification.deleteMany({ where: { type: "dream", createdAt: { gte: started } } });
  await db.report.deleteMany({ where: { reporterId: { in: ids }, details: { startsWith: "FLIQ DREAM" }, createdAt: { gte: started } } });
  await db.ledgerEntry.deleteMany({ where: { userId: { in: ids }, kind: { startsWith: "dream_" }, createdAt: { gte: started } } });
  for (const w of savedWallets) await db.userWallet.update({ where: { userId: w.userId }, data: { balance: w.balance, diamonds: w.diamonds } });
  await db.$disconnect();
}

console.log(failed ? `\n${failed} check(s) failed` : "\nAll FLIQ DREAM checks passed");
process.exit(failed ? 1 : 0);
