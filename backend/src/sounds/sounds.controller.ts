import { Controller, Delete, Get, Param, Post, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, currentUser, requireUser } from '../auth/session.js';
import { checkRateLimit } from '../common/http.js';
import { getSound, listSounds, setSoundSaved, soundListOptions } from '../core/sound-handlers.js';
import { send } from '../future/reply.js';

// The sound library and Favorites. The request handlers are the website's
// own (src/lib/sound-handlers.ts, copied to core/), so both answer alike.
// Uploading a sound (POST /api/sounds) still goes to the website.

@Controller('sounds')
export class SoundsController {
  @Get()
  async list(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const viewer = await currentUser(req);
    const query = new URL(req.originalUrl, 'http://api').searchParams;
    return send(res, await listSounds(viewer?.id ?? null, soundListOptions(query)));
  }

  @Get(':id')
  async get(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const viewer = await currentUser(req);
    return send(res, await getSound(viewer?.id ?? null, id));
  }

  @Post(':id/save')
  async save(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    if (!(await checkRateLimit(req, `sound-save:${user.id}`, 300, 60 * 60 * 1000))) apiError('Slow down a little.', 429);
    return send(res, await setSoundSaved(user.id, id, true));
  }

  @Delete(':id/save')
  async unsave(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await setSoundSaved(user.id, id, false));
  }
}
