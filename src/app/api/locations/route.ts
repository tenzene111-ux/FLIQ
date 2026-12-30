import { prisma } from "@/lib/db";
import { getCurrentUser } from "@/lib/auth";
import { jsonError, jsonOk, withErrorHandling } from "@/lib/api";
import { videoInclude, serializeVideo } from "@/lib/serialize";
import { getFollowingIdSet } from "@/lib/social";

/** Public videos tagged with the same place, newest first. GET ?name=Thimphu */
export const GET = withErrorHandling(async (req) => {
  const name = (req.nextUrl.searchParams.get("name") ?? "").trim().slice(0, 100);
  if (!name) return jsonError("Pick a place", 400);

  const viewer = await getCurrentUser();
  const followingIds = await getFollowingIdSet(viewer?.id);
  const videos = await prisma.video.findMany({
    where: {
      status: "published",
      privacy: "everyone",
      location: { equals: name, mode: "insensitive" },
    },
    include: videoInclude(viewer?.id),
    orderBy: { createdAt: "desc" },
    take: 60,
  });
  return jsonOk({ location: { name, videoCount: videos.length }, videos: videos.map((v) => serializeVideo(v, followingIds)) });
});
