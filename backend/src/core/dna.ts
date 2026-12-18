import { Prisma } from "@prisma/client";
import { prisma } from "../prisma/client.js";
import { publicUserSelect, serializeUserBrief, type PublicUserRow } from "./serialize.js";
import { canWatchStory } from "./choices.js";

/**
 * FLIQ DNA: where a video comes from, who made it, what others may do with
 * it, and who earns from it.
 *
 * - Origin: a video is an original, or a duet / stitch / remix of another
 *   video, or a video reply. Those links live on Video (duetOfId, stitchOfId,
 *   remixOfId, replyToCommentId) and make up the family tree.
 * - Rights: the owner's switches (duet, stitch, sound, download, reuse) plus
 *   a remix policy: open, ask first (approval), or off.
 * - Credits: contributors the owner names, each with a role and a share that
 *   only counts once they accept it. An approved remix can give the original's
 *   owner a share too.
 * - Earnings: gifts sent to a video are split by those agreed shares.
 * - History: every change above is written to LineageEvent, which the
 *   database numbers, chains by hash and refuses to change or delete.
 */

export const REMIX_POLICIES = ["open", "approval", "off"] as const;
export type RemixPolicy = (typeof REMIX_POLICIES)[number];
export const REMIX_KINDS = ["duet", "stitch", "remix"] as const;
export type RemixKind = (typeof REMIX_KINDS)[number];
export const CREDIT_ROLES = ["co_creator", "editor", "camera", "music", "writer", "featured", "other"] as const;
/** The owner always keeps at least this much of a video's gifts. */
export const OWNER_MIN_SHARE = 10;
export const MAX_CONTRIBUTORS = 10;
export const MAX_ATTRIBUTIONS = 10;
export const MAX_ORIGINAL_SHARE = 50;
const TREE_MAX_NODES = 80;
const TREE_MAX_DEPTH = 6;
const UP_MAX = 12;

type Json = Prisma.InputJsonValue;

/** Adds one line to a video's history. The database sets its number and hash. */
export async function logLineage(videoId: string, type: string, actorId: string | null, data: Record<string, unknown> = {}) {
  await prisma.lineageEvent.create({ data: { videoId, type, actorId, data: data as Json } });
}

type OriginRow = {
  id: string;
  duetOfId: string | null;
  stitchOfId: string | null;
  remixOfId: string | null;
  replyToCommentId: string | null;
};

/** How a video was made, and the video it came from. */
export function originOf(v: OriginRow): { kind: "original" | "duet" | "stitch" | "remix" | "reply"; parentId: string | null } {
  if (v.duetOfId) return { kind: "duet", parentId: v.duetOfId };
  if (v.stitchOfId) return { kind: "stitch", parentId: v.stitchOfId };
  if (v.remixOfId) return { kind: "remix", parentId: v.remixOfId };
  if (v.replyToCommentId) return { kind: "reply", parentId: null };
  return { kind: "original", parentId: null };
}

const parentOf = (v: OriginRow) => v.duetOfId ?? v.stitchOfId ?? v.remixOfId;

/**
 * Writes the first history line for a new video, and marks the remix
 * permission it used. Called right after a video is created.
 */
export async function recordCreation(videoId: string) {
  const v = await prisma.video.findUnique({
    where: { id: videoId },
    select: {
      id: true, userId: true, duetOfId: true, stitchOfId: true, remixOfId: true, replyToCommentId: true,
      remixRequestId: true, soundId: true, createdAt: true,
    },
  });
  if (!v) return;
  const origin = originOf(v);
  await logLineage(v.id, "created", v.userId, {
    kind: origin.kind,
    parentVideoId: origin.parentId,
    soundId: v.soundId,
    replyToCommentId: v.replyToCommentId,
    remixRequestId: v.remixRequestId,
    videoCreatedAt: v.createdAt.toISOString(),
  });
  if (origin.parentId) {
    await logLineage(origin.parentId, "remixed", v.userId, { kind: origin.kind, childVideoId: v.id, remixRequestId: v.remixRequestId })
      .catch(() => undefined);
  }
  if (v.remixRequestId) {
    await prisma.remixRequest.updateMany({
      where: { id: v.remixRequestId, status: "approved" },
      data: { status: "used", usedVideoId: v.id },
    });
  }
}

