import { All, Controller, Param, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, currentUser } from '../auth/session.js';
import { checkRateLimit, queryParam } from '../common/http.js';
import { opportunity, opportunityRateLimit } from '../core/opportunity-handlers.js';
import { send } from './reply.js';

// FLIQ OPPORTUNITY: a marketplace for brand deals, creative projects and
// services, with escrowed milestones. The handlers are the website's own
// (src/lib/opportunity-handlers.ts, copied to core/), so both servers answer alike.

const segments = (p: unknown): string[] => (Array.isArray(p) ? p.map(String) : typeof p === 'string' && p ? p.split('/') : []);

@Controller()
export class OpportunityController {
  @All(['opportunity', 'opportunity/*path'])
  async handle(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('path') raw: unknown) {
    const path = segments(raw);
    const user = await currentUser(req);
    if (user && user.status !== 'active') apiError('Account is not active', 403);
    const limit = user ? opportunityRateLimit(req.method, path, user.id) : null;
    if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
      apiError("You're doing that too fast. Try again in a bit.", 429);
    }
    const body = req.method === 'GET' || req.method === 'DELETE' ? null : (req.body ?? null);
    const viewer = user ? { id: user.id, isAdmin: user.isAdmin } : null;
    const query = { tab: queryParam(req, 'tab') ?? null, q: queryParam(req, 'q') ?? null, category: queryParam(req, 'category') ?? null };
    return send(res, await opportunity(req.method, path, viewer, body, query));
  }
}
