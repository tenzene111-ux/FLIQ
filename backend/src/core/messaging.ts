import { prisma } from "../prisma/client.js";
import { getLastSeen, isOnline, isRecent } from "./presence.js";

export type ConversationGate = { ok: true; conversationId: string } | { ok: false; reason: string };

/**
 * Respects the target's "Show activity status" privacy setting, and — if the
 * target has restricted the viewer — hides it from that viewer specifically
 * even though everyone else still sees it (real Restrict behavior).
 */
export async function canShowOnlineStatus(targetUserId: string, viewerId?: string | null): Promise<boolean> {
  if (!(await isOnline(targetUserId))) return false;
  const settings = await prisma.userSettings.findUnique({ where: { userId: targetUserId } });
  if (!(settings?.showActivityStatus ?? true)) return false;
  if (viewerId) {
    const restricted = await prisma.restrictedUser.findUnique({
      where: { userId_restrictedId: { userId: targetUserId, restrictedId: viewerId } },
    });
    if (restricted) return false;
  }
  return true;
}

/**
 * "Online" or "last seen <time>" for a chat header, like Telegram. Hidden
 * (both null/false) when the person turned off activity status or
 * restricted the viewer.
 */
export async function activityStatus(
  targetUserId: string,
  viewerId: string,
): Promise<{ online: boolean; lastSeenAt: string | null }> {
  const hidden = { online: false, lastSeenAt: null };
  const lastSeen = await getLastSeen(targetUserId);
  if (!lastSeen) return hidden;
  const [settings, restricted] = await Promise.all([
    prisma.userSettings.findUnique({ where: { userId: targetUserId } }),
    prisma.restrictedUser.findUnique({
      where: { userId_restrictedId: { userId: targetUserId, restrictedId: viewerId } },
    }),
  ]);
  if (!(settings?.showActivityStatus ?? true) || restricted) return hidden;
  return { online: isRecent(lastSeen), lastSeenAt: new Date(lastSeen).toISOString() };
}

/**
 * Read receipts are mutual, like most messaging apps: if either side has
 * turned them off, neither side sees "Seen" status for the other. A
 * restriction in either direction also hides it, same as online status.
 */
export async function canShowReadReceipts(userIdA: string, userIdB: string): Promise<boolean> {
  const [a, b, restrictedAB, restrictedBA] = await Promise.all([
    prisma.userSettings.findUnique({ where: { userId: userIdA } }),
    prisma.userSettings.findUnique({ where: { userId: userIdB } }),
    prisma.restrictedUser.findUnique({ where: { userId_restrictedId: { userId: userIdA, restrictedId: userIdB } } }),
    prisma.restrictedUser.findUnique({ where: { userId_restrictedId: { userId: userIdB, restrictedId: userIdA } } }),
  ]);
  if (restrictedAB || restrictedBA) return false;
  return (a?.readReceipts ?? true) && (b?.readReceipts ?? true);
}

/**
 * Finds or creates the 1:1 conversation between two users, applying the same
 * privacy rules everywhere a DM can originate from (composer, share sheet):
 * blocked users can't reach each other, and a recipient who only accepts
 * messages from followers gets a request instead of an active conversation.
 */
export async function getOrCreateDirectConversation(userId: string, otherUsername: string): Promise<ConversationGate> {
  const other = await prisma.user.findUnique({ where: { username: otherUsername.toLowerCase() } });
  if (!other) return { ok: false, reason: "User not found" };
  if (other.id === userId) return { ok: false, reason: "You can't message yourself" };

  const blocked = await prisma.blockedUser.findFirst({
    where: {
      OR: [
        { blockerId: userId, blockedId: other.id },
        { blockerId: other.id, blockedId: userId },
      ],
    },
  });
  if (blocked) return { ok: false, reason: "You can't message this user" };

  let convo = await prisma.conversation.findFirst({
    where: {
      isGroup: false,
      participants: { some: { userId } },
      AND: { participants: { some: { userId: other.id } } },
    },
  });

  if (!convo) {
    const otherSettings = await prisma.userSettings.findUnique({ where: { userId: other.id } });
    if (otherSettings?.allowMessagesFrom === "none") {
      return { ok: false, reason: "This user isn't accepting messages right now" };
    }
    const isRequest =
      otherSettings?.allowMessagesFrom === "followers"
        ? !(await prisma.follow.findUnique({ where: { followerId_followingId: { followerId: other.id, followingId: userId } } }))
        : false;

    convo = await prisma.conversation.create({
      data: { participants: { create: [{ userId }, { userId: other.id, isRequest }] } },
    });
  }

  return { ok: true, conversationId: convo.id };
}
