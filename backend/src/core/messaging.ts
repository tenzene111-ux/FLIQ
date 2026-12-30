import { prisma } from "../prisma/client.js";
import { familyChatBlock, familyPairBlock, familyRules } from "./family.js";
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
  const family = await familyPairBlock(userId, other.id);
  if (family) return { ok: false, reason: family };

  let convo = await prisma.conversation.findFirst({
    where: {
      isGroup: false,
      isSaved: false,
      participants: { some: { userId } },
      AND: { participants: { some: { userId: other.id } } },
    },
  });

  if (!convo) {
    const [otherSettings, otherFamily] = await Promise.all([
      prisma.userSettings.findUnique({ where: { userId: other.id } }),
      familyRules(other.id),
    ]);
    if (otherSettings?.allowMessagesFrom === "none") {
      return { ok: false, reason: "This user isn't accepting messages right now" };
    }
    const isRequest =
      otherSettings?.allowMessagesFrom === "followers" || (otherFamily?.messagesFrom === "followers" && otherFamily.parentId !== userId)
        ? !(await prisma.follow.findUnique({ where: { followerId_followingId: { followerId: other.id, followingId: userId } } }))
        : false;

    convo = await prisma.conversation.create({
      data: { participants: { create: [{ userId }, { userId: other.id, isRequest }] } },
    });
  }

  return { ok: true, conversationId: convo.id };
}

export type InboxTab = "messages" | "requests" | "archived";

export function inboxTab(value: string | null | undefined): InboxTab {
  return value === "requests" || value === "archived" ? value : "messages";
}

/**
 * The inbox list. Pinned chats come first (most recently pinned on top),
 * then the rest by latest activity. Archived chats only show in the
 * "archived" tab; Saved Messages is the person's own private chat.
 */
export async function listConversations<S extends Record<string, boolean>>(userId: string, tab: InboxTab, userSelect: S) {
  const participations = await prisma.conversationParticipant.findMany({
    where: {
      userId,
      isRequest: tab === "requests",
      ...(tab === "requests" ? {} : { archived: tab === "archived" }),
    },
    include: {
      conversation: {
        include: {
          participants: { include: { user: { select: userSelect } } },
          messages: {
            where: notExpired(),
            orderBy: { createdAt: "desc" },
            take: 1,
            include: { sender: { select: { username: true } } },
          },
        },
      },
    },
    orderBy: { conversation: { updatedAt: "desc" } },
  });

  const sorted = [...participations].sort((a, b) => {
    const pa = a.pinnedAt?.getTime() ?? 0;
    const pb = b.pinnedAt?.getTime() ?? 0;
    if (pa || pb) return pb - pa;
    return 0;
  });

  return Promise.all(
    sorted.map(async (p) => {
      const c = p.conversation;
      const other = !c.isGroup && !c.isSaved ? c.participants.find((x) => x.userId !== userId)?.user : undefined;
      const otherId = other ? (other as unknown as { id: string }).id : null;
      const lastMessage = c.messages[0];
      const unreadCount = c.isSaved
        ? 0
        : await prisma.message.count({
            where: { conversationId: p.conversationId, senderId: { not: userId }, createdAt: { gt: p.lastReadAt }, isDeleted: false, ...notExpired() },
          });
      return {
        id: p.conversationId,
        isGroup: c.isGroup,
        isSaved: c.isSaved,
        isChannel: c.isChannel,
        name: c.isGroup ? c.name : c.isSaved ? "Saved Messages" : null,
        avatarUrl: c.isGroup ? c.avatarUrl : null,
        memberCount: c.isGroup ? c.participants.length : null,
        user: other ?? null,
        online: otherId ? await canShowOnlineStatus(otherId, userId) : false,
        lastMessage: lastMessage
          ? {
              text: lastMessage.isDeleted ? "Message deleted" : lastMessage.text,
              type: lastMessage.type,
              createdAt: lastMessage.createdAt,
              senderId: lastMessage.senderId,
              senderUsername: lastMessage.sender.username,
            }
          : null,
        unreadCount,
        muted: p.muted,
        pinned: p.pinnedAt != null,
        archived: p.archived,
        updatedAt: c.updatedAt,
      };
    })
  );
}

