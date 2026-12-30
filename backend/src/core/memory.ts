import { prisma } from "../prisma/client.js";

// FLIQ MEMORY: a private, searchable index of a person's own FLIQ history.
//
// Each thing they liked, saved, watched, posted, commented or wrote in a chat
// becomes one MemoryItem with a short plain-text description. When
// OPENAI_API_KEY is set, the text is also turned into an embedding so search
// understands meaning ("cooking" finds "pasta recipe"); without it, search
// matches words. Only the item's owner can ever search it.
//
// Shared by the website and the AWS API (backend/src/core/memory.ts). The AWS
// API runs indexDueUsers() in the background.

export const SOURCES = ["liked", "saved", "watched", "posted", "comment", "collection", "message"] as const;
export type Source = (typeof SOURCES)[number];
export const DEFAULT_SOURCES: Source[] = ["liked", "saved", "watched", "posted", "comment", "collection"];
/** Sources the person switches on and off. Chats are allowed one by one instead. */
export const TOGGLE_SOURCES = SOURCES.filter((s) => s !== "message");
/** Most chats one person can allow. */
export const MAX_CHATS = 50;

export const EMBED_MODEL = "text-embedding-3-small";
export const EMBED_DIMS = 256;
/** How far back the first indexing reaches. */
export const HISTORY_DAYS = 365;
/** Most items kept per person per source on each pass. */
const PER_SOURCE = 400;
/** Most items embedded per person per pass. */
const EMBED_PER_PASS = 300;
const TEXT_MAX = 600;
const DAY = 24 * 60 * 60 * 1000;

export const aiOn = () => Boolean(process.env.OPENAI_API_KEY);
const apiBase = () => (process.env.OPENAI_API_BASE ?? "https://api.openai.com/v1").replace(/\/$/, "");

// --------------------------------------------------------------------------
// Embeddings

export async function embed(texts: string[]): Promise<Float32Array[] | null> {
  const key = process.env.OPENAI_API_KEY;
  if (!key || texts.length === 0) return null;
  try {
    const res = await fetch(`${apiBase()}/embeddings`, {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ model: EMBED_MODEL, input: texts, dimensions: EMBED_DIMS }),
      signal: AbortSignal.timeout(20_000),
    });
    if (!res.ok) throw new Error(`embeddings ${res.status}`);
    const data = (await res.json()) as { data: { index: number; embedding: number[] }[] };
    const out: Float32Array[] = Array.from({ length: texts.length });
    for (const row of data.data) out[row.index] = Float32Array.from(row.embedding);
    return out.every(Boolean) ? out : null;
  } catch (err) {
    console.error("[memory] embedding failed", err);
    return null;
  }
}

