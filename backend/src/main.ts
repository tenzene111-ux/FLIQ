import 'reflect-metadata';
import { NestFactory } from '@nestjs/core';
import type { NestExpressApplication } from '@nestjs/platform-express';
import express from 'express';
import helmet from 'helmet';
import { AppModule } from './app.module.js';
import { websiteProxy } from './proxy/website-proxy.js';
import { deliverDueScheduled, wipeExpiredMessages } from './core/messaging.js';
import { releaseDueCapsules } from './core/capsules.js';
import { indexDueUsers } from './core/memory.js';
import { purgeEndedCallCaptions } from './core/voice-handlers.js';
import { purgeOldPortalVisits } from './core/portals.js';
import { runEventTimers } from './core/eventverse.js';
import { runOpportunityTimers } from './core/opportunity.js';
import { requeueStuckJobs, runDreamJobs } from './core/dream.js';
import { publishDuePosts } from './core/scheduled-posts.js';
import { removeExpiredSpots } from './core/spot.js';

export async function createApp() {
  const websiteUrl = process.env.WEBSITE_URL;
  if (!websiteUrl) throw new Error('Set WEBSITE_URL to the website address, e.g. https://fliqapp.app');

  // Body parsing is added after the proxy, so passed-on requests (including
  // file uploads) reach the website untouched.
  const app = await NestFactory.create<NestExpressApplication>(AppModule, { bodyParser: false, logger: ['error', 'warn', 'log'] });
  app.set('trust proxy', true);
  app.enableCors({
    origin: (process.env.CORS_ORIGINS ?? '').split(',').map((s) => s.trim()).filter(Boolean),
    credentials: true,
  });
  app.use(websiteProxy(websiteUrl));
  // Marks answers that came from this API rather than the website.
  app.use((_req: express.Request, res: express.Response, next: express.NextFunction) => {
    res.setHeader('x-served-by', 'fliq-api');
    next();
  });
  app.use(helmet());
  app.use(express.json({ limit: '1mb' }));
  app.setGlobalPrefix('api');
  return app;
}

if (process.env.NODE_ENV !== 'test') {
  const app = await createApp();
  app.enableShutdownHooks();
  await app.listen(process.env.PORT ?? 4000, '0.0.0.0');
  console.log(`FLIQ API listening on ${process.env.PORT ?? 4000}, passing other routes to ${process.env.WEBSITE_URL}`);

  // Every 30 seconds: send scheduled messages that are due, wipe messages
  // whose auto-delete time has passed, and open time capsules (FLIQ FUTURE).
  setInterval(() => {
    Promise.all([deliverDueScheduled(), wipeExpiredMessages(), releaseDueCapsules()]).catch((err) =>
      console.warn('Message timers failed:', err instanceof Error ? err.message : err),
    );
  }, 30_000).unref();

  // Every 30 seconds: scheduled posts whose time has come go out.
  setInterval(() => {
    publishDuePosts().catch((err) => console.warn('Scheduled posts failed:', err instanceof Error ? err.message : err));
  }, 30_000).unref();

  // Every minute: add new history to the private search index of people who
  // turned on FLIQ MEMORY (and embed it when OpenAI is set up).
  setInterval(() => {
    indexDueUsers().catch((err) => console.warn('Memory indexing failed:', err instanceof Error ? err.message : err));
    // FLIQ VOICE BRIDGE: subtitles are deleted once their call has ended.
    purgeEndedCallCaptions().catch((err) => console.warn('Caption cleanup failed:', err instanceof Error ? err.message : err));
    purgeOldPortalVisits().catch((err) => console.warn('Portal history cleanup failed:', err instanceof Error ? err.message : err));
    runEventTimers().catch((err) => console.warn('Event reminders and payouts failed:', err instanceof Error ? err.message : err));
    runOpportunityTimers().catch((err) => console.warn('Marketplace auto-release failed:', err instanceof Error ? err.message : err));
    requeueStuckJobs().catch((err) => console.warn('Dream job requeue failed:', err instanceof Error ? err.message : err));
    // FLIQ SPOT: temporary spots are deleted when their time is up.
    removeExpiredSpots().catch((err) => console.warn('Spot cleanup failed:', err instanceof Error ? err.message : err));
  }, 60_000).unref();

  // Every 5 seconds: FLIQ DREAM's generation jobs (stories, pictures, videos).
  let dreaming = false;
  setInterval(() => {
    if (dreaming) return;
    dreaming = true;
    runDreamJobs()
      .catch((err) => console.warn('Dream jobs failed:', err instanceof Error ? err.message : err))
      .finally(() => (dreaming = false));
  }, 5_000).unref();
}
