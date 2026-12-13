import { Controller, Get, Req } from '@nestjs/common';
import type { Request } from 'express';
import { requireUser } from '../auth/session.js';
import { queryParam } from '../common/http.js';
import { creatorOverview } from '../core/creator-analytics.js';

// Port of the website's GET /api/analytics/overview (creator Analytics).
@Controller('analytics')
export class AnalyticsController {
  @Get('overview')
  async overview(@Req() req: Request) {
    const user = await requireUser(req);
    return creatorOverview(user.id, queryParam(req, 'range') || '7', queryParam(req, 'from'), queryParam(req, 'to'));
  }
}
