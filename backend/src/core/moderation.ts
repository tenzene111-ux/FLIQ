import { prisma } from "../prisma/client.js";

/**
 * Automatic safety checks.
 *
 * Two layers:
 *  1. Spam rules that need no outside service: links from brand-new
 *     accounts, mass @mentions, character floods, and the same message
 *     posted over and over.
 *  2. Harmful-content detection with OpenAI's free moderation model (text
 *     and images), switched on by the same OPENAI_API_KEY as auto-captions.
 *
 * Verdicts: "block" (rejected outright — the most serious categories),
 * "review" (allowed but queued for a human in Admin → Reports), or "allow".
 * If the moderation service is unreachable the content is allowed (and
 * user reports still work) rather than breaking posting for everyone.
 */

export type Verdict = { verdict: "allow" | "review" | "block"; reason?: ReportReason; detail?: string };
export type ReportReason = "spam" | "harassment" | "violence" | "hate" | "sexual" | "dangerous" | "scam" | "other";

// Rejected outright when detected.
const SEVERE = new Set([
  "sexual/minors",
  "self-harm/instructions",
  "violence/graphic",
  "hate/threatening",
  "harassment/threatening",
  "illicit/violent",
]);

function categoryToReason(category: string): ReportReason {
  const top = category.split("/")[0];
  if (top === "sexual") return "sexual";
  if (top === "hate") return "hate";
  if (top === "harassment") return "harassment";
  if (top === "violence") return "violence";
  return "dangerous"; // self-harm, illicit
}

const URL_RE = /\b(?:https?:\/\/|www\.)\S+|\b[a-z0-9-]+\.(?:com|net|org|io|xyz|ru|cn|link|click|top|shop|app)\b/i;
const NEW_ACCOUNT_MS = 3 * 86_400_000;

export function spamRules(text: string, author: { createdAt: Date }, recentSameTextCount = 0): Verdict | null {
  const mentions = text.match(/@\w+/g)?.length ?? 0;
  if (mentions > 5) return { verdict: "block", reason: "spam", detail: "Too many @mentions in one message" };
  if (/(.)\1{24,}/.test(text)) return { verdict: "block", reason: "spam", detail: "Character flood" };
  if (recentSameTextCount >= 2) return { verdict: "block", reason: "spam", detail: "Same message posted repeatedly" };
  if (URL_RE.test(text) && Date.now() - author.createdAt.getTime() < NEW_ACCOUNT_MS) {
    return { verdict: "block", reason: "scam", detail: "New accounts can't post links yet" };
  }
  return null;
}

type ModerationInput = { type: "text"; text: string } | { type: "image_url"; image_url: { url: string } };

async function callModeration(input: ModerationInput[]): Promise<Verdict> {
  const key = process.env.OPENAI_API_KEY;
  if (!key || input.length === 0) return { verdict: "allow" };
  try {
    const res = await fetch(`${(process.env.OPENAI_API_BASE ?? "https://api.openai.com/v1").replace(/\/$/, "")}/moderations`, {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ model: "omni-moderation-latest", input }),
      signal: AbortSignal.timeout(6000),
    });
    if (!res.ok) throw new Error(`moderation ${res.status}`);
    const data = (await res.json()) as { results: { flagged: boolean; categories: Record<string, boolean>; category_scores: Record<string, number> }[] };
    let worst: Verdict = { verdict: "allow" };
    for (const r of data.results ?? []) {
      const hits = Object.entries(r.categories).filter(([, v]) => v).map(([k]) => k);
      const severe = hits.find((c) => SEVERE.has(c)) ?? Object.keys(r.category_scores).find((c) => SEVERE.has(c) && r.category_scores[c] > 0.7);
      if (severe) return { verdict: "block", reason: categoryToReason(severe), detail: `Detected: ${severe}` };
      if (r.flagged && hits.length) worst = { verdict: "review", reason: categoryToReason(hits[0]), detail: `Detected: ${hits.join(", ")}` };
    }
    return worst;
  } catch (err) {
    console.error("[moderation] check failed, allowing", err);
    return { verdict: "allow" };
  }
}

export function moderateText(text: string) {
  const t = text.trim();
  return t ? callModeration([{ type: "text", text: t.slice(0, 4000) }]) : Promise.resolve<Verdict>({ verdict: "allow" });
}

function absolute(url: string) {
  if (/^(https?:|data:image\/)/.test(url)) return url;
  const base = process.env.NEXT_PUBLIC_APP_URL;
  return base ? new URL(url, base).toString() : null;
}

export function moderateImages(urls: string[]) {
  const input = urls
    .map(absolute)
    .filter((u): u is string => Boolean(u))
    .slice(0, 4)
    .map((url) => ({ type: "image_url" as const, image_url: { url } }));
  return callModeration(input);
}

/**
 * Full check for something a person is about to post. `recentTexts` lets the
 * caller pass the author's recent messages of the same kind for duplicate
 * detection.
 */
export async function checkPost(text: string, author: { createdAt: Date }, recentTexts: string[] = []): Promise<Verdict> {
  const normalized = text.trim().toLowerCase();
  const dupes = normalized.length >= 4 ? recentTexts.filter((t) => t.trim().toLowerCase() === normalized).length : 0;
  return spamRules(text, author, dupes) ?? (await moderateText(text));
}

export const BLOCKED_MESSAGE = "This goes against our Community Guidelines, so it wasn't posted.";

/** What to tell the poster: spam rules explain themselves; harmful-content hits get the generic message. */
export function blockedMessage(v: Verdict) {
  return (v.reason === "spam" || v.reason === "scam") && v.detail ? v.detail : BLOCKED_MESSAGE;
}

/** Puts an automatically detected item in the admin review queue. */
export async function autoReport(opts: {
  targetType: "video" | "comment" | "message" | "user" | "live_comment";
  videoId?: string;
  commentId?: string;
  messageId?: string;
  reportedUserId?: string;
  verdict: Verdict;
  autoAction?: "hidden";
}) {
  await prisma.report
    .create({
      data: {
        source: "auto",
        targetType: opts.targetType,
        reason: opts.verdict.reason ?? "other",
        details: opts.verdict.detail,
        severity: opts.verdict.verdict === "block" ? 3 : 2,
        autoAction: opts.autoAction,
        videoId: opts.videoId,
        commentId: opts.commentId,
        messageId: opts.messageId,
        reportedUserId: opts.reportedUserId,
      },
    })
    .catch((err) => console.error("[moderation] could not file auto report", err));
}

/**
 * Background check for a new post's images (cover / photos). A severe hit
 * takes the post down right away pending review; anything else flagged is
 * queued for review.
 */
export async function moderateNewPost(videoId: string) {
  const video = await prisma.video.findUnique({ where: { id: videoId }, include: { photos: true } });
  if (!video || video.status !== "published") return;
  const images = [video.thumbnailUrl, ...video.photos.map((p) => p.url)].filter(Boolean);
  const verdict = await moderateImages(images);
  if (verdict.verdict === "allow") return;
  if (verdict.verdict === "block") {
    await prisma.video.update({ where: { id: videoId }, data: { status: "removed" } });
  }
  await autoReport({
    targetType: "video",
    videoId,
    reportedUserId: video.userId,
    verdict,
    autoAction: verdict.verdict === "block" ? "hidden" : undefined,
  });
}

/** How many different people must report something before it's hidden pending review. */
export const AUTO_HIDE_REPORTERS = 3;
