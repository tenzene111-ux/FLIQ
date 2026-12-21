import { randomBytes } from "node:crypto";
import { prisma } from "../prisma/client.js";
import { InsufficientFundsError, moveAll } from "./ledger.js";
import { getOrCreateWallet } from "./wallet.js";
import { cosine, embed, fromBytes, toBytes } from "./memory.js";
import { underCap } from "./agent.js";

// FLIQ OPPORTUNITY rules: listings, matching, escrowed milestones,
// commission, disputes and fraud checks. Shared by the website and the AWS
// API (see opportunity-handlers.ts for the routes).

export const KINDS = ["brand", "project", "service"] as const;
export type Kind = (typeof KINDS)[number];
export const CATEGORIES = [
  "Video editing",
  "Content creation",
  "Music",
  "Dance",
  "Photography",
  "Design",
  "Voice-over",
  "Writing",
  "Comedy",
  "Fashion & beauty",
  "Gaming",
  "Education",
  "Other",
] as const;

export const MAX_MILESTONES = 10;
export const MAX_MILESTONE_COINS = 1_000_000;
export const MAX_SKILLS = 10;
export const MAX_LISTINGS_PER_DAY = 10;
export const MAX_APPLICATIONS_PER_DAY = 40;
export const AUTO_RELEASE_DAYS = 7;
export const OFFER_DAYS = 14;
/** New accounts can browse and apply, but paid listings from accounts
 * younger than this wait for the FLIQ team. */
export const NEW_ACCOUNT_DAYS = 3;
/** Disputes lost before someone's listings are put on hold. */
export const LOST_DISPUTES_LIMIT = 3;
/** Reports before a listing is put on hold. */
export const REPORTS_LIMIT = 3;

/** FLIQ's cut of each paid milestone, in percent (OPPORTUNITY_COMMISSION_PCT). */
export function commissionPct(): number {
  const n = Number(process.env.OPPORTUNITY_COMMISSION_PCT ?? "10");
  return Number.isFinite(n) ? Math.min(50, Math.max(0, Math.round(n))) : 10;
}

/** What the creator is paid (diamonds, 1:1 with coins) and FLIQ keeps. */
export function split(coins: number, pct: number) {
  const commission = Math.ceil((coins * pct) / 100);
  return { diamonds: coins - commission, commission };
}

export function newCode(prefix: string): string {
  const abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const b = randomBytes(7);
  return prefix + Array.from(b, (x) => abc[x % abc.length]).join("");
}

// ---------- fraud checks ----------

const PATTERNS: { re: RegExp; why: string }[] = [
  { re: /\b(paypal|venmo|cash ?app|zelle|western union|moneygram|wire transfer|bank transfer)\b/i, why: "asks to pay outside FLIQ" },
  { re: /\b(gift ?cards?|itunes card|steam card|google play card)\b/i, why: "mentions gift cards" },
  { re: /\b(bitcoin|btc|usdt|crypto|ethereum|wallet address)\b/i, why: "mentions crypto payment" },
  { re: /\b(whats ?app|telegram|signal app|wechat|kik)\b/i, why: "moves the chat off FLIQ" },
  { re: /\b(registration|joining|training|starter|deposit|security)\s+(fee|deposit|kit)\b/i, why: "asks for a fee up front" },
  { re: /\b(pay|send)\s+(me|us)\s+(first|upfront|up front|before)\b/i, why: "asks for money up front" },
  { re: /[\w.+-]+@[\w-]+\.[\w.]+/, why: "contains an email address" },
  { re: /(\+?\d[\d\s().-]{8,}\d)/, why: "contains a phone number" },
];

/** Why this text looks like a scam, or null. */
export function scamSignal(text: string): string | null {
  for (const p of PATTERNS) if (p.re.test(text)) return p.why;
  return null;
}

export async function accountAgeDays(userId: string) {
  const u = await prisma.user.findUnique({ where: { id: userId }, select: { createdAt: true } });
  return u ? (Date.now() - u.createdAt.getTime()) / 86_400_000 : 0;
}

export async function flag(targetType: string, targetId: string, reason: string, detail: string | null, reporterId: string | null) {
  await prisma.marketFlag.create({
    data: { targetType, targetId, reason, detail: detail?.slice(0, 500) ?? null, source: reporterId ? "user" : "auto", reporterId },
  });
}

export async function blockedBetween(a: string, b: string) {
  const x = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: a, blockedId: b }, { blockerId: b, blockedId: a }] },
    select: { id: true },
  });
  return Boolean(x);
}

// ---------- notifications and history ----------