/** Videos made before DNA have no history yet: start it from what the video row says. */
async function ensureHistory(v: OriginRow & { userId: string; soundId: string | null; createdAt: Date }) {
  const any = await prisma.lineageEvent.findFirst({ where: { videoId: v.id }, select: { id: true } });
  if (any) return;
  const origin = originOf(v);
  await logLineage(v.id, "created", v.userId, {
    kind: origin.kind,
    parentVideoId: origin.parentId,
    soundId: v.soundId,
    replyToCommentId: v.replyToCommentId,
    videoCreatedAt: v.createdAt.toISOString(),
    fromExistingVideo: true,
  });
}

export type Rights = { remixPolicy: RemixPolicy; requireCredit: boolean; remixSharePct: number };
export async function rightsOf(videoId: string): Promise<Rights> {
  const r = await prisma.videoRights.findUnique({ where: { videoId } });
  return {
    remixPolicy: (r?.remixPolicy as RemixPolicy) ?? "open",
    requireCredit: r?.requireCredit ?? true,
    remixSharePct: r?.remixSharePct ?? 0,
  };
}

/**
 * Whether [userId] may duet / stitch / remix [source] right now, and with which
 * approved request. Used when a video is posted.
 */
export async function remixPermission(
  source: { id: string; userId: string; allowDuet: boolean; allowStitch: boolean; allowReuse: boolean },
  userId: string,
  kind: RemixKind,
): Promise<{ ok: true; requestId: string | null } | { ok: false; error: string }> {
  const switchOn = kind === "duet" ? source.allowDuet : kind === "stitch" ? source.allowStitch : source.allowReuse;
  if (source.userId === userId) return { ok: true, requestId: null };
  if (!switchOn) return { ok: false, error: `The creator turned off ${kind}s for this video.` };
  const rights = await rightsOf(source.id);
  if (rights.remixPolicy === "off") return { ok: false, error: "The creator doesn't allow remixes of this video." };
  if (rights.remixPolicy === "open") return { ok: true, requestId: null };
  const approved = await prisma.remixRequest.findFirst({
    where: { sourceVideoId: source.id, requesterId: userId, status: "approved", kind },
    orderBy: { decidedAt: "desc" },
    select: { id: true },
  });
  if (!approved) return { ok: false, error: "Ask the creator first: this video needs their OK before you remix it." };
  return { ok: true, requestId: approved.id };
}

/** Who gets what share (in %) of gifts sent to [videoId]. Always adds up to 100. */
export async function shareSplit(videoId: string) {
  const v = await prisma.video.findUnique({
    where: { id: videoId },
    select: {
      userId: true,
      remixRequestId: true,
      contributors: { where: { status: "accepted" }, select: { userId: true, sharePct: true, role: true } },
    },
  });
  if (!v) return [];
  const parts: { userId: string; reason: "owner" | "contributor" | "original"; pct: number; role?: string }[] = [];
  if (v.remixRequestId) {
    const req = await prisma.remixRequest.findUnique({
      where: { id: v.remixRequestId },
      select: { sharePct: true, source: { select: { userId: true } } },
    });
    if (req && req.sharePct > 0 && req.source.userId !== v.userId) {
      parts.push({ userId: req.source.userId, reason: "original", pct: req.sharePct });
    }
  }
  for (const c of v.contributors) if (c.sharePct > 0) parts.push({ userId: c.userId, reason: "contributor", pct: c.sharePct, role: c.role });
  const given = parts.reduce((a, p) => a + p.pct, 0);
  parts.unshift({ userId: v.userId, reason: "owner", pct: 100 - given });
  return parts;
}

/** Shares already promised on [videoId] (accepted or waiting for an answer), not counting [exceptUserId]. */
export async function promisedShare(videoId: string, exceptUserId?: string) {
  const v = await prisma.video.findUnique({
    where: { id: videoId },
    select: { remixRequestId: true, contributors: { where: { status: { in: ["invited", "accepted"] } }, select: { userId: true, sharePct: true } } },
  });
  if (!v) return 0;
  let total = v.contributors.filter((c) => c.userId !== exceptUserId).reduce((a, c) => a + c.sharePct, 0);
  if (v.remixRequestId) {
    const req = await prisma.remixRequest.findUnique({ where: { id: v.remixRequestId }, select: { sharePct: true } });
    total += req?.sharePct ?? 0;
  }
  return total;
}

/** Splits [diamonds] by [parts]: everyone gets their % rounded down, the owner gets what's left. */
export function splitDiamonds(diamonds: number, parts: { userId: string; reason: string; pct: number }[]) {
  const out = parts.map((p) => ({ ...p, diamonds: p.reason === "owner" ? 0 : Math.floor((diamonds * p.pct) / 100) }));
  const given = out.reduce((a, p) => a + p.diamonds, 0);
  const owner = out.find((p) => p.reason === "owner");
  if (owner) owner.diamonds = diamonds - given;
  return out;
}

