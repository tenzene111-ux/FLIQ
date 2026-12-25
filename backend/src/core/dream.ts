import { randomBytes } from "node:crypto";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { prisma } from "../prisma/client.js";
import { moveAll } from "./ledger.js";
import { moderateImages, moderateText } from "./moderation.js";
import { isR2Enabled, putToR2 } from "./r2.js";

// FLIQ DREAM: a story from a sentence.
//
// Someone writes a prompt. A background job asks the language model for a
// branching storyboard (4 to 7 scenes, choices between them, at least one
// ending). Then one job per scene draws its picture with OpenAI's image model,
// and, when a Google Gemini key is set, a scene can be turned into a short
// video with Gemini Omni Flash. All jobs run on the AWS API's worker; the
// website only queues them. Nothing is ever made up: if a provider is off or
// fails, the scene says so and any coins for it are refunded.
//
// Every dream, picture and video is labelled as made with AI. Google adds an
// invisible SynthID watermark to its videos.
//
// Costs: a story (text) is free DREAM_FREE_STORIES times a day; pictures are
// free for DREAM_FREE_ILLUSTRATED stories a day, then DREAM_IMAGE_COINS coins
// per illustrated story; each video scene costs DREAM_VIDEO_COINS coins.
// DREAM has its own monthly spending cap (DREAM_MONTHLY_CAP_USD, default $30),
// separate from FLIQ AGENT's.

export const STYLES = ["cinematic", "anime", "watercolor", "comic", "storybook", "photo"] as const;
export const MEDIA = ["text", "images"] as const;
export type Style = (typeof STYLES)[number];

const num = (v: string | undefined, d: number) => (v && Number.isFinite(Number(v)) ? Number(v) : d);
export const FREE_STORIES = () => num(process.env.DREAM_FREE_STORIES, 3);
export const FREE_ILLUSTRATED = () => num(process.env.DREAM_FREE_ILLUSTRATED, 1);
export const IMAGE_COINS = () => num(process.env.DREAM_IMAGE_COINS, 15);
export const VIDEO_COINS = () => num(process.env.DREAM_VIDEO_COINS, 100);
export const MAX_PER_DAY = 20;
export const MAX_ATTEMPTS = 3;
const capMicros = () => Math.round(num(process.env.DREAM_MONTHLY_CAP_USD, 30) * 1_000_000);

const openaiBase = () => (process.env.OPENAI_API_BASE ?? "https://api.openai.com/v1").replace(/\/$/, "");
const geminiBase = () => (process.env.GEMINI_API_BASE ?? "https://generativelanguage.googleapis.com/v1beta").replace(/\/$/, "");
const STORY_MODEL = () => process.env.DREAM_STORY_MODEL || "gpt-4o-mini";
const IMAGE_MODEL = () => process.env.DREAM_IMAGE_MODEL || "gpt-image-2.6-flare";
const VIDEO_MODEL = () => process.env.DREAM_VIDEO_MODEL || "gemini-omni-1.1-flash";
const VIDEO_RESOLUTION = () => process.env.DREAM_VIDEO_RESOLUTION || "720p";

export const storiesOn = () => Boolean(process.env.OPENAI_API_KEY);
export const imagesOn = () => Boolean(process.env.OPENAI_API_KEY) && process.env.DREAM_IMAGES !== "off";
export const videoOn = () => Boolean(process.env.GEMINI_API_KEY) && process.env.DREAM_VIDEO !== "off";

/** Rough provider prices, in millionths of a dollar, for the spending cap. */
const IMAGE_COST = 20_000; // ~$0.02 for a low-quality 1024x1536 picture
const VIDEO_COST = 1_000_000; // ~$0.10 a second at 720p, up to ~10 s

export const newCode = (prefix = "D") => prefix + randomBytes(6).toString("base64url").replace(/[-_]/g, "").toUpperCase().slice(0, 7);
export const newKey = () => randomBytes(9).toString("base64url");

// ---------- spending ----------

const monthKey = () => `dream-${new Date().toISOString().slice(0, 7)}`;

export async function underCap(extraMicros = 0) {
  const row = await prisma.aiUsage.findUnique({ where: { month: monthKey() } });
  return (row?.costMicros ?? 0) + extraMicros <= capMicros();
}