/** "[o:CODE]" opens a listing, "[k:CODE]" a contract. */
export async function tell(actorId: string | null, recipientIds: string[], text: string, tag: string) {
  const ids = [...new Set(recipientIds)].filter((id) => id && id !== actorId);
  if (ids.length === 0) return;
  await prisma.notification.createMany({
    data: ids.map((recipientId) => ({ recipientId, actorId, type: "opportunity", commentText: `${text} ${tag}`.slice(0, 300) })),
  });
}

export async function log(contractId: string, actorId: string | null, kind: string, detail: Record<string, unknown> = {}) {
  await prisma.contractEvent.create({ data: { contractId, actorId, kind, detail: detail as object } });
}

// ---------- messaging ----------

/**
 * The 1:1 chat for a deal. Both people already agreed to talk (one applied,
 * the other answered), so it isn't a message request. Blocks still apply.
 */
export async function dealChat(a: string, b: string): Promise<string | null> {
  if (await blockedBetween(a, b)) return null;
  const existing = await prisma.conversation.findFirst({
    where: { isGroup: false, isSaved: false, participants: { some: { userId: a } }, AND: { participants: { some: { userId: b } } } },
    select: { id: true },
  });
  if (existing) {
    await prisma.conversationParticipant.updateMany({ where: { conversationId: existing.id }, data: { isRequest: false } });
    return existing.id;
  }
  const c = await prisma.conversation.create({ data: { participants: { create: [{ userId: a }, { userId: b }] } } });
  return c.id;
}

// ---------- escrow ----------

/** The client pays a milestone's coins into escrow. */
export async function fundMilestone(milestoneId: string, clientId: string) {
  const m = await prisma.contractMilestone.findUniqueOrThrow({ where: { id: milestoneId } });
  await getOrCreateWallet(clientId);
  await prisma.$transaction(async (tx) => {
    const claimed = await tx.contractMilestone.updateMany({
      where: { id: milestoneId, status: "pending" },
      data: { status: "funded", fundedAt: new Date() },
    });
    if (claimed.count === 0) throw new Error("NOT_PENDING");
    await moveAll(tx, [{ userId: clientId, currency: "coins", amount: -m.coins, kind: "deal_escrow", refId: m.id }]);
  });
}

/**
 * Pays out a milestone held in escrow: `creatorShare` percent of it goes to
 * the creator (minus FLIQ's commission on that part), the rest back to the
 * client. 100 = release, 0 = refund.
 */
export async function settleMilestone(milestoneId: string, creatorShare: number, actorId: string | null) {
  const m = await prisma.contractMilestone.findUniqueOrThrow({ where: { id: milestoneId }, include: { contract: true } });
  const c = m.contract;
  const toCreatorCoins = Math.floor((m.coins * Math.min(100, Math.max(0, creatorShare))) / 100);
  const refund = m.coins - toCreatorCoins;
  const { diamonds, commission } = split(toCreatorCoins, c.commissionPct);
  const status = refund === 0 ? "released" : toCreatorCoins === 0 ? "refunded" : "split";
  if (diamonds > 0) await getOrCreateWallet(c.creatorId);
  await prisma.$transaction(async (tx) => {
    const claimed = await tx.contractMilestone.updateMany({
      where: { id: m.id, status: { in: ["funded", "submitted", "disputed"] } },
      data: { status, releasedAt: new Date(), paidDiamonds: diamonds, commissionCoins: commission, refundedCoins: refund, autoReleaseAt: null },
    });
    if (claimed.count === 0) throw new Error("NOT_HELD");
    const moves = [];
    if (diamonds > 0) moves.push({ userId: c.creatorId, currency: "diamonds" as const, amount: diamonds, kind: "deal_payment" as const, refId: m.id });
    if (refund > 0) moves.push({ userId: c.clientId, currency: "coins" as const, amount: refund, kind: "deal_refund" as const, refId: m.id });
    await moveAll(tx, moves);
  });
  await log(c.id, actorId, status === "released" ? "milestone_released" : status === "refunded" ? "milestone_refunded" : "milestone_split", {
    milestone: m.title,
    coins: m.coins,
    creatorDiamonds: diamonds,
    commission,
    refunded: refund,
  });
  await finishIfDone(c.id);
  return { status, diamonds, commission, refund };
}

/** A contract is complete when every milestone is paid out or refunded. */
export async function finishIfDone(contractId: string) {
  const ms = await prisma.contractMilestone.findMany({ where: { contractId }, select: { status: true } });
  const open = ms.some((m) => ["pending", "funded", "submitted", "disputed"].includes(m.status));
  const anyPending = ms.some((m) => m.status === "pending");
  if (open) {
    if (!ms.some((m) => m.status === "disputed")) {
      await prisma.contract.updateMany({ where: { id: contractId, status: "disputed" }, data: { status: "active" } });
    }
    return;
  }
  if (anyPending) return;
  const done = await prisma.contract.updateMany({
    where: { id: contractId, status: { in: ["active", "disputed"] } },
    data: { status: "completed", completedAt: new Date() },
  });
  if (done.count) {
    const c = await prisma.contract.findUniqueOrThrow({ where: { id: contractId } });
    await log(contractId, null, "completed");
    await tell(null, [c.clientId, c.creatorId], `Contract complete: ${c.title}`, `[k:${c.code}]`);
  }
}

