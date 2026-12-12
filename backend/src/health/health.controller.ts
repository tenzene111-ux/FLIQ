import { Controller, Get, HttpException } from '@nestjs/common';
import { prisma } from '../prisma/client.js';

/** For AWS's load balancer and for people: is the API up and can it reach the database? */
@Controller('health')
export class HealthController {
  @Get()
  async health() {
    const started = performance.now();
    try {
      await prisma.$queryRaw`SELECT 1`;
    } catch {
      throw new HttpException({ ok: false, database: 'unreachable' }, 503);
    }
    return {
      ok: true,
      database: 'ok',
      databaseMs: Math.round((performance.now() - started) * 10) / 10,
      version: process.env.APP_VERSION ?? 'dev',
    };
  }
}
