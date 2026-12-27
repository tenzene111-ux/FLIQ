import { All, Controller, Param, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, requireUser } from '../auth/session.js';
import { checkRateLimit } from '../common/http.js';
import { fanClubRateLimit, fanClubs } from '../core/fan-club-handlers.js';
import { send } from '../future/reply.js';

// LIVE Fan Clubs. The handlers are the website's own
// (src/lib/fan-club-handlers.ts, copied to core/), so both servers answer alike.

const segments = (p: unknown): string[] => (Array.isArray(p) ? p.map(String) : typeof p === 'string' && p ? p.split('/') : []);

@Controller()
export class FanClubController {
  @All(['fan-club', 'fan-club/*path'])
  async handle(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('path') raw: unknown) {
    const user = await requireUser(req);
    const limit = fanClubRateLimit(req.method, user.id);
    if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
      apiError("You're doing that too fast. Try again in a bit.", 429);
    }
    return send(res, await fanClubs(req.method, segments(raw), user.id, req.method === 'PATCH' ? (req.body ?? null) : null));
  }
}