/**
 * Bookkeeping after someone sends a message: the chat moves to the top, the
 * sender has read it, and anyone who archived the chat without muting it
 * gets it back in their main list (like Telegram).
 */
export async function afterMessageSent(conversationId: string, senderId: string) {
  await prisma.conversation.update({ where: { id: conversationId }, data: { updatedAt: new Date() } });
  await prisma.conversationParticipant.update({
    where: { conversationId_userId: { conversationId, userId: senderId } },
    data: { lastReadAt: new Date() },
  });
  await prisma.conversationParticipant.updateMany({
    where: { conversationId, userId: { not: senderId }, archived: true, muted: false },
    data: { archived: false },
  });
}

/** The person's own "Saved Messages" chat, created the first time. */
export async function getOrCreateSavedConversation(userId: string): Promise<string> {
  const existing = await prisma.conversationParticipant.findFirst({
    where: { userId, conversation: { isSaved: true } },
    select: { conversationId: true },
  });
  if (existing) return existing.conversationId;
  const created = await prisma.conversation.create({
    data: { isSaved: true, participants: { create: [{ userId, role: "owner" }] } },
  });
  return created.id;
}

/**
 * Who may post and when a new message should disappear. In channels only
 * the owner and admins post; a chat's auto-delete timer sets expiresAt.
 */
export async function sendRules(conversationId: string, role: string, senderId: string): Promise<{ error: string | null; expiresAt: Date | null }> {
  const c = await prisma.conversation.findUnique({
    where: { id: conversationId },
    select: { isChannel: true, autoDeleteSeconds: true },
  });
  if (c?.isChannel && role === "member") return { error: "Only the channel's admins can post here", expiresAt: null };
  const family = await familyChatBlock(conversationId, senderId);
  if (family) return { error: family, expiresAt: null };
  const expiresAt = c?.autoDeleteSeconds ? new Date(Date.now() + c.autoDeleteSeconds * 1000) : null;
  return { error: null, expiresAt };
}

/** Messages that haven't disappeared yet (auto-delete timer). */
export function notExpired(now = new Date()) {
  return { OR: [{ expiresAt: null }, { expiresAt: { gt: now } }] };
}

/**
 * Wipes messages whose auto-delete time has passed (text and media are
 * removed for good; the rows stay so replies to them still work).
 */
export async function wipeExpiredMessages(conversationId?: string) {
  const res = await prisma.message.updateMany({
    where: { ...(conversationId ? { conversationId } : {}), expiresAt: { lte: new Date() }, isDeleted: false },
    data: { isDeleted: true, text: null, mediaUrl: null },
  });
  return res.count;
}

/**
 * Sends scheduled messages whose time has come. The AWS API runs this every
 * 30 seconds; opening a chat runs it for that chat too.
 */
export async function deliverDueScheduled(conversationId?: string) {
  const due = await prisma.scheduledMessage.findMany({
    where: { ...(conversationId ? { conversationId } : {}), sendAt: { lte: new Date() } },
    orderBy: { sendAt: "asc" },
    take: 100,
  });
  let sent = 0;
  for (const s of due) {
    // Claim it first so two servers never send the same message twice.
    const claimed = await prisma.scheduledMessage.deleteMany({ where: { id: s.id } });
    if (claimed.count === 0) continue;
    const member = await prisma.conversationParticipant.findUnique({
      where: { conversationId_userId: { conversationId: s.conversationId, userId: s.senderId } },
    });
    if (!member) continue;
    const rules = await sendRules(s.conversationId, member.role, s.senderId);
    if (rules.error) continue;
    await prisma.message.create({
      data: { conversationId: s.conversationId, senderId: s.senderId, type: "text", text: s.text, expiresAt: rules.expiresAt },
    });
    await afterMessageSent(s.conversationId, s.senderId);
    sent++;
  }
  return sent;
}