export { InsufficientFundsError };

// ---------- matching ----------

export async function verifiedSkills(userId: string): Promise<string[]> {
  const rows = await prisma.credential.findMany({
    where: { holderId: userId, kind: "skill", status: "active", OR: [{ expiresAt: null }, { expiresAt: { gt: new Date() } }] },
    select: { title: true },
  });
  return rows.map((r) => r.title);
}

const norm = (s: string) => s.toLowerCase().trim();
export function normSkills(list: string[]): string[] {
  const out: string[] = [];
  for (const s of list) {
    const t = s.trim().slice(0, 40);
    if (t && !out.some((o) => norm(o) === norm(t))) out.push(t);
  }
  return out.slice(0, MAX_SKILLS);
}

export function sharedSkills(a: string[], b: string[]) {
  const set = new Set(b.map(norm));
  return a.filter((x) => set.has(norm(x)));
}

export const listingText = (o: { title: string; description: string; category: string; skills: string[] }) =>
  `${o.title}. ${o.category}. Skills: ${o.skills.join(", ")}. ${o.description}`.slice(0, 2000);
export const profileText = (p: { headline: string | null; skills: string[]; rateNote: string | null }, bio: string | null, verified: string[]) =>
  `${p.headline ?? ""}. Skills: ${[...p.skills, ...verified].join(", ")}. ${bio ?? ""} ${p.rateNote ?? ""}`.slice(0, 2000);

/** One embedding, or null when AI is off or the monthly cap is reached. */
export async function embedOne(text: string): Promise<Uint8Array<ArrayBuffer> | null> {
  if (!process.env.OPENAI_API_KEY || !(await underCap())) return null;
  const v = await embed([text]);
  return v ? toBytes(v[0]) : null;
}

export function similarity(a: Uint8Array | null | undefined, b: Uint8Array | null | undefined): number | null {
  const x = fromBytes(a);
  const y = fromBytes(b);
  return x && y && x.length === y.length ? cosine(x, y) : null;
}

/** Score and reasons for how well a creator fits a listing. */
export function matchScore(
  listing: { skills: string[]; category: string; embedding: Uint8Array | null },
  creator: { skills: string[]; verified: string[]; embedding: Uint8Array | null; headline: string | null },
) {
  const why: string[] = [];
  let score = 0;
  const v = sharedSkills(listing.skills, creator.verified);
  if (v.length) {
    score += 0.3 * v.length;
    why.push(`Verified skill${v.length > 1 ? "s" : ""}: ${v.join(", ")}`);
  }
  const s = sharedSkills(listing.skills, creator.skills).filter((x) => !v.some((y) => norm(y) === norm(x)));
  if (s.length) {
    score += 0.15 * s.length;
    why.push(`Skills: ${s.join(", ")}`);
  }
  if (creator.headline && norm(creator.headline).includes(norm(listing.category))) {
    score += 0.1;
    why.push(`Works in ${listing.category}`);
  }
  const sim = similarity(listing.embedding, creator.embedding);
  if (sim != null) {
    score += Math.max(0, sim);
    if (sim > 0.35) why.push("Profile is similar to what's asked (AI match)");
  }
  return { score, why };
}

// ---------- timers (AWS API, every minute) ----------

/** Submitted work the client didn't answer in 7 days is paid out. */
export async function autoReleaseDue() {
  const due = await prisma.contractMilestone.findMany({
    where: { status: "submitted", autoReleaseAt: { lte: new Date() } },
    include: { contract: true },
    take: 50,
  });
  for (const m of due) {
    try {
      await settleMilestone(m.id, 100, null);
      await tell(null, [m.contract.clientId, m.contract.creatorId], `Paid automatically after ${AUTO_RELEASE_DAYS} days: ${m.title}`, `[k:${m.contract.code}]`);
    } catch (err) {
      console.error("[opportunity] auto-release failed", m.id, err);
    }
  }
}

/** Offers nobody answered in 14 days lapse. */
export async function expireOffers() {
  const old = new Date(Date.now() - OFFER_DAYS * 86_400_000);
  await prisma.contract.updateMany({ where: { status: "offered", createdAt: { lt: old } }, data: { status: "declined" } });
}

export async function runOpportunityTimers() {
  await autoReleaseDue();
  await expireOffers();
}