export const toBytes = (v: Float32Array): Uint8Array<ArrayBuffer> => new Uint8Array(v.buffer.slice(v.byteOffset, v.byteOffset + v.byteLength) as ArrayBuffer);
export function fromBytes(b: Uint8Array | null | undefined): Float32Array | null {
  if (!b || b.byteLength !== EMBED_DIMS * 4) return null;
  const copy = new Uint8Array(b.byteLength);
  copy.set(b);
  return new Float32Array(copy.buffer);
}
export function cosine(a: Float32Array, b: Float32Array) {
  let dot = 0;
  let na = 0;
  let nb = 0;
  for (let i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  return na && nb ? dot / Math.sqrt(na * nb) : 0;
}

// --------------------------------------------------------------------------
// Describing things as text

const videoInclude = {
  user: { select: { id: true, username: true, displayName: true } },
  sound: { select: { title: true, artist: true } },
  hashtags: { select: { hashtag: { select: { tag: true } } } },
} as const;

type VideoRow = {
  id: string;
  caption: string;
  location: string | null;
  postType: string;
  user: { id: string; username: string; displayName: string };
  sound: { title: string; artist: string } | null;
  hashtags: { hashtag: { tag: string } }[];
};

const clip = (s: string) => (s.length > TEXT_MAX ? `${s.slice(0, TEXT_MAX - 1)}…` : s);
const who = (u: { username: string; displayName: string }) => `${u.displayName || u.username} (@${u.username})`;

export function describeVideo(v: VideoRow) {
  const parts = [`${v.postType === "photo" ? "Photo" : "Video"} by ${who(v.user)}`];
  if (v.caption.trim()) parts.push(`"${v.caption.trim()}"`);
  const tags = v.hashtags.map((h) => `#${h.hashtag.tag}`);
  if (tags.length) parts.push(tags.join(" "));
  if (v.sound) parts.push(`sound: ${v.sound.title} by ${v.sound.artist}`);
  if (v.location) parts.push(`at ${v.location}`);
  return parts.join(" · ");
}

const SOURCE_VERB: Record<Source, string> = {
  liked: "You liked",
  saved: "You saved",
  watched: "You watched",
  posted: "You posted",
  comment: "You commented on",
  collection: "You added to a collection",
  message: "Chat",
};

type Row = {
  userId: string;
  source: Source;
  refId: string;
  videoId?: string | null;
  conversationId?: string | null;
  personId?: string | null;
  text: string;
  happenedAt: Date;
};

// --------------------------------------------------------------------------
// Collecting a person's history

async function collect(userId: string, sources: Source[], since: Date, chatIds: string[]): Promise<Row[]> {
  const rows: Row[] = [];
  const on = new Set(sources);
  const videoRow = (source: Source, refId: string, v: VideoRow, at: Date, extra = ""): Row => ({
    userId,
    source,
    refId,
    videoId: v.id,
    personId: v.user.id === userId ? null : v.user.id,
    text: clip(`${SOURCE_VERB[source]} ${extra}${describeVideo(v)}`),
    happenedAt: at,
  });

  if (on.has("liked")) {
    const likes = await prisma.like.findMany({
      where: { userId, createdAt: { gte: since } },
      orderBy: { createdAt: "desc" },
      take: PER_SOURCE,
      select: { createdAt: true, video: { select: { id: true, caption: true, location: true, postType: true, ...videoInclude } } },
    });
    for (const l of likes) rows.push(videoRow("liked", l.video.id, l.video, l.createdAt));
  }
  if (on.has("saved")) {
    const saves = await prisma.save.findMany({
      where: { userId, createdAt: { gte: since } },
      orderBy: { createdAt: "desc" },
      take: PER_SOURCE,
      select: { createdAt: true, video: { select: { id: true, caption: true, location: true, postType: true, ...videoInclude } } },
    });
    for (const s of saves) rows.push(videoRow("saved", s.video.id, s.video, s.createdAt));
  }
  if (on.has("watched")) {
    const views = await prisma.videoView.findMany({
      where: { userId, createdAt: { gte: since }, watchSeconds: { gte: 3 } },
      orderBy: { createdAt: "desc" },
      take: PER_SOURCE * 2,
      select: { createdAt: true, video: { select: { id: true, caption: true, location: true, postType: true, ...videoInclude } } },
    });
    const seen = new Set<string>();
    for (const w of views) {
      if (seen.has(w.video.id) || w.video.user.id === userId) continue;
      seen.add(w.video.id);
      rows.push(videoRow("watched", w.video.id, w.video, w.createdAt));
    }
  }
  if (on.has("posted")) {
    const posts = await prisma.video.findMany({
      where: { userId, createdAt: { gte: since }, status: "published" },
      orderBy: { createdAt: "desc" },
      take: PER_SOURCE,
      select: { id: true, caption: true, location: true, postType: true, createdAt: true, ...videoInclude },
    });
    for (const p of posts) rows.push(videoRow("posted", p.id, p, p.createdAt));
  }
  if (on.has("comment")) {
    const comments = await prisma.comment.findMany({
      where: { userId, createdAt: { gte: since }, isDeleted: false },
      orderBy: { createdAt: "desc" },
      take: PER_SOURCE,
      select: {
        id: true,
        text: true,
        createdAt: true,
        video: { select: { id: true, caption: true, location: true, postType: true, ...videoInclude } },
      },
    });
    for (const c of comments) rows.push(videoRow("comment", c.id, c.video, c.createdAt, `"${c.text.slice(0, 200)}" — `));
  }
  if (on.has("collection")) {
    const items = await prisma.collectionItem.findMany({
      where: { collection: { userId }, createdAt: { gte: since } },
      orderBy: { createdAt: "desc" },
      take: PER_SOURCE,
      select: {
        id: true,
        createdAt: true,
        collection: { select: { name: true } },
        video: { select: { id: true, caption: true, location: true, postType: true, ...videoInclude } },
      },
    });
    for (const c of items) {
      rows.push({
        ...videoRow("collection", c.id, c.video, c.createdAt),
        text: clip(`You added to your collection "${c.collection.name}": ${describeVideo(c.video)}`),
      });
    }
  }
  // Chats: only the ones the person allowed one by one, and only while they're still in them.
  if (chatIds.length) {
    const mine = await prisma.conversationParticipant.findMany({
      where: { userId, conversationId: { in: chatIds } },
      select: { conversationId: true },
    });
    const ids = mine.map((m) => m.conversationId);
    if (ids.length) {
      const messages = await prisma.message.findMany({
        where: { conversationId: { in: ids }, createdAt: { gte: since }, isDeleted: false, expiresAt: null },
        orderBy: { createdAt: "desc" },
        take: PER_SOURCE * 2,
        select: {
          id: true,
          type: true,
          text: true,
          conversationId: true,
          createdAt: true,
          sender: { select: { id: true, username: true, displayName: true } },
          conversation: {
            select: {
              isGroup: true,
              isSaved: true,
              name: true,
              participants: { select: { user: { select: { id: true, username: true, displayName: true } } } },
            },
          },
          sharedVideo: { select: { id: true, caption: true, location: true, postType: true, ...videoInclude } },
        },
      });
      for (const m of messages) {
        const body = (m.text ?? "").trim();
        if (!body && !m.sharedVideo) continue;
        const others = m.conversation.participants.map((p) => p.user).filter((u) => u.id !== userId);
        const chat = m.conversation.isSaved
          ? "your Saved Messages"
          : m.conversation.isGroup
            ? `the group "${m.conversation.name ?? "group"}"`
            : `your chat with ${others.map(who).join(", ") || "someone"}`;
        const from = m.sender.id === userId ? "You" : who(m.sender);
        const said = body ? `"${body.slice(0, 300)}"` : "";
        const shared = m.sharedVideo ? `${body ? " and " : ""}shared ${describeVideo(m.sharedVideo)}` : "";
        rows.push({
          userId,
          source: "message",
          refId: m.id,
          conversationId: m.conversationId,
          videoId: m.sharedVideo?.id ?? null,
          personId: m.sender.id === userId ? (others.length === 1 ? others[0].id : null) : m.sender.id,
          text: clip(`${from} in ${chat}: ${said}${shared}`),
          happenedAt: m.createdAt,
        });
      }
    }
  }
  return rows;
}

// --------------------------------------------------------------------------
// Indexing

export async function settingsOf(userId: string) {
  return (
    (await prisma.memorySettings.findUnique({ where: { userId } })) ?? {
      userId,
      enabled: false,
      sources: DEFAULT_SOURCES as string[],
      paused: false,
      chatIds: [] as string[],
      lastIndexedAt: null as Date | null,
    }
  );
}

export const allowedSources = (sources: string[]) => sources.filter((s): s is Source => (TOGGLE_SOURCES as readonly string[]).includes(s));

/** Adds new history for one person and embeds what isn't embedded yet. */
export async function indexUser(userId: string): Promise<{ added: number; embedded: number }> {
  const s = await settingsOf(userId);
  if (!s.enabled || s.paused) return { added: 0, embedded: 0 };
  const started = new Date();
  const floor = new Date(Date.now() - HISTORY_DAYS * DAY);
  // Overlap a little with the last pass so nothing slips between them.
  const since = s.lastIndexedAt && s.lastIndexedAt > floor ? new Date(s.lastIndexedAt.getTime() - 10 * 60 * 1000) : floor;
  const rows = await collect(userId, allowedSources(s.sources), since, s.chatIds);
  let added = 0;
  if (rows.length) {
    const r = await prisma.memoryItem.createMany({ data: rows, skipDuplicates: true });
    added = r.count;
  }
  let embedded = 0;
  if (aiOn()) {
    const todo = await prisma.memoryItem.findMany({
      where: { userId, forgotten: false, embedding: null },
      orderBy: { happenedAt: "desc" },
      take: EMBED_PER_PASS,
      select: { id: true, text: true },
    });
    for (let i = 0; i < todo.length; i += 100) {
      const batch = todo.slice(i, i + 100);
      const vectors = await embed(batch.map((t) => t.text));
      if (!vectors) break;
      await prisma.$transaction(batch.map((t, j) => prisma.memoryItem.update({ where: { id: t.id }, data: { embedding: toBytes(vectors[j]) } })));
      embedded += batch.length;
    }
  }
  await prisma.memorySettings.update({ where: { userId }, data: { lastIndexedAt: started } });
  return { added, embedded };
}

let running = false;
/** Background pass (AWS API timer): the people whose index is most out of date. */
export async function indexDueUsers(max = 20) {
  if (running) return;
  running = true;
  try {
    const due = await prisma.memorySettings.findMany({
      where: { enabled: true, paused: false, OR: [{ lastIndexedAt: null }, { lastIndexedAt: { lt: new Date(Date.now() - 2 * 60 * 1000) } }] },
      orderBy: { lastIndexedAt: { sort: "asc", nulls: "first" } },
      take: max,
      select: { userId: true },
    });
    for (const d of due) {
      await indexUser(d.userId).catch((err) => console.error("[memory] index failed", d.userId, err));
    }
  } finally {
    running = false;
  }
}

// --------------------------------------------------------------------------
// Understanding a question

const STOP = new Set(
  "a an and are at be by did do for from had has have i in is it me my of on or so that the this to was were what when where which who with you your yours video videos clip thing something one find show about".split(" "),
);

export type Understood = {
  from: Date | null;
  to: Date | null;
  when: string | null;
  sources: Source[];
  people: { id: string; username: string; displayName: string }[];
  words: string[];
  text: string;
};

const SOURCE_WORDS: [RegExp, Source[]][] = [
  [/\b(liked|likes|like)\b/g, ["liked"]],
  [/\b(saved|saves|save|bookmarked)\b/g, ["saved"]],
  [/\b(watched|watch|saw|seen|viewed)\b/g, ["watched"]],
  [/\b(posted|uploaded|my own|i made|i posted)\b/g, ["posted"]],
  [/\b(commented|comment|comments)\b/g, ["comment"]],
  [/\b(sent|send|messaged|message|messages|chat|chats|said|told|wrote|dm|dms)\b/g, ["message"]],
];

function startOfDay(d: Date) {
  const x = new Date(d);
  x.setUTCHours(0, 0, 0, 0);
  return x;
}

export function parseWhen(q: string, now = new Date()): { from: Date | null; to: Date | null; when: string | null; rest: string } {
  let rest = q;
  const take = (re: RegExp) => {
    const m = rest.match(re);
    if (m) rest = rest.replace(re, " ");
    return m;
  };
  const today = startOfDay(now);
  let m: RegExpMatchArray | null;
  if (take(/\btoday\b/)) return { from: today, to: null, when: "today", rest };
  if (take(/\byesterday\b/)) return { from: new Date(today.getTime() - DAY), to: today, when: "yesterday", rest };
  if (take(/\b(last|past) week\b/)) return { from: new Date(today.getTime() - 7 * DAY), to: null, when: "in the last week", rest };
  if (take(/\bthis week\b/)) return { from: new Date(today.getTime() - ((today.getUTCDay() + 6) % 7) * DAY), to: null, when: "this week", rest };
  if (take(/\b(last|past) month\b/)) {
    const from = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 1, 1));
    const to = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
    return { from, to, when: "last month", rest };
  }
  if (take(/\bthis month\b/)) return { from: new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)), to: null, when: "this month", rest };
  if (take(/\b(last|past) year\b/)) {
    return { from: new Date(Date.UTC(now.getUTCFullYear() - 1, 0, 1)), to: new Date(Date.UTC(now.getUTCFullYear(), 0, 1)), when: "last year", rest };
  }
  if (take(/\bthis year\b/)) return { from: new Date(Date.UTC(now.getUTCFullYear(), 0, 1)), to: null, when: "this year", rest };
  if ((m = take(/\b(\d{1,3}) (day|days|week|weeks|month|months) ago\b/))) {
    const n = Number(m[1]);
    const unit = m[2].startsWith("day") ? DAY : m[2].startsWith("week") ? 7 * DAY : 30 * DAY;
    const center = now.getTime() - n * unit;
    return { from: new Date(center - unit), to: new Date(center + unit), when: `about ${n} ${m[2]} ago`, rest };
  }
  return { from: null, to: null, when: null, rest };
}

