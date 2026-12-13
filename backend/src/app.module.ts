import { Module } from '@nestjs/common';
import { APP_FILTER } from '@nestjs/core';
import { ApiErrorFilter } from './common/error.filter.js';
import { HealthController } from './health/health.controller.js';
import { AuthController } from './auth/auth.controller.js';
import { FeedController } from './videos/feed.controller.js';
import { VideosController } from './videos/videos.controller.js';
import { UsersController } from './users/users.controller.js';
import { LiveController } from './live/live.controller.js';
import { WalletController } from './live/wallet.controller.js';

@Module({
  controllers: [HealthController, AuthController, FeedController, VideosController, UsersController, LiveController, WalletController],
  providers: [{ provide: APP_FILTER, useClass: ApiErrorFilter }],
})
export class AppModule {}
