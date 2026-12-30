import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk } from "@/lib/api";
import { isInBattle } from "@/lib/pk";

// Other hosts the caller can challenge: LIVE right now in a phone-app video
// room, and not already in a battle.
export const GET = withAuth(async (_req, { user }) => {
  const mine = await prisma.liveStream.findFirst({ where: { userId: user.id, status: "live", videoProvider: "agora", roomType: "video" } });
  if (!mine) return jsonError("Go LIVE in a video room from the app first", 400);

  const blocks = await prisma.blockedUser.findMany({ where: { OR: [{ blockerId: user.id }, { blockedId: user.id }] }, select: { blockerId: true, blockedId: true } });
  const blockedIds = blocks.map((b) => (b.blockerId === user.id ? b.blockedId : b.blockerId));
  const rooms = await prisma.liveStream.findMany({
    where: { status: "live", videoProvider: "agora", roomType: "video", userId: { notIn: [user.id, ...blockedIds] } },
    include: { user: { select: { id: true, username: true, displayName: true, avatarUrl: true } } },
    orderBy: { viewerCount: "desc" },
    take: 30,
  });
  const free = [];
  for (const r of rooms) if (!(await isInBattle(r.id))) free.push({ roomId: r.id, title: r.title, viewerCount: r.viewerCount, host: r.user });
  return jsonOk({ rooms: free });
});