/** Checks every line of a video's history against its hash and the line before it. */
export async function verifyHistory(videoId: string) {
  const rows = await prisma.$queryRaw<{ seq: number; hash: string; prevHash: string; expected: string }[]>`
    SELECT seq, hash, "prevHash",
      fliq_lineage_hash("prevHash", "videoId", seq, type, "actorId", data, "createdAt") AS expected
    FROM "LineageEvent" WHERE "videoId" = ${videoId} ORDER BY seq`;
  let prev = "genesis";
  for (let i = 0; i < rows.length; i++) {
    const r = rows[i];
    if (r.seq !== i + 1 || r.prevHash !== prev || r.hash !== r.expected) return { ok: false, lines: rows.length, brokenAt: r.seq };
    prev = r.hash;
  }
  return { ok: true, lines: rows.length, brokenAt: null as number | null };
}

const TREE_SELECT = {
  id: true, userId: true, caption: true, thumbnailUrl: true, status: true, privacy: true, createdAt: true,
  duetOfId: true, stitchOfId: true, remixOfId: true, replyToCommentId: true,
  user: { select: publicUserSelect },
} satisfies Prisma.VideoSelect;
type TreeRow = Prisma.VideoGetPayload<{ select: typeof TREE_SELECT }>;

function treeNode(v: TreeRow, viewerId: string | null, currentId: string, depth: number) {
  const visible = v.status === "published" && v.privacy === "everyone";
  const own = viewerId === v.userId && v.status !== "removed";
  const shown = visible || own || v.id === currentId;
  const origin = originOf(v);
  return {
    id: v.id,
    parentId: parentOf(v),
    kind: origin.kind,
    depth,
    isCurrent: v.id === currentId,
    hidden: !shown,
    removed: v.status === "removed",
    user: shown ? serializeUserBrief(v.user as PublicUserRow) : null,
    caption: shown ? v.caption.slice(0, 80) : "",
    thumbnailUrl: shown ? v.thumbnailUrl : null,
    createdAt: v.createdAt.toISOString(),
  };
}

/**
 * The family tree around [videoId]: up to its first original, then down
 * through duets, stitches and remixes. Videos the viewer can't see stay in
 * the tree as hidden boxes, so its shape is still true.
 */
export async function familyTree(videoId: string, viewerId: string | null) {
  let current = await prisma.video.findUnique({ where: { id: videoId }, select: TREE_SELECT });
  if (!current) return null;
  const currentId = current.id;
  let root = current;
  const seen = new Set([root.id]);
  for (let i = 0; i < UP_MAX; i++) {
    const up = parentOf(root);
    if (!up || seen.has(up)) break;
    const parent = await prisma.video.findUnique({ where: { id: up }, select: TREE_SELECT });
    if (!parent) break;
    seen.add(parent.id);
    root = parent;
  }
  const nodes = [treeNode(root, viewerId, currentId, 0)];
  let frontier = [root.id];
  const inTree = new Set([root.id]);
  let truncated = false;
  for (let depth = 1; depth <= TREE_MAX_DEPTH && frontier.length; depth++) {
    const children = await prisma.video.findMany({
      where: {
        OR: [{ duetOfId: { in: frontier } }, { stitchOfId: { in: frontier } }, { remixOfId: { in: frontier } }],
        status: { in: ["published", "removed", "processing"] },
      },
      select: TREE_SELECT,
      orderBy: { createdAt: "asc" },
      take: TREE_MAX_NODES,
    });
    const next: string[] = [];
    for (const c of children) {
      if (inTree.has(c.id)) continue;
      if (nodes.length >= TREE_MAX_NODES) { truncated = true; break; }
      const node = treeNode(c, viewerId, currentId, depth);
      if (node.hidden && c.status !== "removed") continue; // private remixes stay private
      inTree.add(c.id);
      nodes.push(node);
      next.push(c.id);
    }
    frontier = next;
  }
  // The video being looked at is always in the tree, even past the depth limit.
  if (!inTree.has(currentId)) {
    current = await prisma.video.findUnique({ where: { id: currentId }, select: TREE_SELECT });
    if (current) nodes.push(treeNode(current, viewerId, currentId, TREE_MAX_DEPTH + 1));
    truncated = true;
  }
  return { rootId: root.id, nodes, truncated };
}

