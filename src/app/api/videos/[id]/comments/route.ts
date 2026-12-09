import { z } from "zod";
import { prisma } from "@/lib/db";
import { getCurrentUser } from "@/lib/auth";
import { jsonError, jsonOk, withErrorHandling, withAuth, checkRateLimit } from "@/lib/api";
import { checkPost, autoReport, blockedMessage } from "@/lib/moderation";
import { commentInclude, serializeComment } from "@/lib/serialize";
import { extractMentions } from "@/lib/utils";

export const GET = withErrorHandling<{ id: string }>(async (req, { params }) => {
  const viewer = await getCurrentUser();
  const parentId = req.nextUrl.searchParams.get("parentId");

  const [video, comments] = await Promise.all([
    prisma.video.findUnique({ where: { id: params.id }, select: { userId: true } }),
    prisma.comment.findMany({
      where: { videoId: params.id, parentId: parentId || null, isHidden: false },
      include: commentInclude(viewer?.id),
      orderBy: [{ isPinned: "desc" }, { createdAt: "asc" }],
    }),
  ]);

  // A restricted commenter's replies stay visible to the video owner and to
  // the commenter themselves, but are hidden from everyone else — same
  // "shadow" behavior as real Restrict features, without blocking them outright.
  let hiddenAuthorIds = new Set<string>();
  if (video && viewer?.id !== video.userId) {
    const restricted = await prisma.restrictedUser.findMany({ where: { userId: video.userId }, select: { restrictedId: true } });
    hiddenAuthorIds = new Set(restricted.map((r) => r.restrictedId).filter((id) => id !== viewer?.id));
  }

  const visible = comments.filter((c) => !hiddenAuthorIds.has(c.userId));
  return jsonOk({ comments: visible.map(serializeComment) });
});

const schema = z.object({ text: z.string().min(1).max(500), parentId: z.string().optional().nullable() });

export const POST = withAuth<{ id: string }>(async (req, { user, params }) => {
  const video = await prisma.video.findUnique({ where: { id: params.id } });
  if (!video) return jsonError("Video not found", 404);
  if (!video.allowComments) return jsonError("Comments are turned off for this video", 403);

  const body = await req.json().catch(() => null);
  const parsed = schema.safeParse(body);
  if (!parsed.success) return jsonError("Write something first", 422);

  if (!(await checkRateLimit(req, `comment:${user.id}`, 15, 60_000))) return jsonError("You're commenting too fast. Take a short break.", 429);
  const recent = await prisma.comment.findMany({
    where: { userId: user.id, createdAt: { gte: new Date(Date.now() - 10 * 60_000) } },
    select: { text: true },
    take: 30,
  });
  const verdict = await checkPost(parsed.data.text, user, recent.map((c) => c.text));
  if (verdict.verdict === "block") return jsonError(blockedMessage(verdict), 422);

  const comment = await prisma.comment.create({
    data: { videoId: video.id, userId: user.id, text: parsed.data.text, parentId: parsed.data.parentId || null },
    include: commentInclude(user.id),
  });
  if (verdict.verdict === "review") {
    await autoReport({ targetType: "comment", commentId: comment.id, videoId: video.id, reportedUserId: user.id, verdict });
  }

  if (video.userId !== user.id) {
    await prisma.notification.create({
      data: { recipientId: video.userId, actorId: user.id, type: "comment", videoId: video.id, commentText: parsed.data.text },
    });
  }

  const mentions = extractMentions(parsed.data.text);
  if (mentions.length) {
    const mentioned = await prisma.user.findMany({ where: { username: { in: mentions } } });
    for (const m of mentioned) {
      if (m.id === user.id) continue;
      await prisma.notification.create({
        data: { recipientId: m.id, actorId: user.id, type: "mention", videoId: video.id, commentText: parsed.data.text },
      });
    }
  }

  return jsonOk({ comment: serializeComment(comment) }, 201);
});
