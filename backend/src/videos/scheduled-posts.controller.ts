import { All, Controller, Param, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { requireUser } from '../auth/session.js';
import { scheduledPosts } from '../core/scheduled-posts.js';
import { send } from '../future/reply.js';

// Your posts waiting to go out. The handlers are the website's own
// (src/lib/scheduled-posts.ts, copied to core/); main.ts runs the timer that
// publishes them.

const segments = (p: unknown): string[] => (Array.isArray(p) ? p.map(String) : typeof p === 'string' && p ? p.split('/') : []);

@Controller()
export class ScheduledPostsController {
  @All(['scheduled-posts', 'scheduled-posts/*path'])
  async handle(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('path') raw: unknown) {
    const user = await requireUser(req);
    return send(res, await scheduledPosts(req.method, segments(raw), user.id, req.body ?? null));
  }
}