const EVENT_TEXT: Record<string, (d: Record<string, unknown>) => string> = {
  created: (d) =>
    d.kind === "original" ? "Posted as an original video" : d.kind === "reply" ? "Posted as a video reply to a comment" : `Posted as a ${d.kind}`,
  remixed: (d) => `Someone made a ${d.kind ?? "remix"} of it`,
  permissions: (d) => `Permissions changed: ${Object.keys((d.changes as object) ?? {}).join(", ") || "none"}`,
  credit_invited: (d) => `Credit offered (${String(d.role ?? "").replace("_", " ")}, ${d.sharePct ?? 0}% share)`,
  credit_answered: (d) => (d.accepted ? "Credit accepted" : "Credit declined"),
  credit_changed: (d) => `Credit changed (${String(d.role ?? "").replace("_", " ")}, ${d.sharePct ?? 0}% share) and sent for a new OK`,
  credit_removed: () => "An unanswered credit was taken back",
  credit_left: () => "A contributor took their credit off",
  remix_requested: (d) => `Asked to ${d.kind ?? "remix"} it`,
  remix_decided: (d) => (d.approved ? `Remix approved${d.sharePct ? ` with a ${d.sharePct}% share` : ""}` : "Remix request declined"),
  attribution_added: (d) => `Source link added: ${d.label ?? ""}`,
  attribution_removed: (d) => `Source link removed: ${d.label ?? ""}`,
  claim_opened: () => "Copyright claim opened",
  claim_countered: () => "The creator answered the copyright claim",
  claim_withdrawn: () => "Copyright claim withdrawn",
  cocreated: (d) => `Made together in a FLIQ CO-CREATE project with ${Number(d.people ?? 0)} ${Number(d.people ?? 0) === 1 ? "person" : "people"}`,
  claim_resolved: (d) => (d.decision === "upheld" ? "Copyright claim upheld: video taken down" : "Copyright claim rejected"),
};

/** A video's history, oldest first, with who did each thing. */
export async function historyOf(videoId: string) {
  const rows = await prisma.lineageEvent.findMany({ where: { videoId }, orderBy: { seq: "asc" }, take: 300 });
  const ids = [...new Set(rows.map((r) => r.actorId).filter((x): x is string => !!x))];
  const users = ids.length ? await prisma.user.findMany({ where: { id: { in: ids } }, select: publicUserSelect }) : [];
  const byId = new Map(users.map((u) => [u.id, serializeUserBrief(u)]));
  return rows.map((r) => {
    const data = (r.data ?? {}) as Record<string, unknown>;
    return {
      seq: r.seq,
      type: r.type,
      text: (EVENT_TEXT[r.type] ?? (() => r.type))(data),
      actor: r.actorId ? byId.get(r.actorId) ?? null : null,
      data,
      hash: r.hash,
      createdAt: r.createdAt.toISOString(),
    };
  });
}

export const DNA_VIDEO_SELECT = {
  id: true, userId: true, status: true, privacy: true, postType: true, caption: true, thumbnailUrl: true,
  createdAt: true, soundId: true, allowDuet: true, allowStitch: true, allowReuse: true, allowSoundReuse: true,
  allowDownload: true, duetOfId: true, stitchOfId: true, remixOfId: true, replyToCommentId: true, remixRequestId: true,
  user: { select: publicUserSelect },
} satisfies Prisma.VideoSelect;
export type DnaVideo = Prisma.VideoGetPayload<{ select: typeof DNA_VIDEO_SELECT }>;

/** The video, if [viewerId] may see it (same rules as watching it). */
export async function visibleVideo(videoId: string, viewerId: string | null): Promise<DnaVideo | null> {
  const v = await prisma.video.findUnique({ where: { id: videoId }, select: DNA_VIDEO_SELECT });
  if (!v) return null;
  if (v.status === "removed") {
    // The owner and anyone in a claim on it can still see why it went.
    if (viewerId === v.userId) return v;
    if (viewerId && (await prisma.copyrightClaim.findFirst({ where: { videoId: v.id, claimantId: viewerId }, select: { id: true } }))) return v;
    return null;
  }
  if (!(await canWatchStory(v, viewerId))) return null;
  return v;
}

export { ensureHistory };

/** Sends a short DNA update to someone's Activity (and phone). [text] follows their name. */
export async function notifyDna(recipientId: string, actorId: string | null, videoId: string | null, text: string) {
  if (actorId && recipientId === actorId) return;
  await prisma.notification
    .create({ data: { recipientId, actorId, videoId, type: "dna", commentText: text.slice(0, 300) } })
    .catch(() => undefined);
}

export const APP_URL = () => (process.env.NEXT_PUBLIC_APP_URL || "https://fliqapp.app").replace(/\/+$/, "");