export async function understand(userId: string, raw: string, now = new Date()): Promise<Understood> {
  const q = ` ${raw.toLowerCase().replace(/[^\p{L}\p{N}@#'\s]/gu, " ")} `;
  const w = parseWhen(q, now);
  let rest = w.rest;
  const sources = new Set<Source>();
  for (const [re, s] of SOURCE_WORDS) {
    if (rest.match(re)) {
      s.forEach((x) => sources.add(x));
      rest = rest.replace(re, " ");
    }
  }
  // People: @handles, or a name of someone who appears in this person's own memory.
  const people: Understood["people"] = [];
  const tokens = rest.split(/\s+/).filter(Boolean);
  const handles = tokens.filter((t) => t.startsWith("@") && t.length > 1).map((t) => t.slice(1));
  const plain = tokens.filter((t) => !t.startsWith("@") && t.length >= 3 && !STOP.has(t));
  if (handles.length || plain.length) {
    const known = await prisma.memoryItem.findMany({
      where: { userId, personId: { not: null }, forgotten: false },
      distinct: ["personId"],
      select: { personId: true },
      take: 2000,
    });
    const ids = known.map((k) => k.personId!).filter(Boolean);
    if (ids.length) {
      const users = await prisma.user.findMany({ where: { id: { in: ids } }, select: { id: true, username: true, displayName: true } });
      for (const u of users) {
        const names = [u.username.toLowerCase(), ...u.displayName.toLowerCase().split(/\s+/).filter((n) => n.length >= 3)];
        const hit = handles.find((h) => h === u.username.toLowerCase()) ?? plain.find((p) => names.includes(p.replace(/'s$/, "")));
        if (hit) {
          people.push(u);
          rest = rest.replace(new RegExp(`(^|\\s)@?${hit.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}('s)?(?=\\s|$)`, "g"), " ");
        }
      }
    }
  }
  const words = rest
    .split(/\s+/)
    .map((t) => t.replace(/^@/, "").replace(/'s$/, ""))
    .filter((t) => t.length >= 2 && !STOP.has(t));
  return { from: w.from, to: w.to, when: w.when, sources: [...sources], people, words, text: words.join(" ") };
}

// --------------------------------------------------------------------------
// Searching

export type MemoryHit = {
  id: string;
  source: string;
  sources: string[];
  refId: string;
  text: string;
  happenedAt: Date;
  videoId: string | null;
  conversationId: string | null;
  personId: string | null;
  score: number;
  /** Words from the question found in it. */
  matched: string[];
  /** How close in meaning it is to the question (0-1), when searching by meaning. */
  similarity: number | null;
};

export function matchedWords(words: string[], text: string) {
  const t = text.toLowerCase();
  return words.filter((w) => t.includes(w.length > 4 ? w.replace(/(ing|ed|es|s)$/, "") : w));
}
export function wordScore(words: string[], text: string) {
  return words.length ? matchedWords(words, text).length / words.length : 0;
}

/** Search one person's own memory. Returns hits newest-best first, before visibility checks. */
export async function searchMemory(userId: string, u: Understood, limit = 30): Promise<{ mode: "ai" | "words"; hits: MemoryHit[] }> {
  const where = {
    userId,
    forgotten: false,
    ...(u.sources.length ? { source: { in: u.sources } } : {}),
    ...(u.people.length ? { personId: { in: u.people.map((p) => p.id) } } : {}),
    ...(u.from || u.to ? { happenedAt: { ...(u.from ? { gte: u.from } : {}), ...(u.to ? { lt: u.to } : {}) } } : {}),
  };
  const items = await prisma.memoryItem.findMany({
    where,
    orderBy: { happenedAt: "desc" },
    take: 4000,
    select: { id: true, source: true, refId: true, text: true, happenedAt: true, videoId: true, conversationId: true, personId: true, embedding: true },
  });
  let mode: "ai" | "words" = "words";
  let query: Float32Array | null = null;
  if (u.text && aiOn() && items.some((i) => i.embedding)) {
    const v = await embed([u.text]);
    if (v) {
      query = v[0];
      mode = "ai";
    }
  }
  const scored: MemoryHit[] = [];
  for (const { embedding, ...i } of items) {
    const matched = matchedWords(u.words, i.text);
    const kw = u.words.length ? matched.length / u.words.length : 0;
    let score: number;
    let similarity: number | null = null;
    if (!u.words.length) score = 1;
    else if (query) {
      const vec = fromBytes(embedding);
      similarity = vec ? cosine(query, vec) : 0;
      score = 0.75 * similarity + 0.25 * kw;
      if (similarity < 0.3 && kw === 0) continue;
    } else {
      score = kw;
      if (kw === 0) continue;
    }
    scored.push({ ...i, sources: [i.source], score, matched, similarity });
  }
  scored.sort((a, b) => b.score - a.score || b.happenedAt.getTime() - a.happenedAt.getTime());
  // One result per video (a video you liked and watched shows once).
  const out: MemoryHit[] = [];
  const byVideo = new Map<string, MemoryHit>();
  for (const h of scored) {
    if (h.videoId && h.source !== "message" && h.source !== "comment") {
      const prev = byVideo.get(h.videoId);
      if (prev) {
        if (!prev.sources.includes(h.source)) prev.sources.push(h.source);
        continue;
      }
      byVideo.set(h.videoId, h);
    }
    out.push(h);
    if (out.length >= limit * 2) break;
  }
  return { mode, hits: out };
}
