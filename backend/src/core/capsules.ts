import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes } from "node:crypto";
import { prisma } from "../prisma/client.js";
import { afterMessageSent, getOrCreateDirectConversation } from "./messaging.js";

// FLIQ FUTURE: time capsules. What's inside a capsule (notes, photos, audio,
// videos) stays sealed until its unlock time: before then each person only
// sees what they added themselves. Shared with the AWS API
// (backend/src/core/capsules.ts), which opens and delivers due capsules
// every 30 s.

export const CAPSULE_AUDIENCES = ["self", "people", "followers", "public"] as const;
export type CapsuleAudience = (typeof CAPSULE_AUDIENCES)[number];
export const CAPSULE_ROLES = ["recipient", "contributor"] as const;
export type CapsuleRole = (typeof CAPSULE_ROLES)[number];
export const CAPSULE_OCCASIONS = ["birthday", "anniversary", "new_year", "graduation", "wedding", "other"] as const;
export const CAPSULE_ITEM_KINDS = ["text", "image", "video", "audio"] as const;
export type CapsuleItemKind = (typeof CAPSULE_ITEM_KINDS)[number];

/** Earliest and latest unlock time allowed. */
export const CAPSULE_MIN_LEAD_MS = 60 * 60 * 1000; // 1 hour
export const CAPSULE_MAX_LEAD_MS = 25 * 365 * 24 * 60 * 60 * 1000; // 25 years
export const CAPSULE_MAX_PEOPLE = 20;
export const CAPSULE_MAX_ITEMS = 30;
/** Delivery to one person is tried this many times before the owner is told. */
export const CAPSULE_MAX_DELIVERY_ATTEMPTS = 5;

// ---------------------------------------------------------------------------
// Encryption. Notes and file addresses are stored as AES-256-GCM ciphertext,
// so someone reading the database can't see them. The key is
// CAPSULE_ENCRYPTION_KEY (32 bytes, base64) when set, otherwise one derived
// from JWT_SECRET, which the website and the API already share.

function capsuleKey(): Buffer {
  const explicit = process.env.CAPSULE_ENCRYPTION_KEY;
  if (explicit) {
    const key = Buffer.from(explicit, "base64");
    if (key.length === 32) return key;
    return createHash("sha256").update(explicit).digest();
  }
  const secret = process.env.JWT_SECRET || "dev-secret-change-in-production";
  return Buffer.from(hkdfSync("sha256", secret, "fliq-capsules", "capsule-content-v1", 32));
}

export function sealText(plain: string): string {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", capsuleKey(), iv);
  const body = Buffer.concat([cipher.update(plain, "utf8"), cipher.final()]);
  return `v1:${Buffer.concat([iv, cipher.getAuthTag(), body]).toString("base64")}`;
}