async function addCost(dreamId: string, micros: number) {
  if (micros <= 0) return;
  await prisma.$transaction([
    prisma.aiUsage.upsert({
      where: { month: monthKey() },
      create: { month: monthKey(), costMicros: micros, calls: 1 },
      update: { costMicros: { increment: micros }, calls: { increment: 1 } },
    }),
    prisma.dream.update({ where: { id: dreamId }, data: { costMicros: { increment: micros } } }),
  ]);
}

export async function usedToday(userId: string) {
  const since = new Date();
  since.setUTCHours(0, 0, 0, 0);
  const rows = await prisma.dream.findMany({ where: { userId, createdAt: { gte: since } }, select: { media: true, coinsCharged: true } });
  return {
    stories: rows.length,
    freeIllustrated: rows.filter((r) => r.media === "images" && r.coinsCharged === 0).length,
  };
}

// ---------- safety and copyright ----------

/**
 * Well-known characters and franchises FLIQ can't make stories or pictures
 * of. The storyboard model is also told to refuse them and real people, and
 * every prompt, scene and picture goes through OpenAI's moderation.
 */
const PROTECTED = [
  "mickey mouse", "minnie mouse", "donald duck", "disney", "pixar", "marvel", "avengers", "spider-?man", "iron ?man", "captain america",
  "hulk", "thor", "batman", "superman", "wonder woman", "joker", "dc comics", "harry potter", "hogwarts", "star wars", "jedi", "darth vader",
  "pok[eé]mon", "pikachu", "mario", "luigi", "zelda", "sonic the hedgehog", "minecraft", "fortnite", "barbie", "elsa", "frozen", "shrek",
  "simpsons", "spongebob", "naruto", "one piece", "dragon ball", "goku", "studio ghibli", "totoro", "hello kitty", "transformers",
  "lord of the rings", "hobbit", "game of thrones", "james bond", "peppa pig", "paw patrol", "minions", "toy story", "lego",
];
const PROTECTED_RE = new RegExp(`\\b(${PROTECTED.join("|")})\\b`, "i");
const STYLE_OF_RE = /\b(in the style of|drawn like|looks like|as)\s+(a\s+)?(famous|real|celebrity)\b/i;

export type Safety = { ok: true } | { ok: false; reason: string };

export async function checkPrompt(text: string): Promise<Safety> {
  const m = PROTECTED_RE.exec(text);
  if (m) return { ok: false, reason: `"${m[1]}" belongs to someone else, so FLIQ can't make it. Make up your own characters and world.` };
  if (STYLE_OF_RE.test(text)) return { ok: false, reason: "FLIQ DREAM can't copy real people or famous artists. Describe the look you want instead." };
  const v = await moderateText(text);
  if (v.verdict !== "allow") return { ok: false, reason: "This prompt breaks FLIQ's rules, so it can't be made." };
  return { ok: true };
}

// ---------- storyboard ----------

export type BoardScene = { key: string; title: string; narration: string; imagePrompt: string; choices: { label: string; to: string }[]; ending: string | null };
export type Board = { title: string; logline: string; start: string; scenes: BoardScene[] };

const SYSTEM = `You are FLIQ DREAM, a story designer for a short-video app. From the user's idea, write an original, interactive short story for all ages.
Rules:
- 4 to 7 scenes. Each scene: key (s1, s2...), title (max 6 words), narration (2-4 vivid sentences, max 400 characters), imagePrompt (one visual description of the scene for an illustrator, no text in the picture, max 300 characters).
- Scenes with choices have 2 or 3 choices; each choice has a short label (max 40 characters) and "to" = the key of another scene. At least 2 different endings. Endings have no choices and an "ending" name (max 30 characters). Every scene must be reachable from the start scene. No loops back to the start.
- Only original characters and places. Never use copyrighted characters, brands, franchises, celebrities or real people, even if asked: invent new ones instead.
- No sexual content, no graphic violence, nothing hateful or dangerous.
- If the idea can't be made safely and originally, reply {"refuse": "short reason"}.
Reply with JSON only: {"title": "...", "logline": "one sentence", "start": "s1", "scenes": [{"key","title","narration","imagePrompt","choices":[{"label","to"}],"ending":null}]}`;

/** Checks the model's storyboard: shape, links, reachability, endings. */
export function validBoard(raw: unknown): Board | null {
  return checkBoard(raw).board;
}

