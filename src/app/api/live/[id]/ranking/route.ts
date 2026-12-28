import type { NextRequest } from "next/server";
import { prisma } from "@/lib/db";
import { eventRoomBlock } from "@/lib/eventverse";
import { jsonError, jsonOk, withAuth } from "@/lib/api";
import { giftRanking } from "@/lib/live-gifts";

// The gift ranking everyone in the room can open: ?period=live (default) or week.
export const GET = withAuth<{ id: string }>(async (req: NextRequest, { user, params }) => {
  const eventBlock = await eventRoomBlock(params.id, user.id);
  if (eventBlock) return jsonError(eventBlock, 403);
  const stream = await prisma.liveStream.findUnique({ where: { id: params.id }, select: { id: true, userId: true } });
  if (!stream) return jsonError("Live stream not found", 404);
  return jsonOk(await giftRanking(stream, user.id, req.nextUrl.searchParams.get("period") === "week" ? "week" : "live"));
});
