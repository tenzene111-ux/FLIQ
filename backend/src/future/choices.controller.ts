import { Body, Controller, Delete, Get, Param, Post, Put, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, currentUser, requireUser } from '../auth/session.js';
import { checkRateLimit } from '../common/http.js';
import { getStory, getStoryAnalytics, pickChoice, removeStory, saveProgress, saveStory } from '../core/choice-handlers.js';
import { send } from './reply.js';

// FLIQ CHOICE (interactive stories). The request handlers are the website's
// own (src/lib/choice-handlers.ts, copied to core/), so both answer alike.

@Controller('videos/:id/choices')
export class ChoicesController {
  @Get()
  async get(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const viewer = await currentUser(req);
    return send(res, await getStory(viewer?.id ?? null, id));
  }

  @Put()
  async save(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    if (!(await checkRateLimit(req, `choice-save:${user.id}`, 60, 60 * 60 * 1000))) {
      apiError("You're saving too fast. Try again in a bit.", 429);
    }
    return send(res, await saveStory(user.id, id, body ?? null));
  }

  @Delete()
  async remove(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await removeStory(user.id, id));
  }

  @Post('pick')
  async pick(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    if (!(await checkRateLimit(req, `choice-pick:${user.id}`, 300, 60 * 60 * 1000))) apiError('Slow down a little.', 429);
    return send(res, await pickChoice(user.id, id, body ?? null));
  }

  @Post('progress')
  async progress(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    return send(res, await saveProgress(user.id, id, body ?? null));
  }

  @Get('analytics')
  async analytics(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await getStoryAnalytics(user.id, id));
  }
}
