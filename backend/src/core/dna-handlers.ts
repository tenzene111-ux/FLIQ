import { z } from "zod";
import { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { type Reply, fail, ok } from "./route-reply.js";
import { publicUserSelect, serializeUserBrief } from "./serialize.js";
import { getOrCreateWallet } from "./wallet.js";
import { moveAll, InsufficientFundsError, type Move } from "./ledger.js";
import { coinsToDiamonds } from "./money-rules.js";
import {
  APP_URL,
  CREDIT_ROLES,
  DNA_VIDEO_SELECT,
  MAX_ATTRIBUTIONS,
  MAX_CONTRIBUTORS,
  MAX_ORIGINAL_SHARE,
  OWNER_MIN_SHARE,
  REMIX_KINDS,
  REMIX_POLICIES,
  type DnaVideo,
  ensureHistory,
  familyTree,
  historyOf,
  logLineage,
  notifyDna,
  originOf,
  promisedShare,
  rightsOf,
  shareSplit,
  splitDiamonds,
  verifyHistory,
  visibleVideo,
} from "./dna.js";

// FLIQ DNA request handlers, shared by the website's routes and the AWS
// API's DNA controller, so both answer alike. Rate limits stay with each
// server. Paths are the parts after /api/videos/:id/dna, /api/dna or
// /api/admin/dna.

export type Viewer = { id: string; isAdmin: boolean } | null;
const brief = serializeUserBrief;
const NOT_FOUND = () => fail("Video not found", 404);
const SIGN_IN = () => fail("Not authenticated", 401);

const rightsSchema = z.object({
  remixPolicy: z.enum(REMIX_POLICIES).optional(),
  requireCredit: z.boolean().optional(),
  remixSharePct: z.number().int().min(0).max(MAX_ORIGINAL_SHARE).optional(),
  allowDuet: z.boolean().optional(),
  allowStitch: z.boolean().optional(),
  allowSoundReuse: z.boolean().optional(),
  allowDownload: z.boolean().optional(),
  allowReuse: z.boolean().optional(),
});
const inviteSchema = z.object({
  username: z.string().trim().min(1).max(40),
  role: z.enum(CREDIT_ROLES),
  sharePct: z.number().int().min(0).max(100 - OWNER_MIN_SHARE).default(0),
});
const changeSchema = z.object({
  role: z.enum(CREDIT_ROLES).optional(),
  sharePct: z.number().int().min(0).max(100 - OWNER_MIN_SHARE).optional(),
});
const answerSchema = z.object({ accept: z.boolean() });
const linkSchema = z.object({
  label: z.string().trim().min(1).max(80),
  url: z.string().trim().url().max(500).refine((u) => /^https?:\/\//i.test(u), "Only web links"),
});
const askSchema = z.object({ kind: z.enum(REMIX_KINDS), note: z.string().trim().max(300).optional() });
const decideSchema = z.object({ approve: z.boolean(), sharePct: z.number().int().min(0).max(MAX_ORIGINAL_SHARE).optional() });
const claimSchema = z
  .object({
    description: z.string().trim().min(20).max(2000),
    originalVideoId: z.string().min(1).max(40).optional(),
    originalUrl: z.string().trim().url().max(500).optional(),
    confirm: z.literal(true),
  })
  .refine((c) => c.originalVideoId || c.originalUrl, "Say where the original is");
const counterSchema = z.object({ text: z.string().trim().min(10).max(2000) });
const resolveSchema = z.object({ decision: z.enum(["upheld", "rejected"]), note: z.string().trim().max(1000).optional() });
const giftSchema = z.object({
  giftId: z.string().min(1),
  quantity: z.number().int().min(1).max(99).default(1),
  requestId: z.string().min(8).max(64).optional(),
});

function serializeClaim(c: Prisma.CopyrightClaimGetPayload<{ include: { claimant: { select: typeof publicUserSelect }; video: { select: { id: true; caption: true; thumbnailUrl: true; status: true; user: { select: typeof publicUserSelect } } } } }>) {
  return {
    id: c.id,
    status: c.status,
    description: c.description,
    originalVideoId: c.originalVideoId,
    originalUrl: c.originalUrl,
    counterText: c.counterText,
    counteredAt: c.counteredAt?.toISOString() ?? null,
    resolution: c.resolution,
    resolvedAt: c.resolvedAt?.toISOString() ?? null,
    createdAt: c.createdAt.toISOString(),
    claimant: brief(c.claimant),
    video: { id: c.video.id, caption: c.video.caption.slice(0, 80), thumbnailUrl: c.video.thumbnailUrl, status: c.video.status, user: brief(c.video.user) },
  };
}
const CLAIM_INCLUDE = {
  claimant: { select: publicUserSelect },
  video: { select: { id: true, caption: true, thumbnailUrl: true, status: true, user: { select: publicUserSelect } } },
} as const;

function serializeRequest(r: Prisma.RemixRequestGetPayload<{ include: { requester: { select: typeof publicUserSelect }; source: { select: { id: true; caption: true; thumbnailUrl: true; user: { select: typeof publicUserSelect } } } } }>) {
  return {
    id: r.id,
    kind: r.kind,
    note: r.note,
    status: r.status,
    sharePct: r.sharePct,
    usedVideoId: r.usedVideoId,
    decidedAt: r.decidedAt?.toISOString() ?? null,
    createdAt: r.createdAt.toISOString(),
    requester: brief(r.requester),
    source: { id: r.source.id, caption: r.source.caption.slice(0, 80), thumbnailUrl: r.source.thumbnailUrl, user: brief(r.source.user) },
  };
}
const REQUEST_INCLUDE = {
  requester: { select: publicUserSelect },
  source: { select: { id: true, caption: true, thumbnailUrl: true, user: { select: publicUserSelect } } },
} as const;

// ---------------------------------------------------------------------------
// /api/videos/:id/dna
// ---------------------------------------------------------------------------

export async function videoDna(method: string, videoId: string, path: string[], viewer: Viewer, body: unknown): Promise<Reply> {
  const [a, b, c] = path;
  if (method === "GET" && !a) return overview(videoId, viewer);
  if (method === "GET" && a === "verify" && !b) {
    const v = await visibleVideo(videoId, viewer?.id ?? null);
    if (!v) return NOT_FOUND();
    await ensureHistory(v);
    return ok({ verify: await verifyHistory(v.id) });
  }
  if (method === "GET" && a === "earnings" && !b) return earnings(videoId, viewer);
  if (!viewer) return SIGN_IN();
  if (method === "PUT" && a === "rights" && !b) return setRights(videoId, viewer.id, body);
  if (a === "contributors") {
    if (method === "POST" && !b) return invite(videoId, viewer.id, body);
    if (method === "PATCH" && b && !c) return changeCredit(videoId, viewer.id, b, body);
    if (method === "DELETE" && b && !c) return removeCredit(videoId, viewer.id, b);
    if (method === "POST" && b && c === "answer") return answerCredit(videoId, viewer.id, b, body);
  }
  if (a === "attributions") {
    if (method === "POST" && !b) return addLink(videoId, viewer.id, body);
    if (method === "DELETE" && b && !c) return removeLink(videoId, viewer.id, b);
  }
  if (method === "POST" && a === "remix-requests" && !b) return askToRemix(videoId, viewer.id, body);
  if (method === "POST" && a === "claims" && !b) return openClaim(videoId, viewer.id, body);
  if (method === "POST" && a === "gift" && !b) return giftVideo(videoId, viewer.id, body);
  return fail("Not found", 404);
}

async function ownVideo(videoId: string, userId: string): Promise<DnaVideo | null> {
  const v = await prisma.video.findUnique({ where: { id: videoId }, select: DNA_VIDEO_SELECT });
  return v && v.userId === userId && v.status !== "removed" ? v : null;
}

async function overview(videoId: string, viewer: Viewer): Promise<Reply> {
  const viewerId = viewer?.id ?? null;
  const v = await visibleVideo(videoId, viewerId);
  if (!v) return NOT_FOUND();
  await ensureHistory(v);
  const isOwner = viewerId === v.userId;
  const [rights, tree, history, verify, contributors, attributions, split, sound] = await Promise.all([
    rightsOf(v.id),
    familyTree(v.id, viewerId),
    historyOf(v.id),
    verifyHistory(v.id),
    prisma.videoContributor.findMany({ where: { videoId: v.id }, include: { user: { select: publicUserSelect } }, orderBy: { createdAt: "asc" } }),
    prisma.videoAttribution.findMany({ where: { videoId: v.id }, orderBy: { createdAt: "asc" } }),
    shareSplit(v.id),
    v.soundId
      ? prisma.sound.findUnique({ where: { id: v.soundId }, select: { id: true, title: true, artist: true, isOriginal: true, owner: { select: publicUserSelect } } })
      : null,
  ]);
  const origin = originOf(v);
  const parentNode = tree?.nodes.find((n) => n.id === origin.parentId) ?? null;
  const rootNode = tree?.nodes.find((n) => n.id === tree.rootId) ?? null;
  const inSplit = !!viewerId && split.some((p) => p.userId === viewerId);
  const credits = contributors
    .filter((c) => c.status === "accepted" || isOwner || c.userId === viewerId)
    .map((c) => ({
      user: brief(c.user),
      role: c.role,
      status: c.status,
      sharePct: isOwner || inSplit || c.userId === viewerId ? c.sharePct : null,
      respondedAt: c.respondedAt?.toISOString() ?? null,
    }));

  // What the viewer may do with this video.
  const myRequests = viewerId && !isOwner
    ? await prisma.remixRequest.findMany({ where: { sourceVideoId: v.id, requesterId: viewerId }, orderBy: { createdAt: "desc" }, take: 10 })
    : [];
  const remixOptions = REMIX_KINDS.map((kind) => {
    const switchOn = kind === "duet" ? v.allowDuet : kind === "stitch" ? v.allowStitch : v.allowReuse;
    let state: "yes" | "ask" | "asked" | "approved" | "declined" | "no" = "yes";
    if (!isOwner) {
      if (!switchOn || rights.remixPolicy === "off" || v.postType !== "video") state = "no";
      else if (rights.remixPolicy === "approval") {
        const mine = myRequests.find((r) => r.kind === kind && ["pending", "approved", "declined"].includes(r.status));
        state = mine?.status === "pending" ? "asked" : mine?.status === "approved" ? "approved" : mine?.status === "declined" ? "declined" : "ask";
      }
    }
    return { kind, state };
  });

  const [incoming, claims] = await Promise.all([
    isOwner
      ? prisma.remixRequest.findMany({ where: { sourceVideoId: v.id, status: "pending" }, include: REQUEST_INCLUDE, orderBy: { createdAt: "asc" } })
      : [],
    viewerId
      ? prisma.copyrightClaim.findMany({
          where: isOwner ? { videoId: v.id } : { videoId: v.id, claimantId: viewerId },
          include: CLAIM_INCLUDE,
          orderBy: { createdAt: "desc" },
          take: 20,
        })
      : [],
  ]);

  const handle = (u: { username: string } | null | undefined) => (u ? `@${u.username}` : "a removed video");
  const link = `${APP_URL()}/video/${v.id}`;
  const creditText = [
    `"${v.caption.slice(0, 60) || "Video"}" by @${v.user.username}`,
    origin.parentId ? `${origin.kind} of ${handle(parentNode?.user)}` : null,
    rootNode && rootNode.id !== v.id && rootNode.id !== origin.parentId ? `original by ${handle(rootNode.user)}` : null,
    credits.filter((c) => c.status === "accepted").length
      ? `with ${credits.filter((c) => c.status === "accepted").map((c) => `@${c.user.username}`).join(", ")}`
      : null,
  ].filter(Boolean).join(", ") + ` on FLIQ: ${link}`;

  return ok({
    dna: {
      video: { id: v.id, caption: v.caption, thumbnailUrl: v.thumbnailUrl, status: v.status, createdAt: v.createdAt.toISOString(), user: brief(v.user) },
      isOwner,
      origin: { kind: origin.kind, parent: parentNode, root: rootNode && rootNode.id !== v.id ? rootNode : null },
      sound: sound ? { id: sound.id, title: sound.title, artist: sound.artist, isOriginal: sound.isOriginal, owner: sound.owner ? brief(sound.owner) : null } : null,
      rights: {
        ...rights,
        allowDuet: v.allowDuet,
        allowStitch: v.allowStitch,
        allowSoundReuse: v.allowSoundReuse,
        allowDownload: v.allowDownload,
        allowReuse: v.allowReuse,
      },
      remix: remixOptions,
      myRequests: myRequests.map((r) => ({ id: r.id, kind: r.kind, status: r.status, sharePct: r.sharePct })),
      incomingRequests: incoming.map(serializeRequest),
      credits,
      split: isOwner || inSplit
        ? await Promise.all(
            split.map(async (p) => ({
              user: brief((await prisma.user.findUnique({ where: { id: p.userId }, select: publicUserSelect }))!),
              reason: p.reason,
              pct: p.pct,
            })),
          )
        : null,
      attributions: attributions.map((x) => ({ id: x.id, label: x.label, url: x.url, createdAt: x.createdAt.toISOString() })),
      claims: claims.map(serializeClaim),
      tree,
      history,
      verify,
      link,
      creditText,
    },
  });
}

async function earnings(videoId: string, viewer: Viewer): Promise<Reply> {
  if (!viewer) return SIGN_IN();
  const v = await prisma.video.findUnique({ where: { id: videoId }, select: { id: true, userId: true } });
  if (!v) return NOT_FOUND();
  const rows = await prisma.revenueShare.groupBy({ by: ["userId", "reason"], where: { videoId: v.id }, _sum: { diamonds: true }, _count: true });
  const isOwner = v.userId === viewer.id;
  if (!isOwner && !rows.some((r) => r.userId === viewer.id)) return fail("Only the people sharing this video's gifts can see this.", 403);
  const users = await prisma.user.findMany({ where: { id: { in: rows.map((r) => r.userId) } }, select: publicUserSelect });
  const byId = new Map(users.map((u) => [u.id, brief(u)]));
  const gifts = await prisma.giftTransaction.aggregate({ where: { videoId: v.id }, _sum: { coinAmount: true, diamondAmount: true }, _count: true });
  return ok({
    earnings: {
      gifts: gifts._count,
      coins: gifts._sum.coinAmount ?? 0,
      diamonds: gifts._sum.diamondAmount ?? 0,
      people: rows
        .filter((r) => isOwner || r.userId === viewer.id)
        .map((r) => ({ user: byId.get(r.userId) ?? null, reason: r.reason, diamonds: r._sum.diamonds ?? 0, gifts: r._count })),
    },
  });
}

async function setRights(videoId: string, userId: string, body: unknown): Promise<Reply> {
  const v = await ownVideo(videoId, userId);
  if (!v) return NOT_FOUND();
  const parsed = rightsSchema.safeParse(body);
  if (!parsed.success) return fail("Those settings don't look right.", 422);
  const before = { ...(await rightsOf(v.id)), allowDuet: v.allowDuet, allowStitch: v.allowStitch, allowSoundReuse: v.allowSoundReuse, allowDownload: v.allowDownload, allowReuse: v.allowReuse };
  const changes: Record<string, { from: unknown; to: unknown }> = {};
  for (const [k, val] of Object.entries(parsed.data)) {
    if (val !== undefined && before[k as keyof typeof before] !== val) changes[k] = { from: before[k as keyof typeof before], to: val };
  }
  if (!Object.keys(changes).length) return ok({ changed: false });
  const { remixPolicy, requireCredit, remixSharePct, ...switches } = parsed.data;
  await prisma.$transaction([
    prisma.videoRights.upsert({
      where: { videoId: v.id },
      create: { videoId: v.id, remixPolicy: remixPolicy ?? before.remixPolicy, requireCredit: requireCredit ?? before.requireCredit, remixSharePct: remixSharePct ?? before.remixSharePct },
      update: { ...(remixPolicy ? { remixPolicy } : {}), ...(requireCredit !== undefined ? { requireCredit } : {}), ...(remixSharePct !== undefined ? { remixSharePct } : {}) },
    }),
    prisma.video.update({ where: { id: v.id }, data: switches }),
  ]);
  await ensureHistory(v);
  await logLineage(v.id, "permissions", userId, { changes });
  return ok({ changed: true, changes });
}

async function invite(videoId: string, ownerId: string, body: unknown): Promise<Reply> {
  const v = await ownVideo(videoId, ownerId);
  if (!v) return NOT_FOUND();
  const parsed = inviteSchema.safeParse(body);
  if (!parsed.success) return fail("Pick a person, a role and a share.", 422);
  const person = await prisma.user.findUnique({ where: { username: parsed.data.username.replace(/^@/, "").toLowerCase() }, select: { id: true, status: true } });
  if (!person || person.status !== "active") return fail("We couldn't find that person.", 404);
  if (person.id === ownerId) return fail("You're already the creator.", 422);
  const blocked = await prisma.blockedUser.findFirst({
    where: { OR: [{ blockerId: ownerId, blockedId: person.id }, { blockerId: person.id, blockedId: ownerId }] },
    select: { id: true },
  });
  if (blocked) return fail("You can't credit this person.", 403);
  const existing = await prisma.videoContributor.findUnique({ where: { videoId_userId: { videoId: v.id, userId: person.id } } });
  if (existing && existing.status !== "declined") return fail("They're already credited on this video.", 409);
  const count = await prisma.videoContributor.count({ where: { videoId: v.id, status: { in: ["invited", "accepted"] } } });
  if (count >= MAX_CONTRIBUTORS) return fail(`A video can credit up to ${MAX_CONTRIBUTORS} people.`, 422);
  if ((await promisedShare(v.id, person.id)) + parsed.data.sharePct > 100 - OWNER_MIN_SHARE) {
    return fail(`Shares can add up to ${100 - OWNER_MIN_SHARE}%: you keep at least ${OWNER_MIN_SHARE}%.`, 422);
  }
  await prisma.videoContributor.upsert({
    where: { videoId_userId: { videoId: v.id, userId: person.id } },
    create: { videoId: v.id, userId: person.id, role: parsed.data.role, sharePct: parsed.data.sharePct, invitedById: ownerId },
    update: { role: parsed.data.role, sharePct: parsed.data.sharePct, status: "invited", respondedAt: null, invitedById: ownerId },
  });
  await ensureHistory(v);
  await logLineage(v.id, "credit_invited", ownerId, { userId: person.id, role: parsed.data.role, sharePct: parsed.data.sharePct });
  await notifyDna(person.id, ownerId, v.id,
    `credited you as ${parsed.data.role.replace("_", " ")} on their video${parsed.data.sharePct ? ` with a ${parsed.data.sharePct}% share of its gifts` : ""}. Accept or decline it.`);
  return ok({ invited: true }, 201);
}

async function changeCredit(videoId: string, ownerId: string, personId: string, body: unknown): Promise<Reply> {
  const v = await ownVideo(videoId, ownerId);
  if (!v) return NOT_FOUND();
  const parsed = changeSchema.safeParse(body);
  if (!parsed.success) return fail("Those changes don't look right.", 422);
  const row = await prisma.videoContributor.findUnique({ where: { videoId_userId: { videoId: v.id, userId: personId } } });
  if (!row || row.status === "declined") return fail("That person isn't credited here.", 404);
  const role = parsed.data.role ?? row.role;
  const sharePct = parsed.data.sharePct ?? row.sharePct;
  if (role === row.role && sharePct === row.sharePct) return ok({ changed: false });
  if ((await promisedShare(v.id, personId)) + sharePct > 100 - OWNER_MIN_SHARE) {
    return fail(`Shares can add up to ${100 - OWNER_MIN_SHARE}%: you keep at least ${OWNER_MIN_SHARE}%.`, 422);
  }
  // An agreed credit changes only with a new OK from that person.
  await prisma.videoContributor.update({ where: { id: row.id }, data: { role, sharePct, status: "invited", respondedAt: null } });
  await logLineage(v.id, "credit_changed", ownerId, { userId: personId, role, sharePct, before: { role: row.role, sharePct: row.sharePct } });
  await notifyDna(personId, ownerId, v.id, `changed your credit to ${role.replace("_", " ")} with a ${sharePct}% share. Accept or decline it.`);
  return ok({ changed: true });
}

async function removeCredit(videoId: string, userId: string, personId: string): Promise<Reply> {
  const v = await prisma.video.findUnique({ where: { id: videoId }, select: { id: true, userId: true } });
  if (!v) return NOT_FOUND();
  const row = await prisma.videoContributor.findUnique({ where: { videoId_userId: { videoId: v.id, userId: personId } } });
  if (!row) return fail("That person isn't credited here.", 404);
  if (personId === userId) {
    await prisma.videoContributor.delete({ where: { id: row.id } });
    await logLineage(v.id, "credit_left", userId, { userId, role: row.role, sharePct: row.sharePct });
    await notifyDna(v.userId, userId, v.id, "took their credit off your video.");
    return ok({ removed: true });
  }
  if (v.userId !== userId) return fail("Only the creator can change credits.", 403);
  if (row.status === "accepted") return fail("They accepted this credit, so only they can take it off.", 409);
  await prisma.videoContributor.delete({ where: { id: row.id } });
  await logLineage(v.id, "credit_removed", userId, { userId: personId, role: row.role, sharePct: row.sharePct });
  return ok({ removed: true });
}

async function answerCredit(videoId: string, userId: string, personId: string, body: unknown): Promise<Reply> {
  if (personId !== userId) return fail("Only the person credited can answer.", 403);
  const parsed = answerSchema.safeParse(body);
  if (!parsed.success) return fail("Accept or decline.", 422);
  const row = await prisma.videoContributor.findUnique({ where: { videoId_userId: { videoId, userId } }, include: { video: { select: { userId: true } } } });
  if (!row) return fail("There's no credit for you here.", 404);
  if (row.status !== "invited") return fail("You've already answered this.", 409);
  await prisma.videoContributor.update({ where: { id: row.id }, data: { status: parsed.data.accept ? "accepted" : "declined", respondedAt: new Date() } });
  await logLineage(videoId, "credit_answered", userId, { accepted: parsed.data.accept, role: row.role, sharePct: row.sharePct });
  await notifyDna(row.video.userId, userId, videoId, parsed.data.accept ? "accepted the credit on your video." : "declined the credit on your video.");
  return ok({ status: parsed.data.accept ? "accepted" : "declined" });
}

async function addLink(videoId: string, userId: string, body: unknown): Promise<Reply> {
  const v = await ownVideo(videoId, userId);
  if (!v) return NOT_FOUND();
  const parsed = linkSchema.safeParse(body);
  if (!parsed.success) return fail("Add a name and a web link (https://…).", 422);
  if ((await prisma.videoAttribution.count({ where: { videoId: v.id } })) >= MAX_ATTRIBUTIONS) return fail(`Up to ${MAX_ATTRIBUTIONS} links.`, 422);
  const link = await prisma.videoAttribution.create({ data: { videoId: v.id, label: parsed.data.label, url: parsed.data.url, addedById: userId } });
  await ensureHistory(v);
  await logLineage(v.id, "attribution_added", userId, { id: link.id, label: link.label, url: link.url });
  return ok({ attribution: { id: link.id, label: link.label, url: link.url, createdAt: link.createdAt.toISOString() } }, 201);
}

async function removeLink(videoId: string, userId: string, linkId: string): Promise<Reply> {
  const v = await ownVideo(videoId, userId);
  if (!v) return NOT_FOUND();
  const link = await prisma.videoAttribution.findFirst({ where: { id: linkId, videoId: v.id } });
  if (!link) return fail("Link not found", 404);
  await prisma.videoAttribution.delete({ where: { id: link.id } });
  await logLineage(v.id, "attribution_removed", userId, { id: link.id, label: link.label, url: link.url });
  return ok({ removed: true });
}

async function askToRemix(videoId: string, userId: string, body: unknown): Promise<Reply> {
  const v = await visibleVideo(videoId, userId);
  if (!v || v.status !== "published") return NOT_FOUND();
  if (v.userId === userId) return fail("It's your own video.", 422);
  const parsed = askSchema.safeParse(body);
  if (!parsed.success) return fail("Pick duet, stitch or remix.", 422);
  const rights = await rightsOf(v.id);
  if (rights.remixPolicy !== "approval") return fail(rights.remixPolicy === "open" ? "No need to ask: anyone can remix this video." : "The creator doesn't allow remixes of this video.", 422);
  const switchOn = parsed.data.kind === "duet" ? v.allowDuet : parsed.data.kind === "stitch" ? v.allowStitch : v.allowReuse;
  if (!switchOn) return fail(`The creator turned off ${parsed.data.kind}s for this video.`, 422);
  const open = await prisma.remixRequest.findFirst({ where: { sourceVideoId: v.id, requesterId: userId, kind: parsed.data.kind, status: { in: ["pending", "approved"] } } });
  if (open) return fail(open.status === "pending" ? "You've already asked. Wait for their answer." : "You already have their OK.", 409);
  const req = await prisma.remixRequest.create({
    data: { sourceVideoId: v.id, requesterId: userId, kind: parsed.data.kind, note: parsed.data.note || null, sharePct: rights.remixSharePct },
    include: REQUEST_INCLUDE,
  });
  await ensureHistory(v);
  await logLineage(v.id, "remix_requested", userId, { requestId: req.id, kind: req.kind });
  await notifyDna(v.userId, userId, v.id, `asked to make a ${req.kind} of your video.`);
  return ok({ request: serializeRequest(req) }, 201);
}

async function openClaim(videoId: string, userId: string, body: unknown): Promise<Reply> {
  const v = await prisma.video.findUnique({ where: { id: videoId }, select: DNA_VIDEO_SELECT });
  if (!v || v.status !== "published") return NOT_FOUND();
  if (v.userId === userId) return fail("You can't claim your own video.", 422);
  const parsed = claimSchema.safeParse(body);
  if (!parsed.success) return fail("Describe what was copied (at least 20 letters), say where the original is, and confirm it's yours.", 422);
  if (parsed.data.originalVideoId) {
    const orig = await prisma.video.findUnique({ where: { id: parsed.data.originalVideoId }, select: { userId: true } });
    if (!orig) return fail("We couldn't find that original video.", 404);
    if (orig.userId !== userId) return fail("You can only claim with a video you posted yourself.", 403);
  }
  const already = await prisma.copyrightClaim.findFirst({ where: { videoId: v.id, claimantId: userId, status: { in: ["open", "countered"] } } });
  if (already) return fail("You already have an open claim on this video.", 409);
  const claim = await prisma.copyrightClaim.create({
    data: { videoId: v.id, claimantId: userId, description: parsed.data.description, originalVideoId: parsed.data.originalVideoId, originalUrl: parsed.data.originalUrl },
    include: CLAIM_INCLUDE,
  });
  await ensureHistory(v);
  await logLineage(v.id, "claim_opened", userId, { claimId: claim.id, originalVideoId: claim.originalVideoId, originalUrl: claim.originalUrl });
  await notifyDna(v.userId, userId, v.id, "made a copyright claim on your video. You can answer it in Credits & lineage.");
  return ok({ claim: serializeClaim(claim) }, 201);
}

async function giftVideo(videoId: string, userId: string, body: unknown): Promise<Reply> {
  const parsed = giftSchema.safeParse(body);
  if (!parsed.success) return fail("Invalid gift", 422);
  const v = await visibleVideo(videoId, userId);
  if (!v || v.status !== "published") return NOT_FOUND();
  if (v.userId === userId) return fail("You can't gift your own video", 400);
  const requestId = parsed.data.requestId ? `${userId}:${parsed.data.requestId}` : undefined;
  if (requestId) {
    const already = await prisma.giftTransaction.findUnique({ where: { requestId } });
    if (already) return ok({ transaction: already, duplicate: true });
  }
  const gift = await prisma.gift.findUnique({ where: { id: parsed.data.giftId } });
  if (!gift || !gift.active) return fail("This gift isn't available", 404);
  const totalCost = gift.coinCost * parsed.data.quantity;
  const diamonds = coinsToDiamonds(totalCost);
  const parts = splitDiamonds(diamonds, await shareSplit(v.id));
  await getOrCreateWallet(userId);
  for (const p of parts) await getOrCreateWallet(p.userId);
  try {
    const transaction = await prisma.$transaction(async (tx) => {
      const created = await tx.giftTransaction.create({
        data: { senderId: userId, recipientId: v.userId, videoId: v.id, giftId: gift.id, quantity: parsed.data.quantity, coinAmount: totalCost, diamondAmount: diamonds, requestId },
      });
      const moves: Move[] = [{ userId, currency: "coins", amount: -totalCost, kind: "gift_sent", refId: created.id }];
      for (const p of parts) {
        if (p.diamonds > 0) moves.push({ userId: p.userId, currency: "diamonds", amount: p.diamonds, kind: "gift_received", refId: created.id });
        await tx.revenueShare.create({
          data: { giftTransactionId: created.id, videoId: v.id, userId: p.userId, reason: p.reason, sharePct: p.pct, diamonds: p.diamonds },
        });
      }
      await moveAll(tx, moves);
      return created;
    });
    for (const p of parts) {
      if (p.userId !== v.userId && p.diamonds > 0) {
        await notifyDna(p.userId, userId, v.id, `sent a gift to a video you share: you got ${p.diamonds} diamonds (${p.pct}%).`);
      }
    }
    await notifyDna(v.userId, userId, v.id, `sent ${parsed.data.quantity > 1 ? `${parsed.data.quantity} × ` : ""}${gift.emoji} ${gift.name} to your video.`);
    return ok({ transaction, split: parts.map((p) => ({ userId: p.userId, reason: p.reason, pct: p.pct, diamonds: p.diamonds })) }, 201);
  } catch (err) {
    if (err instanceof InsufficientFundsError) return fail("Not enough coins for this gift", 402);
    if (requestId && err instanceof Prisma.PrismaClientKnownRequestError && err.code === "P2002") {
      const already = await prisma.giftTransaction.findUnique({ where: { requestId } });
      if (already) return ok({ transaction: already, duplicate: true });
    }
    throw err;
  }
}

// ---------------------------------------------------------------------------
// /api/dna
// ---------------------------------------------------------------------------

export async function dnaInbox(method: string, path: string[], viewer: Viewer, body: unknown, query: { box?: string | null }): Promise<Reply> {
  if (!viewer) return SIGN_IN();
  const [a, b, c] = path;
  if (a === "remix-requests") {
    if (method === "GET" && !b) {
      const box = query.box === "outgoing" ? "outgoing" : "incoming";
      const rows = await prisma.remixRequest.findMany({
        where: box === "incoming" ? { source: { userId: viewer.id }, status: "pending" } : { requesterId: viewer.id },
        include: REQUEST_INCLUDE,
        orderBy: { createdAt: "desc" },
        take: 50,
      });
      return ok({ requests: rows.map(serializeRequest) });
    }
    if (method === "POST" && b && c === "decide") return decideRemix(b, viewer.id, body);
    if (method === "POST" && b && c === "cancel") return cancelRemix(b, viewer.id);
  }
  if (method === "GET" && a === "credits" && !b) {
    const rows = await prisma.videoContributor.findMany({
      where: { userId: viewer.id },
      include: { video: { select: { id: true, caption: true, thumbnailUrl: true, status: true, user: { select: publicUserSelect } } } },
      orderBy: { createdAt: "desc" },
      take: 100,
    });
    return ok({
      credits: rows
        .filter((r) => r.video.status !== "removed")
        .map((r) => ({
          role: r.role,
          sharePct: r.sharePct,
          status: r.status,
          createdAt: r.createdAt.toISOString(),
          video: { id: r.video.id, caption: r.video.caption.slice(0, 80), thumbnailUrl: r.video.thumbnailUrl, user: brief(r.video.user) },
        })),
    });
  }
  if (a === "claims") {
    if (method === "GET" && !b) {
      const box = query.box === "against" ? "against" : "mine";
      const rows = await prisma.copyrightClaim.findMany({
        where: box === "mine" ? { claimantId: viewer.id } : { video: { userId: viewer.id } },
        include: CLAIM_INCLUDE,
        orderBy: { createdAt: "desc" },
        take: 50,
      });
      return ok({ claims: rows.map(serializeClaim) });
    }
    if (method === "POST" && b && c === "counter") return counterClaim(b, viewer.id, body);
    if (method === "POST" && b && c === "withdraw") return withdrawClaim(b, viewer.id);
  }
  return fail("Not found", 404);
}

async function decideRemix(requestId: string, ownerId: string, body: unknown): Promise<Reply> {
  const parsed = decideSchema.safeParse(body);
  if (!parsed.success) return fail("Approve or decline.", 422);
  const req = await prisma.remixRequest.findUnique({ where: { id: requestId }, include: REQUEST_INCLUDE });
  if (!req || req.source.user.id !== ownerId) return fail("Request not found", 404);
  if (req.status !== "pending") return fail("This request was already answered.", 409);
  const sharePct = parsed.data.approve ? (parsed.data.sharePct ?? req.sharePct) : 0;
  const updated = await prisma.remixRequest.update({
    where: { id: req.id },
    data: { status: parsed.data.approve ? "approved" : "declined", sharePct, decidedAt: new Date() },
    include: REQUEST_INCLUDE,
  });
  await logLineage(req.source.id, "remix_decided", ownerId, { requestId: req.id, kind: req.kind, approved: parsed.data.approve, sharePct, requesterId: req.requester.id });
  await notifyDna(req.requester.id, ownerId, req.source.id,
    parsed.data.approve
      ? `said yes to your ${req.kind}${sharePct ? `. They get ${sharePct}% of its gifts` : ""}. You can make it now.`
      : `said no to your ${req.kind} request.`);
  return ok({ request: serializeRequest(updated) });
}

async function cancelRemix(requestId: string, userId: string): Promise<Reply> {
  const req = await prisma.remixRequest.findUnique({ where: { id: requestId } });
  if (!req || req.requesterId !== userId) return fail("Request not found", 404);
  if (!["pending", "approved"].includes(req.status)) return fail("This request can't be cancelled now.", 409);
  await prisma.remixRequest.update({ where: { id: req.id }, data: { status: "cancelled" } });
  return ok({ cancelled: true });
}

async function counterClaim(claimId: string, userId: string, body: unknown): Promise<Reply> {
  const parsed = counterSchema.safeParse(body);
  if (!parsed.success) return fail("Explain why the video is yours to post (at least 10 letters).", 422);
  const claim = await prisma.copyrightClaim.findUnique({ where: { id: claimId }, include: { video: { select: { userId: true } } } });
  if (!claim || claim.video.userId !== userId) return fail("Claim not found", 404);
  if (claim.status !== "open") return fail("This claim can't be answered now.", 409);
  await prisma.copyrightClaim.update({ where: { id: claim.id }, data: { status: "countered", counterText: parsed.data.text, counteredAt: new Date() } });
  await logLineage(claim.videoId, "claim_countered", userId, { claimId: claim.id });
  await notifyDna(claim.claimantId, userId, claim.videoId, "answered your copyright claim. FLIQ's team will decide.");
  return ok({ status: "countered" });
}

async function withdrawClaim(claimId: string, userId: string): Promise<Reply> {
  const claim = await prisma.copyrightClaim.findUnique({ where: { id: claimId }, include: { video: { select: { userId: true } } } });
  if (!claim || claim.claimantId !== userId) return fail("Claim not found", 404);
  if (!["open", "countered"].includes(claim.status)) return fail("This claim is already closed.", 409);
  await prisma.copyrightClaim.update({ where: { id: claim.id }, data: { status: "withdrawn", resolvedAt: new Date() } });
  await logLineage(claim.videoId, "claim_withdrawn", userId, { claimId: claim.id });
  await notifyDna(claim.video.userId, userId, claim.videoId, "withdrew their copyright claim on your video.");
  return ok({ status: "withdrawn" });
}

// ---------------------------------------------------------------------------
// /api/admin/dna (FLIQ's team)
// ---------------------------------------------------------------------------

export async function dnaAdmin(method: string, path: string[], viewer: Viewer, body: unknown, query: { status?: string | null }): Promise<Reply> {
  if (!viewer) return SIGN_IN();
  if (!viewer.isAdmin) return fail("Admins only", 403);
  const [a, b, c] = path;
  if (a === "claims" && method === "GET" && !b) {
    const status = ["open", "countered", "upheld", "rejected", "withdrawn"].includes(query.status ?? "") ? query.status! : null;
    const rows = await prisma.copyrightClaim.findMany({
      where: status ? { status } : { status: { in: ["open", "countered"] } },
      include: CLAIM_INCLUDE,
      orderBy: { createdAt: "asc" },
      take: 100,
    });
    return ok({ claims: rows.map(serializeClaim) });
  }
  if (a === "claims" && method === "POST" && b && c === "resolve") {
    const parsed = resolveSchema.safeParse(body);
    if (!parsed.success) return fail("Uphold or reject.", 422);
    const claim = await prisma.copyrightClaim.findUnique({ where: { id: b }, include: { video: { select: { userId: true, status: true } } } });
    if (!claim) return fail("Claim not found", 404);
    if (!["open", "countered"].includes(claim.status)) return fail("This claim is already closed.", 409);
    await prisma.$transaction([
      prisma.copyrightClaim.update({
        where: { id: claim.id },
        data: { status: parsed.data.decision, resolution: parsed.data.note || null, resolvedById: viewer.id, resolvedAt: new Date() },
      }),
      ...(parsed.data.decision === "upheld" ? [prisma.video.update({ where: { id: claim.videoId }, data: { status: "removed" } })] : []),
    ]);
    await logLineage(claim.videoId, "claim_resolved", viewer.id, { claimId: claim.id, decision: parsed.data.decision });
    const upheld = parsed.data.decision === "upheld";
    await notifyDna(claim.claimantId, null, claim.videoId, upheld ? "Your copyright claim was upheld and the video was taken down." : "Your copyright claim was rejected.");
    await notifyDna(claim.video.userId, null, claim.videoId, upheld ? "A copyright claim on your video was upheld, so it was taken down." : "A copyright claim on your video was rejected. It stays up.");
    return ok({ status: parsed.data.decision });
  }
  return fail("Not found", 404);
}

/** The rate limit for a DNA write, or null for reads. Both servers use these. */
export function dnaRateLimit(method: string, path: string[], userId: string): { bucket: string; limit: number; windowMs: number } | null {
  if (method === "GET") return null;
  const last = path[path.length - 1];
  if (last === "gift") return { bucket: `video-gift:${userId}`, limit: 30, windowMs: 60_000 };
  if (path[0] === "claims" && path.length === 1) return { bucket: `dna-claim:${userId}`, limit: 20, windowMs: 24 * 60 * 60 * 1000 };
  return { bucket: `dna-write:${userId}`, limit: 120, windowMs: 60 * 60 * 1000 };
}