/** Like validBoard, and says what was wrong when it isn't usable. */
export function checkBoard(raw: unknown): { board: Board | null; why: string } {
  const no = (why: string) => ({ board: null, why });
  if (!raw || typeof raw !== "object") return no("not JSON");
  let r = raw as Record<string, unknown>;
  // Some answers wrap the board: {"story": {...}}.
  if (!Array.isArray(r.scenes)) {
    const inner = Object.values(r).find((v) => v && typeof v === "object" && Array.isArray((v as Record<string, unknown>).scenes));
    if (inner) r = inner as Record<string, unknown>;
  }
  // Models sometimes send keys as numbers ("to": 2) or use other names.
  const str = (v: unknown, max: number) =>
    typeof v === "number" && Number.isFinite(v) ? String(v).slice(0, max) : typeof v === "string" && v.trim() ? v.trim().slice(0, max) : null;
  const title = str(r.title ?? r.name, 80);
  const scenesRaw = Array.isArray(r.scenes) ? r.scenes.slice(0, 7) : [];
  if (!title) return no("no title");
  if (scenesRaw.length < 3) return no(`only ${scenesRaw.length} scenes`);
  const scenes: BoardScene[] = [];
  for (const s of scenesRaw) {
    const o = (s ?? {}) as Record<string, unknown>;
    const key = str(o.key ?? o.id, 12);
    const t = str(o.title ?? o.name, 60) ?? (key ? `Scene ${scenes.length + 1}` : null);
    const narration = str(o.narration ?? o.text ?? o.description, 600);
    if (!key) return no("a scene has no key");
    if (!narration) return no(`scene ${key} has no narration`);
    if (scenes.some((x) => x.key === key)) return no(`two scenes are called ${key}`);
    const choices = (Array.isArray(o.choices) ? o.choices : [])
      .map((c) => {
        const x = (c ?? {}) as Record<string, unknown>;
        return { label: str(x.label ?? x.text, 60), to: str(x.to ?? x.next ?? x.target ?? x.goto, 12) };
      })
      .filter((c): c is { label: string; to: string } => Boolean(c.label && c.to && c.to !== key))
      .slice(0, 3);
    scenes.push({ key, title: t ?? key, narration, imagePrompt: str(o.imagePrompt, 400) ?? narration.slice(0, 300), choices, ending: choices.length ? null : (str(o.ending, 40) ?? "The end") });
  }
  const keys = new Set(scenes.map((s) => s.key));
  for (const s of scenes) {
    s.choices = s.choices.filter((c) => keys.has(c.to));
    if (!s.choices.length && !s.ending) s.ending = "The end";
  }
  const start = str(r.start, 12) && keys.has(String(r.start)) ? String(r.start) : scenes[0].key;
  // Everything reachable from the start, and at least one ending reachable.
  const seen = new Set([start]);
  const queue = [start];
  while (queue.length) {
    const next = queue.shift();
    const s = scenes.find((x) => x.key === next);
    for (const c of s?.choices ?? []) {
      if (seen.has(c.to)) continue;
      seen.add(c.to);
      queue.push(c.to);
    }
  }
  const kept = scenes.filter((s) => seen.has(s.key));
  if (kept.length < 3) return no(`only ${kept.length} scenes can be reached from the start`);
  if (!kept.some((s) => s.choices.length === 0)) return no("no ending can be reached");
  return { board: { title, logline: str(r.logline, 200) ?? "", start, scenes: kept }, why: "" };
}

async function askBoard(messages: { role: string; content: string }[]) {
  const key = process.env.OPENAI_API_KEY;
  if (!key) throw new Error("Story writing isn't set up yet.");
  const res = await fetch(`${openaiBase()}/chat/completions`, {
    method: "POST",
    headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: STORY_MODEL(),
      messages,
      temperature: 0.9,
      // A 7-scene board with picture prompts can pass 1,800 tokens, which cut
      // the JSON off half way. Leave plenty of room.
      max_tokens: 4000,
      response_format: { type: "json_object" },
    }),
    signal: AbortSignal.timeout(90_000),
  });
  if (!res.ok) throw new Error(`Story model answered ${res.status}`);
  const data = (await res.json()) as {
    choices?: { message?: { content?: string }; finish_reason?: string }[];
    usage?: { prompt_tokens?: number; completion_tokens?: number };
  };
  const micros = Math.ceil((data.usage?.prompt_tokens ?? 0) * 0.15 + (data.usage?.completion_tokens ?? 0) * 0.6);
  const content = data.choices?.[0]?.message?.content ?? "";
  let parsed: unknown = null;
  try {
    parsed = JSON.parse(content);
  } catch {
    parsed = null;
  }
  return { parsed, content, micros, cutOff: data.choices?.[0]?.finish_reason === "length" };
}

