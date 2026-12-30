import { z } from "zod";
import { recordUsage, underCap } from "@/lib/agent";
import { moderateText } from "@/lib/moderation";

// FLIQ REALM: the safe building blocks a world is made of, and how a sentence
// becomes one. Worlds only ever use these templates and object types; the AI
// picks and places them, it never invents new kinds of things.

export const TEMPLATES = ["meadow", "island", "arena", "space", "town"] as const;
export const THEMES = ["violet", "ocean", "sunset", "forest", "gold", "mono"] as const;
export const VISIBILITY = ["public", "followers", "link", "private"] as const;
export type Template = (typeof TEMPLATES)[number];

export const DECOR = ["tree", "rock", "flower", "house", "tower", "lamp", "fountain", "bench"] as const;
export const COLLECT = { star: 1, coin: 1, gem: 3 } as const;
export const OBJECT_TYPES = [...DECOR, "sign", "star", "coin", "gem", "quiz", "checkpoint"] as const;
export type ObjectType = (typeof OBJECT_TYPES)[number];

/** How far from the middle a world reaches, in world units (about 1 unit = 1 cm). */
export const RADIUS = 900;
/** How close a player has to be to use something. */
export const REACH = 180;
/** Fastest a player can move, units a second (anything faster is refused). */
export const MAX_SPEED = 700;
export const LIMITS = { objects: 40, collectibles: 20, quizzes: 8, checkpoints: 8 } as const;
export const POINTS = { quiz: 3, finish: 5 } as const;
export const FREE_AI_PER_DAY = 3;
export const AI_COIN_PRICE = 1;
export const MAX_PLAYERS = 24;
/** A player counts as "here" if they were seen this recently. */
export const LIVE_MS = 15_000;

export const today = () => new Date().toISOString().slice(0, 10);

const text = (max: number) => z.string().trim().max(max);

export const objectSchema = z.object({
  id: z.string().trim().min(1).max(16).regex(/^[A-Za-z0-9_-]+$/),
  type: z.enum(OBJECT_TYPES),
  x: z.number().finite(),
  z: z.number().finite(),
  label: text(60).optional(),
  question: text(120).optional(),
  options: z.array(text(40).min(1)).min(2).max(4).optional(),
  answer: z.number().int().min(0).max(3).optional(),
  n: z.number().int().min(1).max(LIMITS.checkpoints).optional(),
});
export type RealmObject = z.infer<typeof objectSchema>;

/**
 * Checks a list of objects: keeps them inside the world, applies the limits,
 * and fills in what each type needs. Returns an error for things a person
 * would want to fix (a quiz with no question, too many objects).
 */
export function cleanObjects(raw: unknown): { ok: true; objects: RealmObject[] } | { ok: false; error: string } {
  const parsed = z.array(z.unknown()).max(LIMITS.objects * 2).safeParse(raw);
  if (!parsed.success) return { ok: false, error: `A world can hold up to ${LIMITS.objects} things.` };
  const out: RealmObject[] = [];
  const ids = new Set<string>();
  for (const item of parsed.data) {
    const o = objectSchema.safeParse(item);
    if (!o.success) return { ok: false, error: "One of the things in this world isn't set up right." };
    const v = { ...o.data };
    if (ids.has(v.id)) return { ok: false, error: "Two things share the same id." };
    ids.add(v.id);
    const r = Math.hypot(v.x, v.z);
    if (r > RADIUS) {
      v.x = (v.x * RADIUS) / r;
      v.z = (v.z * RADIUS) / r;
    }
    v.x = Math.round(v.x);
    v.z = Math.round(v.z);
    if (v.type === "quiz") {
      if (!v.question || !v.options || v.answer === undefined || v.answer >= v.options.length) {
        return { ok: false, error: "Each quiz board needs a question, 2 to 4 answers and the right one picked." };
      }
    } else {
      delete v.question;
      delete v.options;
      delete v.answer;
    }
    if (v.type === "sign" && !v.label) return { ok: false, error: "Each sign needs some words on it." };
    if (v.type !== "checkpoint") delete v.n;
    out.push(v);
  }
  if (out.length > LIMITS.objects) return { ok: false, error: `A world can hold up to ${LIMITS.objects} things.` };
  if (out.filter((o) => o.type in COLLECT).length > LIMITS.collectibles) {
    return { ok: false, error: `A world can hold up to ${LIMITS.collectibles} stars, coins and gems.` };
  }
  if (out.filter((o) => o.type === "quiz").length > LIMITS.quizzes) return { ok: false, error: `A world can hold up to ${LIMITS.quizzes} quiz boards.` };
  // Checkpoints are numbered 1, 2, 3... in the order they're listed.
  let n = 0;
  for (const o of out) if (o.type === "checkpoint") o.n = ++n;
  if (n > LIMITS.checkpoints) return { ok: false, error: `A race can have up to ${LIMITS.checkpoints} checkpoints.` };
  return { ok: true, objects: out };
}

