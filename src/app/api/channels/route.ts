import { NextRequest } from "next/server";
import { prisma } from "@/lib/db";
import { withAuth, jsonOk } from "@/lib/api";

/** Finds channels by name (?q=), biggest first. */
export const GET = withAuth(async (req: NextRequest, { user }) => {
  const q = (req.nextUrl.searchParams.get("q") ?? "").trim();
  const channels = await prisma.conversation.findMany({
    where: { isChannel: true, ...(q ? { name: { contains: q, mode: "insensitive" } } : {}) },
    include: { _count: { select: { participants: true } }, participants: { where: { userId: user.id }, select: { id: true } } },
    orderBy: { participants: { _count: "desc" } },
    take: 30,
  });
  return jsonOk({
    channels: channels.map((c) => ({
      id: c.id,
      name: c.name,
      description: c.description,
      avatarUrl: c.avatarUrl,
      subscriberCount: c._count.participants,
      joined: c.participants.length > 0,
    })),
  });
});
