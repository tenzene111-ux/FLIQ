import { Body, Controller, Delete, Get, HttpCode, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { z } from 'zod';
import { prisma } from '../prisma/client.js';
import { apiError, currentUser, requireUser } from '../auth/session.js';
import { checkRateLimit, extractMentions, queryParam } from '../common/http.js';
import { checkPost, autoReport, blockedMessage } from '../core/moderation.js';
import { commentMatchesFilter, parseKeywordList } from '../core/ranking.js';
import { checkCommentMedia, commentSchema, commentSummary } from '../core/comment-media.js';
import { commentInclude, serializeComment } from '../core/serialize.js';

// Ports of the website's /api/videos/[id]/{like,view,share,comments} routes,
// with the same rules and the same responses.

const viewSchema = z.object({ watchSeconds: z.number().min(0).max(3600).default(0), completed: z.boolean().default(false) });
const shareSchema = z.object({ target: z.enum(['link', 'external']).default('link') });

@Controller('videos/:id')
export class VideosController {
  @Post('like')
  @HttpCode(200)
  async like(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    const video = await prisma.video.findUnique({ where: { id } });
    if (!video) apiError('Video not found', 404);

    await prisma.like.upsert({
      where: { userId_videoId: { userId: user.id, videoId: video.id } },
      create: { userId: user.id, videoId: video.id },
      update: {},
    });
    if (video.userId !== user.id) {
      await prisma.notification.create({
        data: { recipientId: video.userId, actorId: user.id, type: 'like', videoId: video.id },
      });
    }
    return { liked: true };
  }

  @Delete('like')
  async unlike(@Req() req: Request, @Param('id') id: string) {
    const user = await requireUser(req);
    await prisma.like.delete({ where: { userId_videoId: { userId: user.id, videoId: id } } }).catch(() => {});
    return { liked: false };
  }

  @Post('view')
  @HttpCode(200)
  async view(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const video = await prisma.video.findUnique({ where: { id } });
    if (!video) apiError('Video not found', 404);

    const parsed = viewSchema.safeParse(body ?? {});
    const data = parsed.success ? parsed.data : { watchSeconds: 0, completed: false };

    const viewer = await currentUser(req);
    await prisma.videoView.create({
      data: { videoId: video.id, userId: viewer?.id, watchSeconds: data.watchSeconds, completed: data.completed },
    });

    const watched = Math.min(data.watchSeconds, Math.max(video.duration, 1) * 3);
    const completed = data.completed ? 1 : 0;
    const updated = await prisma.$executeRaw`
      UPDATE "VideoAnalytics" SET
        "avgWatchSeconds" = ("avgWatchSeconds" * "views" + ${watched}) / ("views" + 1),
        "completionRate" = ("completionRate" * "views" + ${completed}) / ("views" + 1),
        "views" = "views" + 1
      WHERE "videoId" = ${video.id}`;
    if (viewer?.id !== video.userId) {
      await prisma.$executeRaw`
        UPDATE "Promotion" SET
          "deliveredViews" = "deliveredViews" + 1,
          "status" = CASE WHEN "deliveredViews" + 1 >= "targetViews" THEN 'completed' ELSE "status" END,
          "completedAt" = CASE WHEN "deliveredViews" + 1 >= "targetViews" THEN NOW() ELSE "completedAt" END
        WHERE "videoId" = ${video.id} AND "status" = 'active'`;
    }
    if (updated === 0) {
      await prisma.videoAnalytics
        .create({ data: { videoId: video.id, views: 1, avgWatchSeconds: watched, completionRate: completed } })
        .catch(() => {});
    }
    return { ok: true };
  }

  @Post('share')
  @HttpCode(200)
  async share(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const video = await prisma.video.findUnique({ where: { id } });
    if (!video) apiError('Video not found', 404);

    const parsed = shareSchema.safeParse(body ?? {});
    const target = parsed.success ? parsed.data.target : 'link';
    await prisma.share.create({ data: { userId: user.id, videoId: video.id, target } });
    if (video.userId !== user.id) {
      await prisma.notification.create({ data: { recipientId: video.userId, actorId: user.id, type: 'share', videoId: video.id } });
    }
    return { ok: true, link: `/video/${video.id}` };
  }

  @Get('comments')
  async comments(@Req() req: Request, @Param('id') id: string) {
    const viewer = await currentUser(req);
    const parentId = queryParam(req, 'parentId');

    const [video, comments] = await Promise.all([
      prisma.video.findUnique({ where: { id }, select: { userId: true } }),
      prisma.comment.findMany({
        where: { videoId: id, parentId: parentId || null, isHidden: false },
        include: commentInclude(viewer?.id),
        orderBy: [{ isPinned: 'desc' }, { createdAt: 'asc' }],
      }),
    ]);

    let hiddenAuthorIds = new Set<string>();
    if (video && viewer?.id !== video.userId) {
      const restricted = await prisma.restrictedUser.findMany({ where: { userId: video.userId }, select: { restrictedId: true } });
      hiddenAuthorIds = new Set(restricted.map((r) => r.restrictedId).filter((rid) => rid !== viewer?.id));
    }
    // The creator's comment filters (same as the website).
    let filters: string[] = [];
    if (video && viewer?.id !== video.userId) {
      const s = await prisma.userSettings.findUnique({ where: { userId: video.userId }, select: { commentFilters: true } });
      filters = parseKeywordList(s?.commentFilters);
    }
    const visible = comments.filter(
      (c) => !hiddenAuthorIds.has(c.userId) && (c.userId === viewer?.id || !commentMatchesFilter(c.text, filters)),
    );
    return { comments: visible.map(serializeComment) };
  }

  @Post('comments')
  @HttpCode(201)
  async comment(@Req() req: Request, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    const video = await prisma.video.findUnique({ where: { id } });
    if (!video) apiError('Video not found', 404);
    if (!video.allowComments) apiError('Comments are turned off for this video', 403);

    const parsed = commentSchema.safeParse(body);
    if (!parsed.success) apiError('Write something first', 422);

    if (!(await checkRateLimit(req, `comment:${user.id}`, 15, 60_000))) apiError("You're commenting too fast. Take a short break.", 429);
    const recent = await prisma.comment.findMany({
      where: { userId: user.id, createdAt: { gte: new Date(Date.now() - 10 * 60_000) } },
      select: { text: true },
      take: 30,
    });
    const verdict = await checkPost(parsed.data.text, user, recent.map((c) => c.text));
    if (verdict.verdict === 'block') apiError(blockedMessage(verdict), 422);

    const media = await checkCommentMedia(user.id, parsed.data);
    if ('error' in media) apiError(media.error, 422);

    const comment = await prisma.comment.create({
      data: { videoId: video.id, userId: user.id, text: parsed.data.text, photoUrl: media.photoUrl, sticker: media.sticker, parentId: parsed.data.parentId || null },
      include: commentInclude(user.id),
    });
    for (const v of [verdict, media.verdict]) {
      if (v.verdict === 'review') {
        await autoReport({ targetType: 'comment', commentId: comment.id, videoId: video.id, reportedUserId: user.id, verdict: v });
      }
    }
    if (video.userId !== user.id) {
      await prisma.notification.create({
        data: { recipientId: video.userId, actorId: user.id, type: 'comment', videoId: video.id, commentText: commentSummary(parsed.data) },
      });
    }
    const mentions = extractMentions(parsed.data.text);
    if (mentions.length) {
      const mentioned = await prisma.user.findMany({ where: { username: { in: mentions } } });
      for (const m of mentioned) {
        if (m.id === user.id) continue;
        await prisma.notification.create({
          data: { recipientId: m.id, actorId: user.id, type: 'mention', videoId: video.id, commentText: parsed.data.text },
        });
      }
    }
    return { comment: serializeComment(comment) };
  }
}
