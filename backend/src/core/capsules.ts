import { prisma } from "../prisma/client.js";

// FLIQ FUTURE: time capsules. A capsule's note and media stay hidden from
// everyone, its owner included, until its unlock time. Shared with the AWS
// API (backend/src/core/capsules.ts), which opens due capsules every 30 s.

export const CAPSULE_AUDIENCES = ["self", "people", "followers", "public"] as const;
export type CapsuleAudience = (typeof CAPSULE_AUDIENCES)[number];

/** Earliest and latest unlock time allowed when a capsule is made. */
export const CAPSULE_MIN_LEAD_MS = 60 * 60 * 1000; // 1 hour
export const CAPSULE_MAX_LEAD_MS = 25 * 365 * 24 * 60 * 60 * 1000; // 25 years
export const CAPSULE_MAX_RECIPIENTS = 20;

const OWNER_SELECT = { id: true, username: true, displayName: true, avatarUrl: true, isVerified: true } as const;

export const CAPSULE_INCLUDE = {
  owner: { select: OWNER_SELECT },
  _count: { select: { recipients: true } },
} as const;

type CapsuleRow = {
  id: string;
  ownerId: string;
  title: string;
  note: string | null;
  mediaUrl: string | null;
  mediaType: string | null;
  audience: string;
  unlockAt: Date;
  unlockedAt: Date | null;
  createdAt: Date;
  owner: { id: string; username: string; displayName: string; avatarUrl: string | null; isVerified: boolean };
  _count: { recipients: number };
};

export function isCapsuleOpen(c: { unlockAt: Date }, now = new Date()) {
  return c.unlockAt.getTime() <= now.getTime();
}

/**
 * Whether [viewerId] may see this capsule at all (locked or open).
 * self: only the owner. people: owner + chosen people. followers: owner,
 * chosen people and accepted followers. public: everyone signed in.
 */
export async function canSeeCapsule(
  c: { id: string; ownerId: string; audience: string },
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
  if (c.audience === "public") return true;
  if (c.audience === "self") return false;
  const named = await prisma.capsuleRecipient.findUnique({
    where: { capsuleId_userId: { capsuleId: c.id, userId: viewerId } },
    select: { userId: true },
  });
  if (named) return true;
  if (c.audience !== "followers") return false;
  const follows = await prisma.follow.findFirst({
    where: { followerId: viewerId, followingId: c.ownerId, status: "accepted" },
    select: { id: true },
  });
  return Boolean(follows);
}

/** The capsule as the app sees it: the note and media only once it's open. */
export function serializeCapsule(c: CapsuleRow, viewerId: string, now = new Date()) {
  const open = isCapsuleOpen(c, now);
  return {
    id: c.id,
    title: c.title,
    audience: c.audience,
    unlockAt: c.unlockAt.toISOString(),
    createdAt: c.createdAt.toISOString(),
    locked: !open,
    isMine: c.ownerId === viewerId,
    recipientCount: c._count.recipients,
    hasMedia: Boolean(c.mediaUrl),
    owner: c.owner,
    note: open ? c.note : null,
    mediaUrl: open ? c.mediaUrl : null,
    mediaType: open ? c.mediaType : null,
  };
}

/**
 * Opens capsules whose time has come and tells the owner and the chosen
 * people (the notification also pushes to their phones). Safe to run from
 * several servers at once: each capsule is claimed by one update.
 */
export async function releaseDueCapsules(limit = 100) {
  const now = new Date();
  const due = await prisma.timeCapsule.findMany({
    where: { unlockAt: { lte: now }, unlockedAt: null },
    select: { id: true, ownerId: true, title: true, recipients: { select: { userId: true } } },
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
    await prisma.notification.createMany({
      data: [
        { recipientId: c.ownerId, type: "capsule", capsuleId: c.id, commentText: c.title },
        ...c.recipients
          .filter((r) => r.userId !== c.ownerId)
          .map((r) => ({
            recipientId: r.userId,
            actorId: c.ownerId,
            type: "capsule",
            capsuleId: c.id,
            commentText: c.title,
          })),
      ],
    });
  }
  return opened;
}