/** Every piece of words a person will read in a world, for the safety check. */
export function wordsIn(title: string, description: string, objects: RealmObject[]) {
  const parts = [title, description];
  for (const o of objects) parts.push(o.label ?? "", o.question ?? "", ...(o.options ?? []));
  return parts.filter(Boolean).join("\n");
}

export async function safeWords(s: string) {
  if (!s.trim()) return true;
  return (await moderateText(s)).verdict === "allow";
}

/** What a player sees: quiz answers are kept on the server. */
export function publicObjects(objects: RealmObject[]) {
  return objects.map((o) => {
    const copy = { ...o };
    delete copy.answer;
    return copy;
  });
}

// ---------- making a world from a sentence ----------

export type Draft = { title: string; description: string; template: Template; theme: string; objects: RealmObject[] };

function seeded(seedText: string) {
  let h = 2166136261;
  for (const c of seedText) h = Math.imul(h ^ c.charCodeAt(0), 16777619);
  return () => {
    h = Math.imul(h ^ (h >>> 15), 2246822507);
    h = Math.imul(h ^ (h >>> 13), 3266489909);
    return ((h ^= h >>> 16) >>> 0) / 4294967296;
  };
}

const has = (s: string, words: string[]) => words.some((w) => new RegExp(`\\b${w}`, "i").test(s));

const DECOR_FOR: Record<Template, ObjectType[]> = {
  meadow: ["tree", "tree", "flower", "rock", "bench", "fountain"],
  island: ["tree", "rock", "flower", "lamp", "house"],
  arena: ["tower", "lamp", "bench", "rock"],
  space: ["rock", "tower", "lamp"],
  town: ["house", "house", "lamp", "tower", "fountain", "bench", "tree"],
};
const THEME_FOR: Record<Template, string> = { meadow: "forest", island: "ocean", arena: "sunset", space: "violet", town: "gold" };

export function guessTemplate(prompt: string): Template {
  if (has(prompt, ["sea", "beach", "island", "ocean", "lake", "pirate"])) return "island";
  if (has(prompt, ["space", "star", "planet", "moon", "galaxy", "rocket", "alien"])) return "space";
  if (has(prompt, ["race", "arena", "sport", "stadium", "game", "obstacle", "football", "cricket"])) return "arena";
  if (has(prompt, ["town", "city", "village", "market", "street", "school", "cafe"])) return "town";
  return "meadow";
}

/**
 * The simple builder: no AI. Picks the template from the words, adds that
 * template's decorations and the activities the sentence asks for
 * (collecting, a race). Quiz boards need real questions, so it adds none.
 */
export function simpleWorld(prompt: string, forceTemplate?: Template): Draft {
  const template = forceTemplate ?? guessTemplate(prompt);
  const rnd = seeded(prompt.toLowerCase());
  const objects: RealmObject[] = [];
  let id = 0;
  const put = (type: ObjectType, r: number, a: number, extra: Partial<RealmObject> = {}) =>
    objects.push({ id: `o${++id}`, type, x: Math.round(Math.sin(a) * r), z: Math.round(Math.cos(a) * r), ...extra });
  for (let i = 0; i < 12; i++) {
    const kinds = DECOR_FOR[template];
    put(kinds[Math.floor(rnd() * kinds.length)], 380 + rnd() * 480, rnd() * Math.PI * 2);
  }
  const wantsRace = has(prompt, ["race", "run", "obstacle", "checkpoint", "parkour"]);
  const wantsHunt = has(prompt, ["collect", "hunt", "treasure", "find", "coin", "gem", "star"]) || !wantsRace;
  if (wantsHunt) {
    const kind: ObjectType = has(prompt, ["coin", "treasure", "gold"]) ? "coin" : has(prompt, ["gem", "jewel", "crystal"]) ? "gem" : "star";
    for (let i = 0; i < 8; i++) put(kind, 150 + rnd() * 700, (i / 8) * Math.PI * 2 + rnd() * 0.4);
  }
  if (wantsRace) for (let i = 0; i < 5; i++) put("checkpoint", 650, (i / 5) * Math.PI * 2);
  const title = prompt.trim().replace(/\s+/g, " ").slice(0, 48) || "My world";
  objects.push({ id: `o${++id}`, type: "sign", x: 0, z: -260, label: wantsRace ? "Race through every checkpoint!" : "Find them all!" });
  const clean = cleanObjects(objects);
  return {
    title: title.charAt(0).toUpperCase() + title.slice(1),
    description: "",
    template,
    theme: THEME_FOR[template],
    objects: clean.ok ? clean.objects : [],
  };
}

