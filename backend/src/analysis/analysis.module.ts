import { BullModule } from '@nestjs/bullmq';
import { Module } from '@nestjs/common';
import { EncryptionService } from '../common/crypto/encryption.service';
import { LeaderboardModule } from '../leaderboard/leaderboard.module';
import { NotificationsModule } from '../notifications/notifications.module';
import { StreaksModule } from '../streaks/streaks.module';
import { VoicePipelineAdapters } from '../voice-gateway/adapters/voice-adapters';
import { AnalysisProcessor } from './analysis.processor';

@Module({
  imports: [
    BullModule.registerQueue({ name: 'analysis' }),
    StreaksModule,
    LeaderboardModule,
    NotificationsModule,
  ],
  providers: [AnalysisProcessor, EncryptionService, VoicePipelineAdapters],
})
export class AnalysisModule {}
