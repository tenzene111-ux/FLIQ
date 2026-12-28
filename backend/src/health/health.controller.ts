import { Controller, Get, HttpException } from '@nestjs/common';
import { isSharedKvConfigured, kv } from '../core/kv.js';
import { prisma } from '../prisma/client.js';

type Store = 'ok' | 'off' | 'unreachable';
let store: { at: number; state: Promise<Store> } | null = null;

// LIVE chat goes through Redis. It's written to, not just read, because a
// read-only key or a used-up plan only fails there. Checked at most every 30 s.
function redisState(): Promise<Store> {
  if (!isSharedKvConfigured()) return Promise.resolve('off');
  if (store && Date.now() - store.at < 30_000) return store.state;
  const timeout = new Promise<Store>((done) => setTimeout(() => done('unreachable'), 2000).unref());
  const write = kv()
    .set('health:api', '1', { px: 60_000 })
    .then((): Store => 'ok')
    .catch((err): Store => {
      console.error('Redis check failed', err);
      return 'unreachable';
    });
  store = { at: Date.now(), state: Promise.race([write, timeout]) };
  return store.state;
}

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
    const databaseMs = Math.round((performance.now() - started) * 10) / 10;
    return {
      ok: true,
      database: 'ok',
      databaseMs,
      // Never fails the check: rooms and gifts keep working without it.
      redis: await redisState(),
      version: process.env.APP_VERSION ?? 'dev',
    };
  }
}
