import { Body, Controller, Delete, Get, Param, Patch, Post, Req, Res } from '@nestjs/common';
import type { Request, Response } from 'express';
import { apiError, requireUser } from '../auth/session.js';
import { checkRateLimit, queryParam } from '../common/http.js';
import {
  addCapsuleItem,
  createCapsule,
  deleteCapsule,
  getCapsule,
  leaveCapsule,
  listCapsules,
  removeCapsuleItem,
  updateCapsule,
} from '../core/capsule-handlers.js';
import { send } from './reply.js';

// FLIQ FUTURE (time capsules). The request handlers are the website's own
// (src/lib/capsule-handlers.ts, copied to core/), so both answer alike.
// Opening due capsules runs on this API's timer in main.ts.

@Controller('capsules')
export class CapsulesController {
  @Get()
  async list(@Req() req: Request, @Res({ passthrough: true }) res: Response) {
    const user = await requireUser(req);
    return send(res, await listCapsules(user.id, queryParam(req, 'box') ?? 'mine', queryParam(req, 'user')));
  }

  @Post()
  async create(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Body() body: unknown) {
    const user = await requireUser(req);
    if (!(await checkRateLimit(req, `capsule-create:${user.id}`, 30, 60 * 60_000))) {
      apiError("That's a lot of capsules. Try again in a while.", 429);
    }
    return send(res, await createCapsule(user.id, body ?? null));
  }

  @Get(':id')
  async get(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await getCapsule(user.id, id));
  }

  @Patch(':id')
  async update(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    return send(res, await updateCapsule(user.id, id, body ?? null));
  }

  @Delete(':id')
  async remove(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await deleteCapsule(user.id, id));
  }

  @Post(':id/items')
  async addItem(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string, @Body() body: unknown) {
    const user = await requireUser(req);
    return send(res, await addCapsuleItem(user.id, id, body ?? null));
  }

  @Delete(':id/items/:itemId')
  async removeItem(
    @Req() req: Request,
    @Res({ passthrough: true }) res: Response,
    @Param('id') id: string,
    @Param('itemId') itemId: string,
  ) {
    const user = await requireUser(req);
    return send(res, await removeCapsuleItem(user.id, id, itemId));
  }

  @Post(':id/leave')
  async leave(@Req() req: Request, @Res({ passthrough: true }) res: Response, @Param('id') id: string) {
    const user = await requireUser(req);
    return send(res, await leaveCapsule(user.id, id));
  }
}