async function writeBoard(prompt: string, style: string): Promise<{ board: Board | null; refuse?: string; why?: string; micros: number }> {
  const messages = [
    { role: "system", content: SYSTEM },
    { role: "user", content: `Visual style: ${style}.\nIdea: ${prompt}` },
  ];
  let micros = 0;
  let why = "";
  // One retry: if the first board is cut off or doesn't hold together, ask
  // again for a shorter one that follows the rules.
  for (let attempt = 0; attempt < 2; attempt++) {
    const got = await askBoard(messages);
    micros += got.micros;
    const refuse = (got.parsed as { refuse?: unknown } | null)?.refuse;
    if (typeof refuse === "string" && refuse.trim()) return { board: null, refuse: refuse.trim().slice(0, 200), micros };
    const checked = checkBoard(got.parsed);
    if (checked.board) return { board: checked.board, micros };
    why = got.cutOff ? "cut off" : checked.why;
    console.warn(`[dream] storyboard attempt ${attempt + 1} unusable (${why}): ${got.content.slice(0, 600)}`);
    messages.push(
      { role: "assistant", content: got.content.slice(0, 6000) || "{}" },
      {
        role: "user",
        content:
          "That answer was cut off or broke the rules. Reply again with complete JSON only: 4 or 5 scenes, shorter narration, every choice's \"to\" must be the key of another scene, and at least 2 endings with no choices.",
      },
    );
  }
  return { board: null, why, micros };
}

// ---------- media ----------

const STYLE_HINT: Record<string, string> = {
  cinematic: "cinematic film still, dramatic lighting",
  anime: "original anime-style illustration",
  watercolor: "soft watercolor painting",
  comic: "bold comic-book illustration with ink lines",
  storybook: "warm children's storybook illustration",
  photo: "realistic photograph of fictional people and places",
};

async function save(buffer: Buffer, ext: string, contentType: string) {
  if (isR2Enabled()) return (await putToR2(buffer, { folder: "dream", ext, contentType })).url;
  // Local development only: the AWS API always has R2.
  const dir = path.join(process.env.DREAM_MEDIA_DIR ?? path.join(process.cwd(), "public", "uploads"), "dream");
  await mkdir(dir, { recursive: true });
  const name = `${randomBytes(8).toString("hex")}.${ext}`;
  await writeFile(path.join(dir, name), buffer);
  return `/uploads/dream/${name}`;
}

async function drawImage(prompt: string, style: string): Promise<Buffer> {
  const res = await fetch(`${openaiBase()}/images/generations`, {
    method: "POST",
    headers: { authorization: `Bearer ${process.env.OPENAI_API_KEY}`, "content-type": "application/json" },
    body: JSON.stringify({
      model: IMAGE_MODEL(),
      prompt: `${STYLE_HINT[style] ?? STYLE_HINT.cinematic}. ${prompt}. Original characters only, no text, no logos, no real people.`,
      size: "1024x1536",
      quality: "low",
      n: 1,
    }),
    signal: AbortSignal.timeout(120_000),
  });
  const data = (await res.json().catch(() => ({}))) as { data?: { b64_json?: string }[]; error?: { message?: string; code?: string } };
  if (!res.ok) {
    const blocked = res.status === 400 && /safety|moderation|policy/i.test(data.error?.message ?? data.error?.code ?? "");
    throw Object.assign(new Error(blocked ? "The picture was blocked by the safety check." : `Image model answered ${res.status}`), { blocked });
  }
  const b64 = data.data?.[0]?.b64_json;
  if (!b64) throw new Error("The image model sent no picture.");
  return Buffer.from(b64, "base64");
}

type GeminiContent = { type?: string; mime_type?: string; mimeType?: string; data?: string; uri?: string };

