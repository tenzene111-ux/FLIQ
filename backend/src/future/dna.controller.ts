import { All, Controller, Param, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, currentUser } from '../auth/session.js';
import { checkRateLimit, queryParam } from '../common/http.js';
import { dnaAdmin, dnaInbox, dnaRateLimit, videoDna, type Viewer } from '../core/dna-handlers.js';
import { send } from './reply.js';

// FLIQ DNA (lineage, credits, rights, remix requests, claims, video gifts).
// The handlers are the website's own (src/lib/dna-handlers.ts, copied to
// core/), so both servers answer alike.

const segments = (p: unknown): string[] => (Array.isArray(p) ? p.map(String) : typeof p === 'string' && p ? p.split('/') : []);

async function viewerOf(req: Request, path: string[]): Promise<{ viewer: Viewer; body: unknown }> {
  const user = await currentUser(req);
  if (user && user.status !== 'active') apiError('Account is not active', 403);
  const limit = user ? dnaRateLimit(req.method, path, user.id) : null;
  if (limit && !(await checkRateLimit(req, limit.bucket, limit.limit, limit.windowMs))) {
    apiError("You're doing that too fast. Try again in a bit.", 429);
  }
  const body = req.method === 'GET' || req.method === 'DELETE' ? null : (req.body ?? null);
  return { viewer: user ? { id: user.id, isAdmin: user.isAdmin } : null, body };
}

@Controller()
export class DnaController {
  @All(['videos/:id/dna', 'videos/:id/dna/*path'])
  async video(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Param('path') raw: unknown) {
    const path = segments(raw);
    const { viewer, body } = await viewerOf(req, path);
    return send(res, await videoDna(req.method, id, path, viewer, body));
  }

  @All('dna/*path')
  async inbox(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('path') raw: unknown) {
    const path = segments(raw);
    const { viewer, body } = await viewerOf(req, path);
    return send(res, await dnaInbox(req.method, path, viewer, body, { box: queryParam(req, 'box') ?? null }));
  }

  @All('admin/dna/*path')
  async admin(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('path') raw: unknown) {
    const path = segments(raw);
    const { viewer, body } = await viewerOf(req, path);
    return send(res, await dnaAdmin(req.method, path, viewer, body, { status: queryParam(req, 'status') ?? null }));
  }
}
