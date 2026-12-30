import { All, Controller, Param, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, currentUser } from '../auth/session.js';
import { checkRateLimit, queryParam } from '../common/http.js';
import { eventverse, eventverseRateLimit } from '../core/eventverse-handlers.js';
import { send } from './reply.js';

// FLIQ EVENTVERSE: events with several LIVE rooms, registration, tickets,
// polls and questions. The handlers are the website's own
// (src/lib/eventverse-handlers.ts, copied to core/), so both servers answer alike.

const segments = (p: unknown): string[] => (Array.isArray(p) ? p.map(String) : typeof p === 'string' && p ? p.split('/') : []);

@Controller()
export class EventverseController {
  @All(['eventverse', 'eventverse/*path'])
  async handle(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('path') raw: unknown) {
    const path = segments(raw);
    const user = await currentUser(req);
    if (user && user.status !== 'active') apiError('Account is not active', 403);
    const limit = user ? eventverseRateLimit(req.method, path, user.id) : null;
    if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
      apiError("You're doing that too fast. Try again in a bit.", 429);
    }
    const body = req.method === 'GET' || req.method === 'DELETE' ? null : (req.body ?? null);
    const viewer = user ? { id: user.id, isAdmin: user.isAdmin } : null;
    const query = { k: queryParam(req, 'k') ?? null, tab: queryParam(req, 'tab') ?? null, room: queryParam(req, 'room') ?? null };
    return send(res, await eventverse(req.method, path, viewer, body, query));
  }
}