async function makeVideo(prompt: string, style: string): Promise<Buffer> {
  const key = process.env.GEMINI_API_KEY!;
  const res = await fetch(`${geminiBase()}/interactions`, {
    method: "POST",
    headers: { "x-goog-api-key": key, "content-type": "application/json" },
    body: JSON.stringify({
      model: VIDEO_MODEL(),
      input: `${STYLE_HINT[style] ?? STYLE_HINT.cinematic}. ${prompt}. Original characters only, no text, no logos, no real people.`,
      response_format: { type: "video", aspect_ratio: "9:16", resolution: VIDEO_RESOLUTION() },
      delivery: "uri",
    }),
    signal: AbortSignal.timeout(10 * 60_000),
  });
  const data = (await res.json().catch(() => ({}))) as { steps?: { type?: string; content?: GeminiContent[] }[]; error?: { message?: string } };
  if (!res.ok) {
    const blocked = /safety|blocked|policy/i.test(data.error?.message ?? "");
    throw Object.assign(new Error(blocked ? "The video was blocked by the safety check." : `Video model answered ${res.status}`), { blocked });
  }
  const video = (data.steps ?? []).flatMap((s) => s.content ?? []).find((c) => c.type === "video" || /video/.test(c.mime_type ?? c.mimeType ?? ""));
  if (video?.data) return Buffer.from(video.data, "base64");
  if (video?.uri) {
    const file = await fetch(video.uri.includes("?") ? `${video.uri}&alt=media` : `${video.uri}?alt=media`, {
      headers: { "x-goog-api-key": key },
      signal: AbortSignal.timeout(120_000),
    });
    if (!file.ok) throw new Error(`Couldn't download the video (${file.status})`);
    return Buffer.from(await file.arrayBuffer());
  }
  throw new Error("The video model sent no video.");
}

// ---------- coins ----------

export async function charge(userId: string, coins: number, refId: string) {
  if (coins <= 0) return;
  await prisma.$transaction((tx) => moveAll(tx, [{ userId, currency: "coins", amount: -coins, kind: "dream_charge", refId }]));
}

async function refund(dreamId: string, userId: string, coins: number, refId: string) {
  if (coins <= 0) return;
  try {
    await prisma.$transaction(async (tx) => {
      await moveAll(tx, [{ userId, currency: "coins", amount: coins, kind: "dream_refund", refId }]);
      await tx.dream.update({ where: { id: dreamId }, data: { coinsRefunded: { increment: coins } } });
    });
  } catch (e) {
    // The ledger allows one refund per refId: a second attempt is a no-op.
    if ((e as { code?: string }).code !== "P2002") throw e;
  }
}

async function tell(userId: string, text: string, code: string) {
  await prisma.notification.create({ data: { recipientId: userId, actorId: null, type: "dream", commentText: `${text} [d:${code}]`.slice(0, 300) } });
}

// ---------- the worker ----------

async function claim(kinds: string[], max: number) {
  const due = await prisma.dreamJob.findMany({
    where: { status: "queued", kind: { in: kinds }, runAfter: { lte: new Date() } },
    orderBy: { createdAt: "asc" },
    take: max,
    select: { id: true },
  });
  const got: string[] = [];
  for (const j of due) {
    const r = await prisma.dreamJob.updateMany({
      where: { id: j.id, status: "queued" },
      data: { status: "running", startedAt: new Date(), attempts: { increment: 1 } },
    });
    if (r.count) got.push(j.id);
  }
  return got;
}

async function retryOrFail(jobId: string, attempts: number, error: string, final = false) {
  if (!final && attempts < MAX_ATTEMPTS) {
    await prisma.dreamJob.update({
      where: { id: jobId },
      data: { status: "queued", error, runAfter: new Date(Date.now() + attempts * 30_000) },
    });
    return false;
  }
  await prisma.dreamJob.update({ where: { id: jobId }, data: { status: "failed", error, finishedAt: new Date() } });
  return true;
}