const SYSTEM = `You are FLIQ REALM, setting up a small, friendly interactive world for a social video app from a person's idea.
Use ONLY these building blocks:
- template: one of ${TEMPLATES.join(", ")}
- theme: one of ${THEMES.join(", ")}
- objects (max ${LIMITS.objects}), each {"type", "x", "z"} with x and z between -${RADIUS} and ${RADIUS} (0,0 is the middle, players start near z=-500):
  decorations: ${DECOR.join(", ")}
  "sign" with "label" (short words, max 60 characters)
  collectibles: star (1 point), coin (1 point), gem (3 points), max ${LIMITS.collectibles}
  "quiz" with "question", "options" (2-4 short answers) and "answer" (index of the right one), max ${LIMITS.quizzes}; questions must be factual and family-friendly
  "checkpoint" for a race, listed in race order, max ${LIMITS.checkpoints}
Reply with JSON only: {"title", "description", "template", "theme", "objects"}.
Keep it family-friendly. If the idea needs a famous character, brand, real person, violence or anything unsafe, reply {"refuse": "<short reason>"} instead.`;

const aiReply = z.object({
  title: z.string().trim().min(1).max(60),
  description: z.string().trim().max(200).default(""),
  template: z.enum(TEMPLATES),
  theme: z.enum(THEMES).catch("forest"),
  objects: z.array(z.record(z.string(), z.unknown())).max(LIMITS.objects * 2),
});

export type AiResult = { ok: true; draft: Draft } | { ok: false; refused?: string };

const apiBase = () => (process.env.OPENAI_API_BASE ?? "https://api.openai.com/v1").replace(/\/$/, "");
export const aiReady = () => Boolean(process.env.OPENAI_API_KEY);

/** Asks the AI to set up a world. Unusable answers come back as { ok: false }. */
export async function aiWorld(prompt: string, template?: Template): Promise<AiResult> {
  const key = process.env.OPENAI_API_KEY;
  if (!key || !(await underCap())) return { ok: false };
  try {
    const res = await fetch(`${apiBase()}/chat/completions`, {
      method: "POST",
      headers: { authorization: `Bearer ${key}`, "content-type": "application/json" },
      body: JSON.stringify({
        model: process.env.REALM_MODEL || "gpt-4o-mini",
        messages: [
          { role: "system", content: SYSTEM },
          { role: "user", content: template ? `${prompt}\n(Use the ${template} template.)` : prompt },
        ],
        temperature: 0.7,
        max_tokens: 1800,
        response_format: { type: "json_object" },
      }),
      signal: AbortSignal.timeout(30_000),
    });
    if (!res.ok) return { ok: false };
    const data = (await res.json()) as {
      choices?: { message?: { content?: string } }[];
      usage?: { prompt_tokens?: number; completion_tokens?: number };
    };
    await recordUsage(data.usage?.prompt_tokens ?? 0, data.usage?.completion_tokens ?? 0);
    const json = JSON.parse(data.choices?.[0]?.message?.content ?? "") as Record<string, unknown>;
    if (typeof json.refuse === "string") return { ok: false, refused: json.refuse.slice(0, 200) };
    const parsed = aiReply.safeParse(json);
    if (!parsed.success) return { ok: false };
    // Keep only objects that pass on their own; give them ids.
    const kept: RealmObject[] = [];
    parsed.data.objects.forEach((o, i) => {
      const one = cleanObjects([{ ...o, id: `o${i + 1}` }]);
      if (one.ok) kept.push(...one.objects);
    });
    const all = cleanObjects(kept.slice(0, LIMITS.objects));
    if (!all.ok || all.objects.length === 0) return { ok: false };
    return {
      ok: true,
      draft: {
        title: parsed.data.title,
        description: parsed.data.description,
        template: template ?? parsed.data.template,
        theme: parsed.data.theme,
        objects: all.objects,
      },
    };
  } catch {
    return { ok: false };
  }
}

export function newCode() {
  const abc = "abcdefghjkmnpqrstuvwxyz23456789";
  let s = "";
  for (let i = 0; i < 8; i++) s += abc[Math.floor(Math.random() * abc.length)];
  return s;
}
