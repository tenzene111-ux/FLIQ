import { NextRequest } from "next/server";
import { prisma } from "@/lib/db";
import { withAdmin, jsonOk } from "@/lib/api";

// Review queue: most severe first (auto-detected harmful content and things
// already hidden by repeated reports), one card per reported item with how
// many reports it has.
export const GET = withAdmin(async (req: NextRequest) => {
  const status = req.nextUrl.searchParams.get("status") || "pending";

  const reports = await prisma.report.findMany({
    where: { status },
    include: {
      reporter: { select: { username: true, displayName: true, avatarUrl: true } },
      reportedUser: { select: { username: true, displayName: true, avatarUrl: true } },
      video: { select: { id: true, caption: true, thumbnailUrl: true, status: true } },
      comment: { select: { id: true, text: true, isHidden: true, isDeleted: true } },
      message: { select: { id: true, text: true } },
    },
    orderBy: [{ severity: "desc" }, { createdAt: "desc" }],
    take: 300,
  });

  const keyOf = (r: (typeof reports)[number]) =>
    `${r.targetType}:${r.videoId ?? r.commentId ?? r.messageId ?? r.liveStreamId ?? r.liveCommentId ?? r.reportedUserId ?? r.id}`;
  const groups = new Map<string, (typeof reports)[number][]>();
  for (const r of reports) {
    const k = keyOf(r);
    if (!groups.has(k)) groups.set(k, []);
    groups.get(k)!.push(r);
  }
  const items = [...groups.values()].slice(0, 100).map((group) => ({
    ...group[0],
    reportIds: group.map((r) => r.id),
    reportCount: group.length,
    reasons: [...new Set(group.map((r) => r.reason))],
    auto: group.some((r) => r.source === "auto"),
  }));

  return jsonOk({ reports: items });
});