async function runStoryboard(jobId: string) {
  const job = await prisma.dreamJob.findUnique({ where: { id: jobId }, include: { dream: true } });
  if (!job) return;
  const d = job.dream;
  if (d.status === "cancelled") return void (await prisma.dreamJob.update({ where: { id: jobId }, data: { status: "cancelled" } }));
  await prisma.dream.update({ where: { id: d.id }, data: { status: "writing" } });
  try {
    if (!(await underCap())) throw new Error("FLIQ DREAM has reached this month's spending limit. Try again next month.");
    const { board, refuse, why, micros } = await writeBoard(d.prompt, d.style);
    await addCost(d.id, micros);
    if (refuse) return blockDream(d.id, jobId, refuse);
    if (!board) throw new Error(`The story didn't come out right${why ? ` (${why})` : ""}. Try again or change the idea a little.`);
    const text = [board.title, board.logline, ...board.scenes.flatMap((s) => [s.title, s.narration, ...s.choices.map((c) => c.label)])].join("\n");
    const safe = await checkPrompt(text);
    if (!safe.ok) return blockDream(d.id, jobId, safe.reason);
    const draw = d.media === "images" && imagesOn();
    await prisma.$transaction([
      prisma.dreamScene.deleteMany({ where: { dreamId: d.id } }),
      prisma.dreamScene.createMany({
        data: board.scenes.map((s, i) => ({
          dreamId: d.id,
          key: s.key,
          position: i,
          title: s.title,
          narration: s.narration,
          imagePrompt: s.imagePrompt,
          choices: s.choices,
          ending: s.ending,
          imageStatus: draw ? "queued" : "none",
        })),
      }),
      prisma.dream.update({ where: { id: d.id }, data: { title: board.title, logline: board.logline, startScene: board.start, status: draw ? "drawing" : "ready" } }),
      prisma.dreamJob.update({ where: { id: jobId }, data: { status: "done", finishedAt: new Date(), error: null } }),
      ...(draw ? [prisma.dreamJob.createMany({ data: board.scenes.map((s) => ({ dreamId: d.id, kind: "image", sceneKey: s.key })) })] : []),
    ]);
    if (d.media === "images" && !draw) await refund(d.id, d.userId, d.coinsCharged, `${d.id}:noimages`);
    if (!draw) await tell(d.userId, `Your dream "${board.title}" is ready.`, d.code);
  } catch (e) {
    const msg = e instanceof Error ? e.message : "Something went wrong.";
    if (await retryOrFail(jobId, job.attempts, msg)) {
      await prisma.dream.update({ where: { id: d.id }, data: { status: "failed", error: msg } });
      await refund(d.id, d.userId, d.coinsCharged - d.coinsRefunded, `${d.id}:failed`);
      await tell(d.userId, `Your dream couldn't be written: ${msg} Any coins were refunded.`, d.code);
    } else {
      await prisma.dream.update({ where: { id: d.id }, data: { status: "queued" } });
    }
  }
}

async function blockDream(dreamId: string, jobId: string, reason: string) {
  const d = await prisma.dream.update({ where: { id: dreamId }, data: { status: "blocked", error: reason } });
  await prisma.dreamJob.update({ where: { id: jobId }, data: { status: "failed", error: reason, finishedAt: new Date() } });
  await refund(d.id, d.userId, d.coinsCharged - d.coinsRefunded, `${d.id}:blocked`);
  await tell(d.userId, `Your dream couldn't be made: ${reason}`, d.code);
}

