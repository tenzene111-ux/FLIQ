import { z } from "zod";
import type { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import {
  AUTO_RELEASE_DAYS,
  CATEGORIES,
  KINDS,
  LOST_DISPUTES_LIMIT,
  MAX_APPLICATIONS_PER_DAY,
  MAX_LISTINGS_PER_DAY,
  MAX_MILESTONES,
  MAX_MILESTONE_COINS,
  NEW_ACCOUNT_DAYS,
  REPORTS_LIMIT,
  InsufficientFundsError,
  accountAgeDays,
  blockedBetween,
  commissionPct,
  dealChat,
  embedOne,
  finishIfDone,
  flag,
  fundMilestone,
  listingText,
  log,
  matchScore,
  newCode,
  normSkills,
  profileText,
  scamSignal,
  settleMilestone,
  split,
  tell,
  verifiedSkills,
} from "./opportunity.js";

// FLIQ OPPORTUNITY request handlers (/api/opportunity/...), shared by the
// website's route and the AWS API's controller.
//
//   GET    /opportunity?tab=for-you|brand|project|service|mine|applied&q=&category=
//   POST   /opportunity                               new listing
//   GET    /opportunity/:code                         a listing (and my application)
//   PATCH  /opportunity/:code                         edit, pause, close (owner)
//   GET    /opportunity/:code/applications            applications (owner)
//   GET    /opportunity/:code/matches                 creators who fit (owner)
//   POST   /opportunity/:code/invite { username }     ask a matched creator to apply
//   POST   /opportunity/:code/apply { message, proposedCoins, plan }
//   DELETE /opportunity/:code/apply                   withdraw
//   PATCH  /opportunity/applications/:id { status }   shortlist / decline (owner)
//   POST   /opportunity/applications/:id/chat         open the chat between both sides
//   GET    /opportunity/profile, PATCH /opportunity/profile   my marketplace profile
//   GET    /opportunity/deals                         my contracts + earnings and commission
//   POST   /opportunity/contracts { applicationId, title, terms, milestones }
//   GET    /opportunity/contracts/:code
//   POST   /opportunity/contracts/:code/(accept|decline|cancel)
//   POST   /opportunity/contracts/:code/milestones/:id/(fund|submit|approve|changes|refund|dispute)
//   POST   /opportunity/report { targetType, target, reason, details }
//   GET    /opportunity/on/user/:username             someone's open listings
//   GET    /opportunity/admin                         FLIQ team: held listings, flags, disputes
//   POST   /opportunity/admin/disputes/:id { resolution, creatorPct?, note }
//   POST   /opportunity/admin/listings/:code { action: approve|remove }
//   POST   /opportunity/admin/flags/:id { status: cleared|actioned }

export type Viewer = { id: string; isAdmin: boolean } | null;
type Query = { tab?: string | null; q?: string | null; category?: string | null };

const SIGN_IN = () => fail("Sign in to use FLIQ OPPORTUNITY.", 401);
const NOT_FOUND = () => fail("This listing doesn't exist or isn't available.", 404);
const NO_CONTRACT = () => fail("This contract doesn't exist or isn't yours.", 404);

const skills = z.array(z.string().trim().min(1).max(40)).max(10);
const listingFields = z.object({
  kind: z.enum(KINDS),
  title: z.string().trim().min(4).max(100),
  description: z.string().trim().min(20).max(4000),
  category: z.enum(CATEGORIES),
  skills,
  budgetCoins: z.number().int().min(0).max(MAX_MILESTONE_COINS * MAX_MILESTONES),
  deadline: z.string().datetime().nullable(),
  remote: z.boolean(),
  location: z.string().trim().max(80).nullable(),
  maxApplicants: z.number().int().min(1).max(1000).nullable(),
});
const createSchema = listingFields.extend({
  skills: skills.default([]),
  budgetCoins: listingFields.shape.budgetCoins.default(0),
  deadline: listingFields.shape.deadline.default(null),
  remote: listingFields.shape.remote.default(true),
  location: listingFields.shape.location.default(null),
  maxApplicants: listingFields.shape.maxApplicants.default(null),
});
const patchSchema = listingFields.omit({ kind: true }).partial().extend({ status: z.enum(["open", "paused", "closed"]).optional() });

const planStep = z.object({ title: z.string().trim().min(1).max(80), coins: z.number().int().min(0).max(MAX_MILESTONE_COINS), days: z.number().int().min(0).max(365).optional() });
const applySchema = z.object({
  message: z.string().trim().min(10).max(2000),
  proposedCoins: z.number().int().min(0).max(MAX_MILESTONE_COINS * MAX_MILESTONES).default(0),
  plan: z.array(planStep).max(MAX_MILESTONES).default([]),
});
const milestoneSchema = z.object({
  title: z.string().trim().min(1).max(80),
  description: z.string().trim().max(500).nullable().optional(),
  coins: z.number().int().min(1).max(MAX_MILESTONE_COINS),
  dueAt: z.string().datetime().nullable().optional(),
});
const contractSchema = z.object({
  applicationId: z.string().min(1).max(64),
  title: z.string().trim().min(4).max(100),
  terms: z.string().trim().min(10).max(4000),
  milestones: z.array(milestoneSchema).min(1).max(MAX_MILESTONES),
});
const profileSchema = z.object({
  openToWork: z.boolean().optional(),
  headline: z.string().trim().max(100).nullable().optional(),
  skills: skills.optional(),
  rateNote: z.string().trim().max(200).nullable().optional(),
});
const reportSchema = z.object({
  targetType: z.enum(["opportunity", "user", "application", "contract"]),
  target: z.string().trim().min(1).max(64),
  reason: z.enum(["scam", "fake", "off_platform_payment", "spam", "harassment", "other"]),
  details: z.string().trim().max(500).optional(),
});

function parse<T>(schema: z.ZodType<T>, body: unknown): { ok: true; data: T } | { ok: false; reply: Reply } {
  const r = schema.safeParse(body ?? {});
  if (r.success) return { ok: true, data: r.data };
  const issue = r.error.issues[0];
  return { ok: false, reply: fail(`${issue?.path.join(".") || "body"}: ${issue?.message ?? "invalid"}`, 400) };
}

// ---------- listings ----------

const listingInclude = {
  owner: { select: publicUserSelect },
  _count: { select: { applications: { where: { status: { notIn: ["withdrawn"] } } } } },
} satisfies Prisma.OpportunityInclude;
type ListingRow = Prisma.OpportunityGetPayload<{ include: typeof listingInclude }>;

const kindLabel: Record<string, string> = { brand: "Brand deal", project: "Creative project", service: "Service" };

function card(o: ListingRow, me: string | null, extra: Record<string, unknown> = {}) {
  const mine = o.ownerId === me;
  return {
    code: o.code,
    kind: o.kind,
    kindLabel: kindLabel[o.kind] ?? "Listing",
    title: o.title,
    description: o.description,
    category: o.category,
    skills: o.skills,
    budgetCoins: o.budgetCoins,
    deadline: o.deadline,
    remote: o.remote,
    location: o.location,
    maxApplicants: o.maxApplicants,
    status: o.status,
    holdReason: mine ? o.holdReason : null,
    applications: mine ? o._count.applications : undefined,
    views: mine ? o.views : undefined,
    owner: serializeUserBrief(o.owner),
    mine,
    createdAt: o.createdAt,
    link: `https://fliqapp.app/o/${o.code}`,
    ...extra,
  };
}

async function loadListing(code: string) {
  return prisma.opportunity.findUnique({ where: { code: code.toUpperCase() }, include: listingInclude });
}

async function maySee(o: ListingRow, viewer: Viewer): Promise<boolean> {
  const me = viewer?.id ?? null;
  if (me === o.ownerId || viewer?.isAdmin) return true;
  if (me && (await blockedBetween(me, o.ownerId))) return false;
  if (o.status === "open") return true;
  if (o.status === "paused" || o.status === "closed") {
    if (!me) return false;
    const a = await prisma.opportunityApplication.findUnique({ where: { opportunityId_applicantId: { opportunityId: o.id, applicantId: me } } });
    return Boolean(a);
  }
  return false;
}

async function listListings(viewer: Viewer, q: Query): Promise<Reply> {
  const me = viewer?.id ?? null;
  const tab = q.tab ?? "for-you";
  const text = (q.q ?? "").trim();
  const where: Prisma.OpportunityWhereInput = { status: "open" };
  if (tab === "mine") {
    if (!me) return SIGN_IN();
    const rows = await prisma.opportunity.findMany({ where: { ownerId: me, status: { not: "removed" } }, include: listingInclude, orderBy: { createdAt: "desc" }, take: 100 });
    return ok({ listings: rows.map((o) => card(o, me)) });
  }
  if (tab === "applied") {
    if (!me) return SIGN_IN();
    const apps = await prisma.opportunityApplication.findMany({
      where: { applicantId: me },
      include: { opportunity: { include: listingInclude } },
      orderBy: { updatedAt: "desc" },
      take: 100,
    });
    return ok({
      listings: apps.filter((a) => a.opportunity.status !== "removed").map((a) => card(a.opportunity, me, { myApplication: { id: a.id, status: a.status } })),
    });
  }
  if ((KINDS as readonly string[]).includes(tab)) where.kind = tab;
  if (q.category && (CATEGORIES as readonly string[]).includes(q.category)) where.category = q.category;
  if (text) {
    where.OR = [
      { title: { contains: text, mode: "insensitive" } },
      { description: { contains: text, mode: "insensitive" } },
      { skills: { has: text } },
    ];
  }
  if (me) {
    const blocks = await prisma.blockedUser.findMany({ where: { OR: [{ blockerId: me }, { blockedId: me }] }, select: { blockerId: true, blockedId: true } });
    const hidden = blocks.map((b) => (b.blockerId === me ? b.blockedId : b.blockerId));
    if (hidden.length) where.ownerId = { notIn: hidden };
  }
  const rows = await prisma.opportunity.findMany({ where, include: listingInclude, orderBy: { createdAt: "desc" }, take: tab === "for-you" ? 200 : 60 });
  if (tab !== "for-you" || !me) return ok({ listings: rows.map((o) => card(o, me)) });

  // For you: listings that fit my marketplace profile and verified skills.
  const profile = await prisma.marketProfile.findUnique({ where: { userId: me } });
  const verified = await verifiedSkills(me);
  const mySkills = profile?.skills ?? [];
  const scored = rows
    .filter((o) => o.ownerId !== me)
    .map((o) => {
      const m = matchScore(o, { skills: mySkills, verified, embedding: profile?.embedding ?? null, headline: profile?.headline ?? null });
      return { o, ...m };
    })
    .sort((a, b) => b.score - a.score || b.o.createdAt.getTime() - a.o.createdAt.getTime())
    .slice(0, 60);
  return ok({
    listings: scored.map((s) => card(s.o, me, { why: s.why })),
    personalised: mySkills.length > 0 || verified.length > 0 || Boolean(profile?.embedding),
  });
}

async function createListing(me: string, body: unknown): Promise<Reply> {
  const p = parse(createSchema, body);
  if (!p.ok) return p.reply;
  const d = p.data;
  const today = await prisma.opportunity.count({ where: { ownerId: me, createdAt: { gt: new Date(Date.now() - 86_400_000) } } });
  if (today >= MAX_LISTINGS_PER_DAY) return fail(`You can post up to ${MAX_LISTINGS_PER_DAY} listings a day.`, 429);
  const signal = scamSignal(`${d.title}\n${d.description}\n${d.location ?? ""}`);
  const young = d.kind !== "service" && d.budgetCoins > 0 && (await accountAgeDays(me)) < NEW_ACCOUNT_DAYS;
  const holdReason = signal ? `This listing ${signal}. Keep payments and chats on FLIQ.` : young ? "Paid listings from new accounts are checked by the FLIQ team first." : null;
  const embedding = await embedOne(listingText({ ...d, skills: normSkills(d.skills) }));
  const o = await prisma.opportunity.create({
    data: {
      code: newCode("O"),
      ownerId: me,
      kind: d.kind,
      title: d.title,
      description: d.description,
      category: d.category,
      skills: normSkills(d.skills),
      budgetCoins: d.budgetCoins,
      deadline: d.deadline ? new Date(d.deadline) : null,
      remote: d.remote,
      location: d.location,
      maxApplicants: d.maxApplicants,
      status: holdReason ? "held" : "open",
      holdReason,
      embedding,
    },
    include: listingInclude,
  });
  if (holdReason) await flag("opportunity", o.id, signal ? "scam_pattern" : "new_account_paid", holdReason, null);
  return ok({ listing: card(o, me) }, 201);
}

async function viewListing(viewer: Viewer, code: string): Promise<Reply> {
  const o = await loadListing(code);
  if (!o || !(await maySee(o, viewer))) return NOT_FOUND();
  const me = viewer?.id ?? null;
  let myApplication = null;
  if (me && me !== o.ownerId) {
    await prisma.opportunity.update({ where: { id: o.id }, data: { views: { increment: 1 } } });
    const a = await prisma.opportunityApplication.findUnique({ where: { opportunityId_applicantId: { opportunityId: o.id, applicantId: me } } });
    if (a) myApplication = { id: a.id, status: a.status, message: a.message, proposedCoins: a.proposedCoins, plan: a.plan };
  }
  return ok({ listing: card(o, me, { myApplication }), commissionPct: commissionPct() });
}

async function editListing(me: string, code: string, body: unknown): Promise<Reply> {
  const o = await loadListing(code);
  if (!o || o.ownerId !== me || o.status === "removed") return NOT_FOUND();
  const p = parse(patchSchema, body);
  if (!p.ok) return p.reply;
  const d = p.data;
  const data: Prisma.OpportunityUpdateInput = {};
  for (const k of ["title", "description", "category", "budgetCoins", "remote", "location", "maxApplicants"] as const) {
    if (d[k] !== undefined) (data as Record<string, unknown>)[k] = d[k];
  }
  if (d.skills !== undefined) data.skills = normSkills(d.skills);
  if (d.deadline !== undefined) data.deadline = d.deadline ? new Date(d.deadline) : null;
  const text = `${d.title ?? o.title}\n${d.description ?? o.description}\n${d.location ?? o.location ?? ""}`;
  const signal = scamSignal(text);
  if (o.status === "held") {
    if (d.status) return fail("This listing is waiting for the FLIQ team.", 409);
  } else if (signal) {
    data.status = "held";
    data.holdReason = `This listing ${signal}. Keep payments and chats on FLIQ.`;
    await flag("opportunity", o.id, "scam_pattern", String(data.holdReason), null);
  } else if (d.status) {
    data.status = d.status;
  }
  if (d.title || d.description || d.skills || d.category) {
    const emb = await embedOne(listingText({ title: d.title ?? o.title, description: d.description ?? o.description, category: d.category ?? o.category, skills: d.skills ?? o.skills }));
    if (emb) data.embedding = emb;
  }
  const u = await prisma.opportunity.update({ where: { id: o.id }, data, include: listingInclude });
  return ok({ listing: card(u, me) });
}

// ---------- applications ----------

function appView(a: Prisma.OpportunityApplicationGetPayload<{ include: { applicant: { select: typeof publicUserSelect } } }>, extra: Record<string, unknown> = {}) {
  return {
    id: a.id,
    status: a.status,
    message: a.message,
    proposedCoins: a.proposedCoins,
    plan: a.plan,
    warning: a.warning,
    applicant: serializeUserBrief(a.applicant),
    createdAt: a.createdAt,
    ...extra,
  };
}

async function apply(me: string, code: string, body: unknown): Promise<Reply> {
  const o = await loadListing(code);
  if (!o || !(await maySee(o, { id: me, isAdmin: false }))) return NOT_FOUND();
  if (o.ownerId === me) return fail("This is your own listing.", 400);
  if (o.status !== "open") return fail("This listing isn't taking applications.", 409);
  const p = parse(applySchema, body);
  if (!p.ok) return p.reply;
  const existing = await prisma.opportunityApplication.findUnique({ where: { opportunityId_applicantId: { opportunityId: o.id, applicantId: me } } });
  if (existing && existing.status !== "withdrawn") return fail("You already applied.", 409);
  const today = await prisma.opportunityApplication.count({ where: { applicantId: me, createdAt: { gt: new Date(Date.now() - 86_400_000) } } });
  if (today >= MAX_APPLICATIONS_PER_DAY) return fail(`You can apply ${MAX_APPLICATIONS_PER_DAY} times a day.`, 429);
  if (o.maxApplicants && o._count.applications >= o.maxApplicants) return fail("This listing has all the applications it wants.", 409);
  const signal = scamSignal(p.data.message);
  const warning = signal ? `This message ${signal}. Only pay and get paid through a FLIQ contract.` : null;
  const data = { message: p.data.message, proposedCoins: p.data.proposedCoins, plan: p.data.plan, status: "pending", warning };
  const a = existing
    ? await prisma.opportunityApplication.update({ where: { id: existing.id }, data })
    : await prisma.opportunityApplication.create({ data: { ...data, opportunityId: o.id, applicantId: me } });
  if (signal) await flag("application", a.id, "scam_pattern", warning, null);
  const verb = o.kind === "service" ? "wants to book your service" : "applied to";
  await tell(me, [o.ownerId], `${verb}: ${o.title}`, `[o:${o.code}]`);
  return ok({ application: { id: a.id, status: a.status } }, 201);
}

async function withdraw(me: string, code: string): Promise<Reply> {
  const o = await loadListing(code);
  if (!o) return NOT_FOUND();
  const a = await prisma.opportunityApplication.findUnique({ where: { opportunityId_applicantId: { opportunityId: o.id, applicantId: me } } });
  if (!a) return fail("You haven't applied.", 404);
  if (a.status === "hired") return fail("You're already hired. Cancel the contract instead.", 409);
  await prisma.opportunityApplication.update({ where: { id: a.id }, data: { status: "withdrawn" } });
  return ok({ application: { id: a.id, status: "withdrawn" } });
}

async function applicationsOf(me: string, code: string): Promise<Reply> {
  const o = await loadListing(code);
  if (!o || o.ownerId !== me) return NOT_FOUND();
  const rows = await prisma.opportunityApplication.findMany({
    where: { opportunityId: o.id, status: { not: "withdrawn" } },
    include: { applicant: { select: publicUserSelect } },
    orderBy: { createdAt: "asc" },
  });
  const contracts = await prisma.contract.findMany({ where: { applicationId: { in: rows.map((r) => r.id) } }, select: { applicationId: true, code: true, status: true } });
  const out = [];
  for (const a of rows) {
    const c = contracts.find((x) => x.applicationId === a.id);
    out.push(appView(a, { verifiedSkills: await verifiedSkills(a.applicantId), contract: c ? { code: c.code, status: c.status } : null }));
  }
  return ok({ applications: out });
}

async function answerApplication(me: string, id: string, body: unknown): Promise<Reply> {
  const p = parse(z.object({ status: z.enum(["shortlisted", "declined", "pending"]) }), body);
  if (!p.ok) return p.reply;
  const a = await prisma.opportunityApplication.findUnique({ where: { id }, include: { opportunity: true, applicant: { select: publicUserSelect } } });
  if (!a || a.opportunity.ownerId !== me) return fail("Application not found.", 404);
  if (a.status === "hired" || a.status === "withdrawn") return fail("This application can't change now.", 409);
  const u = await prisma.opportunityApplication.update({ where: { id }, data: { status: p.data.status }, include: { applicant: { select: publicUserSelect } } });
  if (p.data.status === "shortlisted") await tell(me, [a.applicantId], `shortlisted you for: ${a.opportunity.title}`, `[o:${a.opportunity.code}]`);
  if (p.data.status === "declined") await tell(me, [a.applicantId], `went with someone else for: ${a.opportunity.title}`, `[o:${a.opportunity.code}]`);
  return ok({ application: appView(u) });
}

async function applicationChat(me: string, id: string): Promise<Reply> {
  const a = await prisma.opportunityApplication.findUnique({ where: { id }, include: { opportunity: true } });
  if (!a || (a.applicantId !== me && a.opportunity.ownerId !== me)) return fail("Application not found.", 404);
  const chat = await dealChat(a.applicantId, a.opportunity.ownerId);
  if (!chat) return fail("You can't message this person.", 403);
  return ok({ conversationId: chat });
}

// ---------- matching ----------

async function matches(me: string, code: string): Promise<Reply> {
  const o = await loadListing(code);
  if (!o || o.ownerId !== me) return NOT_FOUND();
  if (o.kind === "service") return ok({ matches: [] });
  const profiles = await prisma.marketProfile.findMany({
    where: { openToWork: true, userId: { not: me } },
    include: { user: { select: publicUserSelect } },
    take: 500,
  });
  const applied = new Set((await prisma.opportunityApplication.findMany({ where: { opportunityId: o.id }, select: { applicantId: true } })).map((a) => a.applicantId));
  const blocks = await prisma.blockedUser.findMany({ where: { OR: [{ blockerId: me }, { blockedId: me }] }, select: { blockerId: true, blockedId: true } });
  const hidden = new Set(blocks.map((b) => (b.blockerId === me ? b.blockedId : b.blockerId)));
  const out = [];
  for (const p of profiles) {
    if (hidden.has(p.userId)) continue;
    const verified = await verifiedSkills(p.userId);
    const m = matchScore(o, { skills: p.skills, verified, embedding: p.embedding, headline: p.headline });
    if (m.score <= 0) continue;
    out.push({ user: serializeUserBrief(p.user), headline: p.headline, skills: p.skills, verifiedSkills: verified, score: Math.round(m.score * 100) / 100, why: m.why, applied: applied.has(p.userId) });
  }
  out.sort((a, b) => b.score - a.score);
  return ok({ matches: out.slice(0, 20), ai: Boolean(o.embedding) });
}

async function inviteToApply(me: string, code: string, body: unknown): Promise<Reply> {
  const p = parse(z.object({ username: z.string().trim().min(1).max(40) }), body);
  if (!p.ok) return p.reply;
  const o = await loadListing(code);
  if (!o || o.ownerId !== me) return NOT_FOUND();
  if (o.status !== "open") return fail("Open the listing first.", 409);
  const u = await prisma.user.findFirst({ where: { username: { equals: p.data.username, mode: "insensitive" } }, select: { id: true } });
  if (!u || u.id === me || (await blockedBetween(me, u.id))) return fail("No such account.", 404);
  const prof = await prisma.marketProfile.findUnique({ where: { userId: u.id } });
  if (!prof?.openToWork) return fail("This creator isn't open to opportunities.", 403);
  const recent = await prisma.notification.count({ where: { actorId: me, recipientId: u.id, type: "opportunity", createdAt: { gt: new Date(Date.now() - 86_400_000) } } });
  if (recent >= 3) return fail("You've already contacted this creator today.", 429);
  await tell(me, [u.id], `invited you to apply: ${o.title}`, `[o:${o.code}]`);
  return ok({ invited: true });
}

// ---------- profile ----------

async function getProfile(me: string): Promise<Reply> {
  const p = await prisma.marketProfile.findUnique({ where: { userId: me } });
  return ok({
    profile: { openToWork: p?.openToWork ?? false, headline: p?.headline ?? null, skills: p?.skills ?? [], rateNote: p?.rateNote ?? null },
    verifiedSkills: await verifiedSkills(me),
    commissionPct: commissionPct(),
  });
}

async function setProfile(me: string, body: unknown): Promise<Reply> {
  const p = parse(profileSchema, body);
  if (!p.ok) return p.reply;
  const d = p.data;
  const text = `${d.headline ?? ""} ${d.rateNote ?? ""}`;
  const signal = scamSignal(text);
  if (signal) return fail(`Your profile ${signal}. Keep contact and payments on FLIQ.`, 400);
  const prev = await prisma.marketProfile.findUnique({ where: { userId: me } });
  const next = {
    openToWork: d.openToWork ?? prev?.openToWork ?? false,
    headline: d.headline !== undefined ? d.headline : (prev?.headline ?? null),
    skills: d.skills !== undefined ? normSkills(d.skills) : (prev?.skills ?? []),
    rateNote: d.rateNote !== undefined ? d.rateNote : (prev?.rateNote ?? null),
  };
  const user = await prisma.user.findUnique({ where: { id: me }, select: { bio: true } });
  const embedding = next.openToWork ? await embedOne(profileText(next, user?.bio ?? null, await verifiedSkills(me))) : null;
  await prisma.marketProfile.upsert({
    where: { userId: me },
    create: { userId: me, ...next, embedding, embeddedAt: embedding ? new Date() : null },
    update: { ...next, ...(embedding ? { embedding, embeddedAt: new Date() } : next.openToWork ? {} : { embedding: null, embeddedAt: null }) },
  });
  return getProfile(me);
}

// ---------- contracts ----------

const contractInclude = {
  milestones: { orderBy: { position: "asc" } },
  disputes: { orderBy: { createdAt: "desc" } },
  history: { orderBy: { createdAt: "asc" } },
  opportunity: { select: { code: true, title: true, kind: true } },
} satisfies Prisma.ContractInclude;
type ContractRow = Prisma.ContractGetPayload<{ include: typeof contractInclude }>;

async function loadContract(code: string) {
  return prisma.contract.findUnique({ where: { code: code.toUpperCase() }, include: contractInclude });
}

function actionsFor(c: ContractRow, m: ContractRow["milestones"][number], me: string): string[] {
  const out: string[] = [];
  const live = c.status === "active" || c.status === "disputed";
  if (!live) return out;
  const client = me === c.clientId;
  const creator = me === c.creatorId;
  const disputed = c.disputes.some((d) => d.status === "open" && d.milestoneId === m.id);
  if (client && m.status === "pending") out.push("fund");
  if (creator && m.status === "funded") out.push("submit");
  if (client && (m.status === "submitted" || m.status === "funded")) out.push("approve");
  if (client && m.status === "submitted") out.push("changes");
  if (creator && (m.status === "funded" || m.status === "submitted")) out.push("refund");
  if ((client || creator) && (m.status === "funded" || m.status === "submitted") && !disputed) out.push("dispute");
  return out;
}

async function contractView(c: ContractRow, me: string) {
  const users = await prisma.user.findMany({ where: { id: { in: [c.clientId, c.creatorId] } }, select: publicUserSelect });
  const brief = (id: string) => {
    const u = users.find((x) => x.id === id);
    return u ? serializeUserBrief(u) : null;
  };
  const role = me === c.clientId ? "client" : me === c.creatorId ? "creator" : "team";
  const total = c.milestones.reduce((s, m) => s + m.coins, 0);
  return {
    code: c.code,
    title: c.title,
    terms: c.terms,
    status: c.status,
    commissionPct: c.commissionPct,
    totalCoins: total,
    creatorGets: split(total, c.commissionPct).diamonds,
    client: brief(c.clientId),
    creator: brief(c.creatorId),
    proposedBy: c.proposedById === c.clientId ? "client" : "creator",
    me: role,
    canAnswerOffer: c.status === "offered" && me !== c.proposedById && role !== "team",
    conversationId: role === "team" ? null : c.conversationId,
    listing: c.opportunity,
    acceptedAt: c.acceptedAt,
    completedAt: c.completedAt,
    createdAt: c.createdAt,
    milestones: c.milestones.map((m) => ({
      id: m.id,
      position: m.position,
      title: m.title,
      description: m.description,
      coins: m.coins,
      creatorGets: split(m.coins, c.commissionPct).diamonds,
      dueAt: m.dueAt,
      status: m.status,
      submissionNote: m.submissionNote,
      submissionLink: m.submissionLink,
      changesNote: m.changesNote,
      autoReleaseAt: m.autoReleaseAt,
      paidDiamonds: m.paidDiamonds,
      commissionCoins: m.commissionCoins,
      refundedCoins: m.refundedCoins,
      actions: role === "team" ? [] : actionsFor(c, m, me),
    })),
    disputes: c.disputes.map((d) => ({
      id: d.id,
      milestoneId: d.milestoneId,
      openedBy: d.openedById === c.clientId ? "client" : "creator",
      reason: d.reason,
      details: d.details,
      status: d.status,
      resolution: d.resolution,
      creatorPct: d.creatorPct,
      note: d.note,
      createdAt: d.createdAt,
      resolvedAt: d.resolvedAt,
    })),
    history: c.history.map((h) => ({
      kind: h.kind,
      by: h.actorId === c.clientId ? "client" : h.actorId === c.creatorId ? "creator" : h.actorId ? "team" : "fliq",
      detail: h.detail,
      at: h.createdAt,
    })),
  };
}

async function proposeContract(me: string, body: unknown): Promise<Reply> {
  const p = parse(contractSchema, body);
  if (!p.ok) return p.reply;
  const d = p.data;
  const a = await prisma.opportunityApplication.findUnique({ where: { id: d.applicationId }, include: { opportunity: true } });
  if (!a || (a.applicantId !== me && a.opportunity.ownerId !== me)) return fail("Application not found.", 404);
  if (a.status === "withdrawn" || a.status === "declined") return fail("This application is closed.", 409);
  if (await blockedBetween(a.applicantId, a.opportunity.ownerId)) return fail("You can't make a deal with this person.", 403);
  const existing = await prisma.contract.findUnique({ where: { applicationId: a.id } });
  if (existing && !["declined", "cancelled"].includes(existing.status)) return fail("There's already a contract for this application.", 409);
  const service = a.opportunity.kind === "service";
  const clientId = service ? a.applicantId : a.opportunity.ownerId;
  const creatorId = service ? a.opportunity.ownerId : a.applicantId;
  const signal = scamSignal(`${d.title}\n${d.terms}\n${d.milestones.map((m) => `${m.title} ${m.description ?? ""}`).join("\n")}`);
  const conversationId = await dealChat(clientId, creatorId);
  if (existing) await prisma.contract.update({ where: { id: existing.id }, data: { applicationId: null } });
  const c = await prisma.contract.create({
    data: {
      code: newCode("K"),
      opportunityId: a.opportunityId,
      applicationId: a.id,
      clientId,
      creatorId,
      proposedById: me,
      title: d.title,
      terms: d.terms,
      commissionPct: commissionPct(),
      conversationId,
      milestones: {
        create: d.milestones.map((m, i) => ({ position: i, title: m.title, description: m.description ?? null, coins: m.coins, dueAt: m.dueAt ? new Date(m.dueAt) : null })),
      },
    },
  });
  await log(c.id, me, "offered", { milestones: d.milestones.length, coins: d.milestones.reduce((s, m) => s + m.coins, 0) });
  if (signal) await flag("contract", c.id, "scam_pattern", `Contract ${signal}.`, null);
  const other = me === clientId ? creatorId : clientId;
  await tell(me, [other], `sent you a contract: ${d.title}`, `[k:${c.code}]`);
  const full = await loadContract(c.code);
  return ok({ contract: await contractView(full!, me) }, 201);
}

async function contractAction(me: string, code: string, action: string): Promise<Reply> {
  const c = await loadContract(code);
  if (!c || (c.clientId !== me && c.creatorId !== me)) return NO_CONTRACT();
  const other = me === c.clientId ? c.creatorId : c.clientId;
  const tag = `[k:${c.code}]`;
  if (action === "accept" || action === "decline") {
    if (c.status !== "offered") return fail("This offer was already answered.", 409);
    if (c.proposedById === me) return fail("Wait for the other person to answer.", 409);
    if (action === "accept") {
      await prisma.contract.update({ where: { id: c.id }, data: { status: "active", acceptedAt: new Date() } });
      if (c.applicationId) await prisma.opportunityApplication.update({ where: { id: c.applicationId }, data: { status: "hired" } });
      await log(c.id, me, "accepted");
      await tell(me, [other], `accepted the contract: ${c.title}`, tag);
    } else {
      await prisma.contract.update({ where: { id: c.id }, data: { status: "declined" } });
      await log(c.id, me, "declined");
      await tell(me, [other], `declined the contract: ${c.title}`, tag);
    }
  } else if (action === "cancel") {
    if (c.status === "offered") {
      if (c.proposedById !== me) return fail("Decline the offer instead.", 409);
    } else if (c.status === "active" || c.status === "disputed") {
      if (c.milestones.some((m) => ["funded", "submitted", "disputed"].includes(m.status))) {
        return fail("Coins are held for a milestone. Approve it, refund it, or open a dispute first.", 409);
      }
    } else {
      return fail("This contract is already closed.", 409);
    }
    await prisma.contract.update({ where: { id: c.id }, data: { status: "cancelled", cancelledAt: new Date() } });
    await log(c.id, me, "cancelled");
    await tell(me, [other], `cancelled the contract: ${c.title}`, tag);
  } else {
    return fail("Unknown action.", 400);
  }
  const full = await loadContract(c.code);
  return ok({ contract: await contractView(full!, me) });
}

async function milestoneAction(me: string, code: string, id: string, action: string, body: unknown): Promise<Reply> {
  const c = await loadContract(code);
  if (!c || (c.clientId !== me && c.creatorId !== me)) return NO_CONTRACT();
  const m = c.milestones.find((x) => x.id === id);
  if (!m) return fail("Milestone not found.", 404);
  if (!actionsFor(c, m, me).includes(action)) return fail("You can't do that on this milestone right now.", 409);
  const other = me === c.clientId ? c.creatorId : c.clientId;
  const tag = `[k:${c.code}]`;
  switch (action) {
    case "fund": {
      try {
        await fundMilestone(m.id, me);
      } catch (err) {
        if (err instanceof InsufficientFundsError) return fail(`You need ${m.coins} coins to fund this milestone.`, 402);
        if (err instanceof Error && err.message === "NOT_PENDING") return fail("This milestone is already funded.", 409);
        throw err;
      }
      await log(c.id, me, "milestone_funded", { milestone: m.title, coins: m.coins });
      await tell(me, [other], `funded "${m.title}". The coins are held by FLIQ until you deliver.`, tag);
      break;
    }
    case "submit": {
      const p = parse(z.object({ note: z.string().trim().min(1).max(2000), link: z.string().trim().url().max(500).nullable().optional() }), body);
      if (!p.ok) return p.reply;
      const at = new Date(Date.now() + AUTO_RELEASE_DAYS * 86_400_000);
      await prisma.contractMilestone.update({
        where: { id: m.id },
        data: { status: "submitted", submittedAt: new Date(), submissionNote: p.data.note, submissionLink: p.data.link ?? null, autoReleaseAt: at, changesNote: null },
      });
      await log(c.id, me, "milestone_submitted", { milestone: m.title });
      await tell(me, [other], `delivered "${m.title}". Approve it within ${AUTO_RELEASE_DAYS} days, or it's paid automatically.`, tag);
      break;
    }
    case "approve": {
      const r = await settleMilestone(m.id, 100, me);
      await tell(me, [other], `approved "${m.title}". ${r.diamonds} diamonds were paid to you.`, tag);
      break;
    }
    case "changes": {
      const p = parse(z.object({ note: z.string().trim().min(1).max(2000) }), body);
      if (!p.ok) return p.reply;
      await prisma.contractMilestone.update({ where: { id: m.id }, data: { status: "funded", changesNote: p.data.note, autoReleaseAt: null } });
      await log(c.id, me, "changes_requested", { milestone: m.title });
      await tell(me, [other], `asked for changes on "${m.title}".`, tag);
      break;
    }
    case "refund": {
      await settleMilestone(m.id, 0, me);
      await tell(me, [other], `refunded "${m.title}". ${m.coins} coins are back in your wallet.`, tag);
      break;
    }
    case "dispute": {
      const p = parse(z.object({ reason: z.enum(["not_delivered", "not_as_agreed", "late", "unresponsive", "other"]), details: z.string().trim().min(10).max(2000) }), body);
      if (!p.ok) return p.reply;
      await prisma.$transaction([
        prisma.contractMilestone.update({ where: { id: m.id }, data: { status: "disputed", autoReleaseAt: null } }),
        prisma.contract.update({ where: { id: c.id }, data: { status: "disputed" } }),
        prisma.contractDispute.create({ data: { contractId: c.id, milestoneId: m.id, openedById: me, reason: p.data.reason, details: p.data.details } }),
      ]);
      await log(c.id, me, "dispute_opened", { milestone: m.title, reason: p.data.reason });
      await tell(me, [other], `opened a dispute on "${m.title}". The FLIQ team will look at it; the coins stay held.`, tag);
      break;
    }
  }
  const full = await loadContract(c.code);
  return ok({ contract: await contractView(full!, me) });
}

async function deals(me: string): Promise<Reply> {
  const rows = await prisma.contract.findMany({
    where: { OR: [{ clientId: me }, { creatorId: me }] },
    include: { milestones: true },
    orderBy: { updatedAt: "desc" },
    take: 100,
  });
  const ids = [...new Set(rows.flatMap((c) => [c.clientId, c.creatorId]))];
  const users = await prisma.user.findMany({ where: { id: { in: ids } }, select: publicUserSelect });
  const brief = (id: string) => {
    const u = users.find((x) => x.id === id);
    return u ? serializeUserBrief(u) : null;
  };
  const held = ["funded", "submitted", "disputed"];
  const sum = { earnedDiamonds: 0, commissionPaid: 0, heldForMe: 0, spentCoins: 0, heldFromMe: 0, refundedToMe: 0 };
  for (const c of rows) {
    for (const m of c.milestones) {
      if (c.creatorId === me) {
        sum.earnedDiamonds += m.paidDiamonds;
        sum.commissionPaid += m.commissionCoins;
        if (held.includes(m.status)) sum.heldForMe += m.coins;
      }
      if (c.clientId === me) {
        if (["released", "refunded", "split"].includes(m.status)) sum.spentCoins += m.coins - m.refundedCoins;
        if (held.includes(m.status)) sum.heldFromMe += m.coins;
        sum.refundedToMe += m.refundedCoins;
      }
    }
  }
  return ok({
    contracts: rows.map((c) => ({
      code: c.code,
      title: c.title,
      status: c.status,
      me: c.clientId === me ? "client" : "creator",
      other: brief(c.clientId === me ? c.creatorId : c.clientId),
      totalCoins: c.milestones.reduce((s, m) => s + m.coins, 0),
      milestones: c.milestones.length,
      done: c.milestones.filter((m) => ["released", "refunded", "split"].includes(m.status)).length,
      waitingOnMe: c.milestones.some((m) => actionsFor({ ...c, disputes: [], history: [], opportunity: null }, m, me).some((a) => a !== "dispute" && a !== "refund")) ||
        (c.status === "offered" && c.proposedById !== me),
      updatedAt: c.updatedAt,
    })),
    summary: sum,
    commissionPct: commissionPct(),
  });
}

// ---------- reports ----------

async function report(me: string, body: unknown): Promise<Reply> {
  const p = parse(reportSchema, body);
  if (!p.ok) return p.reply;
  const d = p.data;
  let targetId: string | null = null;
  if (d.targetType === "opportunity") {
    const o = await prisma.opportunity.findUnique({ where: { code: d.target.toUpperCase() } });
    if (!o || o.ownerId === me) return NOT_FOUND();
    targetId = o.id;
  } else if (d.targetType === "user") {
    const u = await prisma.user.findFirst({ where: { username: { equals: d.target, mode: "insensitive" } }, select: { id: true } });
    targetId = u && u.id !== me ? u.id : null;
  } else if (d.targetType === "contract") {
    const c = await prisma.contract.findUnique({ where: { code: d.target.toUpperCase() } });
    targetId = c && (c.clientId === me || c.creatorId === me) ? c.id : null;
  } else {
    const a = await prisma.opportunityApplication.findUnique({ where: { id: d.target }, include: { opportunity: true } });
    targetId = a && a.opportunity.ownerId === me ? a.id : null;
  }
  if (!targetId) return fail("Not found.", 404);
  const dup = await prisma.marketFlag.findFirst({ where: { targetType: d.targetType, targetId, reporterId: me } });
  if (dup) return ok({ reported: true });
  await flag(d.targetType, targetId, d.reason, d.details ?? null, me);
  if (d.targetType === "opportunity") {
    const n = await prisma.marketFlag.count({ where: { targetType: "opportunity", targetId, source: "user", status: "open" } });
    if (n >= REPORTS_LIMIT) {
      await prisma.opportunity.updateMany({
        where: { id: targetId, status: { in: ["open", "paused"] } },
        data: { status: "held", holdReason: "Several people reported this listing. The FLIQ team is checking it." },
      });
    }
  }
  return ok({ reported: true });
}

// ---------- FLIQ team ----------

async function admin(): Promise<Reply> {
  const [held, flags, disputes] = await Promise.all([
    prisma.opportunity.findMany({ where: { status: "held" }, include: listingInclude, orderBy: { updatedAt: "asc" }, take: 100 }),
    prisma.marketFlag.findMany({ where: { status: "open" }, orderBy: { createdAt: "asc" }, take: 200 }),
    prisma.contractDispute.findMany({ where: { status: "open" }, include: { contract: { include: { milestones: true } } }, orderBy: { createdAt: "asc" }, take: 100 }),
  ]);
  return ok({
    held: held.map((o) => ({ ...card(o, o.ownerId), holdReason: o.holdReason })),
    flags,
    disputes: disputes.map((d) => {
      const m = d.contract.milestones.find((x) => x.id === d.milestoneId);
      return {
        id: d.id,
        contractCode: d.contract.code,
        contractTitle: d.contract.title,
        clientId: d.contract.clientId,
        creatorId: d.contract.creatorId,
        openedBy: d.openedById === d.contract.clientId ? "client" : "creator",
        reason: d.reason,
        details: d.details,
        milestone: m ? { id: m.id, title: m.title, coins: m.coins, submissionNote: m.submissionNote, submissionLink: m.submissionLink } : null,
        createdAt: d.createdAt,
      };
    }),
  });
}

async function resolveDispute(adminId: string, id: string, body: unknown): Promise<Reply> {
  const p = parse(z.object({ resolution: z.enum(["release", "refund", "split"]), creatorPct: z.number().int().min(1).max(99).optional(), note: z.string().trim().min(1).max(1000) }), body);
  if (!p.ok) return p.reply;
  const d = await prisma.contractDispute.findUnique({ where: { id }, include: { contract: true } });
  if (!d || d.status !== "open") return fail("Dispute not found or already resolved.", 404);
  if (p.data.resolution === "split" && !p.data.creatorPct) return fail("creatorPct: required for a split", 400);
  const share = p.data.resolution === "release" ? 100 : p.data.resolution === "refund" ? 0 : p.data.creatorPct!;
  if (d.milestoneId) await settleMilestone(d.milestoneId, share, adminId);
  await prisma.contractDispute.update({
    where: { id },
    data: { status: "resolved", resolution: p.data.resolution, creatorPct: share, note: p.data.note, resolvedById: adminId, resolvedAt: new Date() },
  });
  await log(d.contractId, adminId, "dispute_resolved", { resolution: p.data.resolution, creatorPct: share, note: p.data.note });
  await finishIfDone(d.contractId);
  await tell(null, [d.contract.clientId, d.contract.creatorId], `The FLIQ team resolved the dispute on "${d.contract.title}": ${p.data.note}`, `[k:${d.contract.code}]`);

  // Someone who keeps losing disputes can't keep posting paid work.
  const loser = share === 0 ? d.contract.creatorId : share === 100 ? d.contract.clientId : null;
  if (loser) {
    const lost = await prisma.contractDispute.count({
      where: {
        status: "resolved",
        OR: [
          { resolution: "refund", contract: { creatorId: loser } },
          { resolution: "release", contract: { clientId: loser } },
        ],
      },
    });
    if (lost >= LOST_DISPUTES_LIMIT) {
      await prisma.opportunity.updateMany({
        where: { ownerId: loser, status: { in: ["open", "paused"] } },
        data: { status: "held", holdReason: "Your listings are paused while the FLIQ team reviews your recent disputes." },
      });
      await flag("user", loser, "lost_disputes", `${lost} disputes lost`, null);
    }
  }
  return ok({ resolved: true });
}

async function moderateListing(code: string, body: unknown): Promise<Reply> {
  const p = parse(z.object({ action: z.enum(["approve", "remove"]) }), body);
  if (!p.ok) return p.reply;
  const o = await prisma.opportunity.findUnique({ where: { code: code.toUpperCase() } });
  if (!o) return NOT_FOUND();
  const approve = p.data.action === "approve";
  await prisma.opportunity.update({ where: { id: o.id }, data: { status: approve ? "open" : "removed", holdReason: approve ? null : o.holdReason } });
  await prisma.marketFlag.updateMany({ where: { targetType: "opportunity", targetId: o.id, status: "open" }, data: { status: approve ? "cleared" : "actioned" } });
  await tell(null, [o.ownerId], approve ? `Your listing is live: ${o.title}` : `Your listing was removed by the FLIQ team: ${o.title}`, `[o:${o.code}]`);
  return ok({ status: approve ? "open" : "removed" });
}

// ---------- router ----------

export async function opportunity(method: string, path: string[], viewer: Viewer, body: unknown, query: Query = {}): Promise<Reply> {
  const me = viewer?.id ?? null;
  const [a, b, c, d, e] = path;

  if (!a) {
    if (method === "GET") return listListings(viewer, query);
    if (method === "POST") return me ? createListing(me, body) : SIGN_IN();
    return fail("Method not allowed.", 405);
  }
  if (a === "on" && b === "user" && c && method === "GET") {
    const owner = await prisma.user.findFirst({ where: { username: { equals: c, mode: "insensitive" } }, select: { id: true } });
    if (!owner || (me && (await blockedBetween(me, owner.id)))) return ok({ listings: [] });
    const rows = await prisma.opportunity.findMany({ where: { ownerId: owner.id, status: "open" }, include: listingInclude, orderBy: { createdAt: "desc" }, take: 6 });
    return ok({ listings: rows.map((o) => card(o, me)) });
  }
  if (!me) {
    const reserved = ["profile", "deals", "admin", "report", "applications", "contracts", "on"];
    return method === "GET" && !b && !reserved.includes(a) ? viewListing(null, a) : SIGN_IN();
  }

  if (a === "admin") {
    if (!viewer?.isAdmin) return fail("FLIQ team only.", 403);
    if (!b && method === "GET") return admin();
    if (b === "disputes" && c && method === "POST") return resolveDispute(me, c, body);
    if (b === "listings" && c && method === "POST") return moderateListing(c, body);
    if (b === "flags" && c && method === "POST") {
      const p = parse(z.object({ status: z.enum(["cleared", "actioned"]) }), body);
      if (!p.ok) return p.reply;
      await prisma.marketFlag.updateMany({ where: { id: c }, data: { status: p.data.status } });
      return ok({ status: p.data.status });
    }
    return fail("Not found.", 404);
  }
  if (a === "profile") {
    if (method === "GET") return getProfile(me);
    if (method === "PATCH") return setProfile(me, body);
    return fail("Method not allowed.", 405);
  }
  if (a === "deals" && method === "GET") return deals(me);
  if (a === "report" && method === "POST") return report(me, body);
  if (a === "applications" && b) {
    if (!c && method === "PATCH") return answerApplication(me, b, body);
    if (c === "chat" && method === "POST") return applicationChat(me, b);
    return fail("Not found.", 404);
  }
  if (a === "contracts") {
    if (!b && method === "POST") return proposeContract(me, body);
    if (b && !c && method === "GET") {
      const k = await loadContract(b);
      if (!k || (k.clientId !== me && k.creatorId !== me && !viewer?.isAdmin)) return NO_CONTRACT();
      return ok({ contract: await contractView(k, me) });
    }
    if (b && c && !d && method === "POST") return contractAction(me, b, c);
    if (b && c === "milestones" && d && e && method === "POST") return milestoneAction(me, b, d, e, body);
    return fail("Not found.", 404);
  }

  // /opportunity/:code/...
  if (!b) {
    if (method === "GET") return viewListing(viewer, a);
    if (method === "PATCH") return editListing(me, a, body);
    return fail("Method not allowed.", 405);
  }
  if (b === "apply") {
    if (method === "POST") return apply(me, a, body);
    if (method === "DELETE") return withdraw(me, a);
  }
  if (b === "applications" && method === "GET") return applicationsOf(me, a);
  if (b === "matches" && method === "GET") return matches(me, a);
  if (b === "invite" && method === "POST") return inviteToApply(me, a, body);
  return fail("Not found.", 404);
}

export function opportunityRateLimit(method: string, path: string[], userId: string) {
  const [a, b] = path;
  if (method === "POST" && a === "report") return { bucket: `opp-report:${userId}`, limit: 20, windowMs: 3_600_000 };
  if (method === "POST" && b === "invite") return { bucket: `opp-invite:${userId}`, limit: 30, windowMs: 3_600_000 };
  if (method !== "GET") return { bucket: `opp-write:${userId}`, limit: 60, windowMs: 60_000 };
  return null;
}

