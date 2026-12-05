import { BullModule } from '@nestjs/bullmq';
import { Module } from '@nestjs/common';
import { EncryptionService } from '../common/crypto/encryption.service';
import { SessionsController } from './sessions.controller';
import { SessionsService, UsageMeteringService } from './sessions.service';

@Module({
  imports: [BullModule.registerQueue({ name: 'analysis' })],
  controllers: [SessionsController],
  providers: [SessionsService, UsageMeteringService, EncryptionService],
  exports: [SessionsService, UsageMeteringService],
})
export class SessionsModule {}