async function runMedia(jobId: string) {
  const job = await prisma.dreamJob.findUnique({ where: { id: jobId }, include: { dream: true } });
  if (!job || !job.sceneKey) return;
  const d = job.dream;
  const scene = await prisma.dreamScene.findUnique({ where: { dreamId_key: { dreamId: d.id, key: job.sceneKey } } });
  if (!scene || d.status === "cancelled") {
    await prisma.dreamJob.update({ where: { id: jobId }, data: { status: "cancelled", finishedAt: new Date() } });
    return finishDream(d.id);
  }
  const video = job.kind === "video";
  const field = video ? "videoStatus" : "imageStatus";
  await prisma.dreamScene.update({ where: { id: scene.id }, data: { [field]: "running" } });
  try {
    const cost = video ? VIDEO_COST : IMAGE_COST;
    if (!(await underCap(cost))) throw Object.assign(new Error("FLIQ DREAM has reached this month's spending limit."), { final: true });
    if (video && !videoOn()) throw Object.assign(new Error("AI video isn't switched on."), { final: true });
    if (!video && !imagesOn()) throw Object.assign(new Error("AI pictures aren't switched on."), { final: true });
    const prompt = `${scene.imagePrompt} ${video ? scene.narration : ""}`.trim();
    const bytes = video ? await makeVideo(prompt, d.style) : await drawImage(scene.imagePrompt, d.style);
    await addCost(d.id, cost);
    if (!video) {
      const v = await moderateImages([`data:image/png;base64,${bytes.toString("base64")}`]);
      if (v.verdict !== "allow") throw Object.assign(new Error("The picture was blocked by the safety check."), { blocked: true });
    }
    const url = await save(bytes, video ? "mp4" : "png", video ? "video/mp4" : "image/png");
    await prisma.$transaction([
      prisma.dreamScene.update({ where: { id: scene.id }, data: video ? { videoStatus: "done", videoUrl: url } : { imageStatus: "done", imageUrl: url } }),
      prisma.dreamJob.update({ where: { id: jobId }, data: { status: "done", finishedAt: new Date(), error: null, costMicros: cost } }),
    ]);
    if (video) await tell(d.userId, `Your AI video for "${scene.title}" is ready.`, d.code);
  } catch (e) {
    const err = e as Error & { blocked?: boolean; final?: boolean };
    const msg = err.message || "Something went wrong.";
    const done = await retryOrFail(jobId, job.attempts, msg, Boolean(err.blocked || err.final));
    if (done) {
      await prisma.dreamScene.update({ where: { id: scene.id }, data: { [field]: err.blocked ? "blocked" : "failed" } });
      if (video) {
        await refund(d.id, d.userId, scene.videoCoins, `${scene.id}:video:${job.id}`);
        await prisma.dreamScene.update({ where: { id: scene.id }, data: { videoCoins: 0 } });
        await tell(d.userId, `Your AI video for "${scene.title}" couldn't be made: ${msg} Your coins were refunded.`, d.code);
      }
    } else {
      await prisma.dreamScene.update({ where: { id: scene.id }, data: { [field]: "queued" } });
    }
  }
  if (!video) await finishDream(d.id);
}

/** Marks a dream ready once no picture is still waiting; refunds if none worked. */
async function finishDream(dreamId: string) {
  const d = await prisma.dream.findUnique({ where: { id: dreamId }, include: { scenes: true } });
  if (!d || d.status !== "drawing") return;
  if (d.scenes.some((s) => s.imageStatus === "queued" || s.imageStatus === "running")) return;
  const drawn = d.scenes.filter((s) => s.imageStatus === "done").length;
  // Two picture jobs can finish together: only the one that flips the status
  // goes on to refund and notify.
  const flipped = await prisma.dream.updateMany({ where: { id: d.id, status: "drawing" }, data: { status: "ready" } });
  if (flipped.count === 0) return;
  if (drawn === 0) await refund(d.id, d.userId, d.coinsCharged - d.coinsRefunded, `${d.id}:nopictures`);
  await tell(
    d.userId,
    drawn === d.scenes.length
      ? `Your dream "${d.title}" is ready.`
      : `Your dream "${d.title}" is ready, but ${d.scenes.length - drawn} of its pictures couldn't be made.${drawn === 0 ? " Your coins were refunded." : ""}`,
    d.code,
  );
}

let busy = 0;

/**
 * Runs due jobs: stories and pictures a few at a time, videos at most two at
 * once (they take minutes). Called every few seconds by the AWS API.
 */
export async function runDreamJobs(opts: { wait?: boolean } = {}) {
  const work: Promise<unknown>[] = [];
  for (const id of await claim(["storyboard"], 3)) work.push(runStoryboard(id));
  for (const id of await claim(["image"], 4)) work.push(runMedia(id));
  const room = Math.max(0, 2 - busy);
  for (const id of room ? await claim(["video"], room) : []) {
    busy++;
    const p = runMedia(id).finally(() => busy--);
    if (opts.wait) work.push(p);
    else p.catch((e) => console.warn("Dream video failed:", e instanceof Error ? e.message : e));
  }
  await Promise.all(work);
  return work.length;
}

/** Jobs that were running when the server restarted go back in the queue. */
export async function requeueStuckJobs() {
  await prisma.dreamJob.updateMany({
    where: { status: "running", startedAt: { lt: new Date(Date.now() - 15 * 60_000) } },
    data: { status: "queued" },
  });
}
