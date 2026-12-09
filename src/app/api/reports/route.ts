import { z } from "zod";
import { prisma } from "@/lib/db";
import { withAuth, jsonError, jsonOk, checkRateLimit } from "@/lib/api";
import { logLiveEvent } from "@/lib/live-events";
import { AUTO_HIDE_REPORTERS } from "@/lib/moderation";

const schema = z.object({
  targetType: z.enum(["video", "user", "comment", "message", "live", "live_comment"]),
  targetId: z.string(),
  reason: z.enum(["spam", "harassment", "violence", "hate", "sexual", "dangerous", "copyright", "scam", "other"]),
  details: z.string().max(500).optional(),
});

// The most harmful reasons jump the review queue.
const SEVERITY: Record<string, number> = { sexual: 2, violence: 2, dangerous: 2, hate: 2, harassment: 1, scam: 1, spam: 1, copyright: 1, other: 1 };

export const POST = withAuth(async (req, { user }) => {
  if (!(await checkRateLimit(req, `report:${user.id}`, 20, 60_000))) return jsonError("Too many reports at once. Try again in a minute.", 429);
  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError("Invalid report", 422);
  const { targetType, targetId, reason, details } = parsed.data;

  const target = {
    videoId: targetType === "video" ? targetId : undefined,
    reportedUserId: targetType === "user" ? targetId : undefined,
    commentId: targetType === "comment" ? targetId : undefined,
    messageId: targetType === "message" ? targetId : undefined,
    liveStreamId: targetType === "live" ? targetId : undefined,
    liveCommentId: targetType === "live_comment" ? targetId : undefined,
  };

  // One open report per person per thing: repeat taps don't flood the queue.
  const existing = await prisma.report.findFirst({
    where: { reporterId: user.id, targetType, status: { not: "resolved" }, ...target },
    select: { id: true },
  });
  if (existing) return jsonOk({ ok: true, duplicate: true });

  // Who owns the reported thing, so the queue shows it and repeat offenders stand out.
  let reportedUserId = target.reportedUserId;
  if (!reportedUserId && target.videoId) reportedUserId = (await prisma.video.findUnique({ where: { id: target.videoId }, select: { userId: true } }))?.userId;
  if (!reportedUserId && target.commentId) reportedUserId = (await prisma.comment.findUnique({ where: { id: target.commentId }, select: { userId: true } }))?.userId;

  await prisma.report.create({
    data: { reporterId: user.id, targetType, reason, details, severity: SEVERITY[reason] ?? 1, ...target, reportedUserId },
  });

  if (targetType === "live") {
    await logLiveEvent(targetId, "LIVE_REPORTED", user.id);
  }

  // Several different people reporting the same video or comment hides it
  // right away until a moderator looks at it.
  if (targetType === "video" || targetType === "comment") {
    const reporters = await prisma.report.findMany({
      where: { ...(targetType === "video" ? { videoId: targetId } : { commentId: targetId }), targetType, status: { not: "resolved" }, reporterId: { not: null } },
      distinct: ["reporterId"],
      select: { id: true },
    });
    if (reporters.length >= AUTO_HIDE_REPORTERS) {
      const hidden =
        targetType === "video"
          ? await prisma.video.updateMany({ where: { id: targetId, status: "published" }, data: { status: "removed" } })
          : await prisma.comment.updateMany({ where: { id: targetId, isHidden: false }, data: { isHidden: true } });
      if (hidden.count > 0) {
        await prisma.report.updateMany({
          where: { ...(targetType === "video" ? { videoId: targetId } : { commentId: targetId }), status: { not: "resolved" } },
          data: { autoAction: "hidden", severity: 3 },
        });
      }
    }
  }

  return jsonOk({ ok: true });
});