/** The plain text, or null when it can't be read (wrong key, damaged). */
export function openText(sealed: string): string | null {
  if (!sealed.startsWith("v1:")) return null;
  try {
    const raw = Buffer.from(sealed.slice(3), "base64");
    const decipher = createDecipheriv("aes-256-gcm", capsuleKey(), raw.subarray(0, 12));
    decipher.setAuthTag(raw.subarray(12, 28));
    return Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString("utf8");
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------

const USER_SELECT = { id: true, username: true, displayName: true, avatarUrl: true, isVerified: true } as const;

export const CAPSULE_INCLUDE = {
  owner: { select: USER_SELECT },
  members: { select: { userId: true, role: true, openedAt: true, deliveredAt: true, deliveryError: true, user: { select: USER_SELECT } } },
  items: {
    select: { id: true, kind: true, bodyEnc: true, addedById: true, createdAt: true, addedBy: { select: USER_SELECT } },
    orderBy: { createdAt: "asc" as const },
  },
} as const;

type UserBrief = { id: string; username: string; displayName: string; avatarUrl: string | null; isVerified: boolean };
type CapsuleRow = {
  id: string;
  ownerId: string;
  title: string;
  occasion: string | null;
  audience: string;
  unlockAt: Date;
  unlockedAt: Date | null;
  createdAt: Date;
  owner: UserBrief;
  members: { userId: string; role: string; openedAt: Date | null; deliveredAt: Date | null; deliveryError: string | null; user: UserBrief }[];
  items: { id: string; kind: string; bodyEnc: string; addedById: string; createdAt: Date; addedBy: UserBrief }[];
};

export function isCapsuleOpen(c: { unlockAt: Date }, now = new Date()) {
  return c.unlockAt.getTime() <= now.getTime();
}

/** The viewer's part in a capsule: owner, contributor, recipient or null. */
export function capsuleRole(c: { ownerId: string; members: { userId: string; role: string }[] }, viewerId: string) {
  if (c.ownerId === viewerId) return "owner";
  const m = c.members.find((x) => x.userId === viewerId);
  return m ? (m.role as CapsuleRole) : null;
}

/**
 * Whether [viewerId] may see this capsule at all (sealed or open).
 * self: the owner and contributors. people: plus the chosen recipients.
 * followers: plus the owner's accepted followers. public: everyone signed in.
 */
export async function canSeeCapsule(
  c: { id: string; ownerId: string; audience: string; members: { userId: string; role: string }[] },
  viewerId: string,
): Promise<boolean> {
  if (c.ownerId === viewerId) return true;
  const blocked = await prisma.blockedUser.findFirst({
    where: {
      OR: [
        { blockerId: c.ownerId, blockedId: viewerId },
        { blockerId: viewerId, blockedId: c.ownerId },
      ],
    },
    select: { id: true },
  });
  if (blocked) return false;
  const member = c.members.find((m) => m.userId === viewerId);
  if (member?.role === "contributor") return true;
  if (c.audience === "public") return true;
  if (c.audience === "self") return false;
  if (member) return true;
  if (c.audience !== "followers") return false;
  const follows = await prisma.follow.findFirst({
    where: { followerId: viewerId, followingId: c.ownerId, status: "accepted" },
    select: { id: true },
  });
  return Boolean(follows);
}

/**
 * The capsule as the app sees it. While sealed, each person sees only the
 * items they added (so they can take one back); everyone sees how many
 * there are. The owner also sees who has been told and any delivery problem.
 */
export function serializeCapsule(c: CapsuleRow, viewerId: string, now = new Date()) {
  const open = isCapsuleOpen(c, now);
  const role = capsuleRole(c, viewerId);
  const isOwner = role === "owner";
  const visible = open ? c.items : c.items.filter((i) => i.addedById === viewerId);
  const showPeople = isOwner || role === "contributor";
  return {
    id: c.id,
    title: c.title,
    occasion: c.occasion,
    audience: c.audience,
    unlockAt: c.unlockAt.toISOString(),
    createdAt: c.createdAt.toISOString(),
    locked: !open,
    isMine: isOwner,
    myRole: role,
    canAdd: !open && (isOwner || role === "contributor"),
    itemCount: c.items.length,
    kinds: [...new Set(c.items.map((i) => i.kind))],
    owner: c.owner,
    items: visible.map((i) => {
      const body = openText(i.bodyEnc);
      return {
        id: i.id,
        kind: i.kind,
        text: i.kind === "text" ? body : null,
        url: i.kind === "text" ? null : body,
        addedBy: i.addedBy,
        mine: i.addedById === viewerId,
        createdAt: i.createdAt.toISOString(),
      };
    }),
    recipientCount: c.members.filter((m) => m.role === "recipient").length,
    contributorCount: c.members.filter((m) => m.role === "contributor").length,
    people: showPeople
      ? c.members.map((m) => ({
          user: m.user,
          role: m.role,
          openedAt: m.openedAt?.toISOString() ?? null,
          ...(isOwner
            ? {
                deliveredAt: m.deliveredAt?.toISOString() ?? null,
                deliveryProblem: m.deliveryError && !m.deliveredAt ? m.deliveryError : null,
              }
            : {}),
        }))
      : [],
  };
}

/**
 * Opens capsules whose time has come and delivers them: the owner gets a
 * notification, and each invited person gets a notification plus a message
 * from the owner in their chat (when the chat rules allow it). Delivery to a
 * person is retried on later runs; after 5 failed tries the owner is told.
 * Safe to run from several servers at once: each capsule is claimed by one
 * update.
 */
export async function releaseDueCapsules(limit = 100) {
  const now = new Date();
  const due = await prisma.timeCapsule.findMany({
    where: { unlockAt: { lte: now }, unlockedAt: null },
    select: { id: true, ownerId: true, title: true },
    orderBy: { unlockAt: "asc" },
    take: limit,
  });
  let opened = 0;
  for (const c of due) {
    const claimed = await prisma.timeCapsule.updateMany({
      where: { id: c.id, unlockedAt: null },
      data: { unlockedAt: now },
    });
    if (claimed.count === 0) continue;
    opened++;
    await prisma.notification
      .create({ data: { recipientId: c.ownerId, type: "capsule", capsuleId: c.id, commentText: c.title } })
      .catch(() => {});
  }
  await deliverOpenedCapsules(limit);
  return opened;
}

async function deliverOpenedCapsules(limit: number) {
  const pending = await prisma.timeCapsule.findMany({
    where: { unlockedAt: { not: null }, deliveryDoneAt: null },
    select: {
      id: true,
      ownerId: true,
      title: true,
      owner: { select: { username: true } },
      members: {
        where: { deliveredAt: null, deliveryAttempts: { lt: CAPSULE_MAX_DELIVERY_ATTEMPTS } },
        select: { userId: true, deliveryAttempts: true, user: { select: { username: true } } },
      },
    },
    orderBy: { unlockedAt: "asc" },
    take: limit,
  });
  for (const c of pending) {
    for (const m of c.members) {
      // Claim this person's delivery so two servers don't both send it.
      const claim = await prisma.capsuleMember.updateMany({
        where: { capsuleId: c.id, userId: m.userId, deliveredAt: null, deliveryAttempts: m.deliveryAttempts },
        data: { deliveryAttempts: { increment: 1 } },
      });
      if (claim.count === 0) continue;
      try {
        const note = await deliverTo(c, m);
        await prisma.capsuleMember.update({
          where: { capsuleId_userId: { capsuleId: c.id, userId: m.userId } },
          data: { deliveredAt: new Date(), deliveryError: note },
        });
      } catch (err) {
        const attempts = m.deliveryAttempts + 1;
        await prisma.capsuleMember
          .update({
            where: { capsuleId_userId: { capsuleId: c.id, userId: m.userId } },
            data: { deliveryError: String((err as Error)?.message ?? err).slice(0, 200) },
          })
          .catch(() => {});
        if (attempts >= CAPSULE_MAX_DELIVERY_ATTEMPTS) {
          await prisma.notification
            .create({
              data: { recipientId: c.ownerId, type: "capsule_failed", capsuleId: c.id, commentText: `@${m.user.username}` },
            })
            .catch(() => {});
        }
      }
    }
    const left = await prisma.capsuleMember.count({
      where: { capsuleId: c.id, deliveredAt: null, deliveryAttempts: { lt: CAPSULE_MAX_DELIVERY_ATTEMPTS } },
    });
    if (left === 0) await prisma.timeCapsule.update({ where: { id: c.id }, data: { deliveryDoneAt: new Date() } });
  }
}

/**
 * Tells one person their capsule is open. Returns a note when part of it
 * couldn't happen for a lasting reason (blocked, chat closed), which isn't
 * retried; throws on errors worth retrying.
 */
async function deliverTo(
  c: { id: string; ownerId: string; title: string; owner: { username: string } },
  m: { userId: string; user: { username: string } },
): Promise<string | null> {
  const blocked = await prisma.blockedUser.findFirst({
    where: {
      OR: [
        { blockerId: c.ownerId, blockedId: m.userId },
        { blockerId: m.userId, blockedId: c.ownerId },
      ],
    },
    select: { id: true },
  });
  if (blocked) return "Not sent: one of you has blocked the other";

  await prisma.notification.create({
    data: { recipientId: m.userId, actorId: c.ownerId, type: "capsule", capsuleId: c.id, commentText: c.title },
  });

  // The capsule also arrives in the chat between owner and person.
  const gate = await getOrCreateDirectConversation(c.ownerId, m.user.username);
  if (!gate.ok) return `In their notifications only (${gate.reason})`;
  await prisma.message.create({
    data: { conversationId: gate.conversationId, senderId: c.ownerId, type: "capsule", text: c.title, capsuleId: c.id },
  });
  await afterMessageSent(gate.conversationId, c.ownerId);
  return null;
}
