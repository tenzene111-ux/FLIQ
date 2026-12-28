// Family Pairing: what a parent decided for a teen's account, and the checks
// that apply it. Search, messages, the private account and blocked words are
// held here on the server. The time limits are held by the phone app, which
// also reports the time used (src/lib/family-handlers.ts).
import { prisma } from "../prisma/client.js";

export const MESSAGES_OFF = "Your parent turned off messages";
const THEIR_MESSAGES_OFF = "This user isn't accepting messages right now";

/** A pairing that still counts: a teen who leaves keeps the rules for 48 hours. */
export const activeLink = () => ({ OR: [{ endsAt: null }, { endsAt: { gt: new Date() } }] });

/** The rules a parent set for this account, or null when nobody has. */
export async function familyRules(userId: string) {
  return prisma.familyLink.findFirst({ where: { teenId: userId, ...activeLink() } });
}

/** Which of these people have messages turned off by a parent. */
export async function messagesOff(userIds: string[]) {
  if (!userIds.length) return new Set<string>();
  const links = await prisma.familyLink.findMany({
    where: { teenId: { in: userIds }, messagesFrom: "none", ...activeLink() },
    select: { teenId: true },
  });
  return new Set(links.map((l) => l.teenId));
}

/**
 * Why [senderId] can't message [otherId], or null. With messages off, only the
 * parent and the teen can still write to each other.
 */
export async function familyPairBlock(senderId: string, otherId: string) {
  const links = await prisma.familyLink.findMany({
    where: { teenId: { in: [senderId, otherId] }, messagesFrom: "none", ...activeLink() },
    select: { teenId: true, parentId: true },
  });
  for (const l of links) {
    if (l.teenId === senderId && l.parentId !== otherId) return MESSAGES_OFF;
    if (l.teenId === otherId && l.parentId !== senderId) return THEIR_MESSAGES_OFF;
  }
  return null;
}

/** The same for an existing chat. In a group, only the teen is held back. */
export async function familyChatBlock(conversationId: string, senderId: string) {
  const chat = await prisma.conversation.findUnique({
    where: { id: conversationId },
    select: { isGroup: true, isSaved: true, participants: { select: { userId: true }, where: { userId: { not: senderId } }, take: 2 } },
  });
  if (!chat || chat.isSaved) return null;
  if (chat.isGroup) return (await messagesOff([senderId])).size ? MESSAGES_OFF : null;
  const other = chat.participants[0]?.userId;
  return other ? familyPairBlock(senderId, other) : null;
}
