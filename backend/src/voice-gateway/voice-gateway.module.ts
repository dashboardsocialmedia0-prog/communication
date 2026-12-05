import { Module } from '@nestjs/common';
import { AuthModule } from '../auth/auth.module';
import { SessionsModule } from '../sessions/sessions.module';
import { VoicePipelineAdapters } from './adapters/voice-adapters';
import { VoiceGateway } from './voice.gateway';

@Module({
  imports: [AuthModule, SessionsModule],
  providers: [VoiceGateway, VoicePipelineAdapters],
})
export class VoiceGatewayModule {}
