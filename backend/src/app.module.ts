import { Module } from '@nestjs/common';
import { APP_FILTER } from '@nestjs/core';
import { ApiErrorFilter } from './common/error.filter.js';
import { HealthController } from './health/health.controller.js';
import { AuthController } from './auth/auth.controller.js';
import { FeedController } from './videos/feed.controller.js';
import { VideosController } from './videos/videos.controller.js';
import { UsersController } from './users/users.controller.js';
import { LiveController, LiveSetupController } from './live/live.controller.js';
import { WalletController } from './live/wallet.controller.js';
import { LiveHostController } from './live/host.controller.js';
import { PkController } from './live/pk.controller.js';
import { AnalyticsController } from './creator/analytics.controller.js';
import { InboxController } from './inbox/inbox.controller.js';
import { NotificationsController } from './inbox/notifications.controller.js';
import { RoomToolsController } from './live/room-tools.controller.js';
import { CapsulesController } from './future/capsules.controller.js';
import { ChoicesController } from './future/choices.controller.js';
import { DnaController } from './future/dna.controller.js';
import { CoCreateController } from './future/cocreate.controller.js';
import { ProofController } from './future/proof.controller.js';
import { MemoryController } from './future/memory.controller.js';
import { AgentController } from './future/agent.controller.js';
import { VoiceController } from './future/voice.controller.js';
import { PortalsController } from './future/portals.controller.js';
import { EventverseController } from './future/eventverse.controller.js';
import { OpportunityController } from './future/opportunity.controller.js';
import { DreamController } from './future/dream.controller.js';
import { SpotController } from './future/spot.controller.js';
import { MirrorController } from './future/mirror.controller.js';
import { RealmController } from './future/realm.controller.js';
import { PlaylistsController } from './videos/playlists.controller.js';
import { ScheduledPostsController } from './videos/scheduled-posts.controller.js';
import { FanClubController } from './live/fan-club.controller.js';
import { SoundsController } from './sounds/sounds.controller.js';

@Module({
  controllers: [HealthController, AuthController, FeedController, VideosController, UsersController, LiveController, LiveSetupController, LiveHostController, PkController, WalletController, AnalyticsController, InboxController, NotificationsController, RoomToolsController, CapsulesController, ChoicesController, DnaController, CoCreateController, ProofController, MemoryController,
    AgentController, VoiceController,
    PortalsController, EventverseController, OpportunityController, DreamController, SpotController, MirrorController, RealmController, SoundsController, PlaylistsController, ScheduledPostsController, FanClubController],
  providers: [{ provide: APP_FILTER, useClass: ApiErrorFilter }],
})
export class AppModule {}
