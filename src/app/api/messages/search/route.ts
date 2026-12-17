import { NextRequest } from "next/server";
import { prisma } from "@/lib/db";
import { withAuth, jsonOk } from "@/lib/api";
import { PUBLIC_USER_SELECT } from "@/lib/auth";

/**
 * Searches the text of your messages, in every chat or one chat
 * (?conversationId=). Newest first, up to 50.
 */
export const GET = withAuth(async (req: NextRequest, { user }) => {
  const q = (req.nextUrl.searchParams.get("q") ?? "").trim();
  const conversationId = req.nextUrl.searchParams.get("conversationId");
  if (q.length < 2) return jsonOk({ results: [] });

  const mine = await prisma.conversationParticipant.findMany({
    where: { userId: user.id, ...(conversationId ? { conversationId } : {}) },
    select: { conversationId: true },
  });
  const messages = await prisma.message.findMany({
    where: {
      conversationId: { in: mine.map((m) => m.conversationId) },
      isDeleted: false,
      text: { contains: q, mode: "insensitive" },
    },
    include: {
      sender: { select: PUBLIC_USER_SELECT },
      conversation: {
        include: { participants: { where: { userId: { not: user.id } }, take: 1, include: { user: { select: PUBLIC_USER_SELECT } } } },
      },
    },
    orderBy: { createdAt: "desc" },
    take: 50,
  });

  return jsonOk({
    results: messages.map((m) => ({
      messageId: m.id,
      conversationId: m.conversationId,
      text: m.text,
      createdAt: m.createdAt.toISOString(),
      sender: m.sender,
      chatName: m.conversation.isSaved
        ? "Saved Messages"
        : m.conversation.isGroup
          ? m.conversation.name
          : m.conversation.participants[0]?.user.displayName || m.conversation.participants[0]?.user.username || "",
    })),
  });
});
