import { Controller, Get } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { ApiOperation, ApiTags } from '@nestjs/swagger';

@ApiTags('Health')
@Controller('health')
export class HealthController {
  constructor(private readonly config: ConfigService) {}

  @Get()
  @ApiOperation({ summary: 'Health check and voice provider readiness' })
  check() {
    const sttOk = Boolean(
      this.config.get<string>('DEEPGRAM_API_KEY') ||
        this.config.get<string>('GOOGLE_STT_API_KEY'),
    );
    const llmOk = Boolean(
      this.config.get<string>('GEMINI_API_KEY') ||
        this.config.get<string>('OPENAI_API_KEY'),
    );
    const ttsOk = Boolean(
      this.config.get<string>('ELEVENLABS_API_KEY') ||
        this.config.get<string>('GOOGLE_TTS_API_KEY'),
    );

    return {
      status: 'ok',
      stt: sttOk ? 'ok' : 'missing',
      llm: llmOk ? 'ok' : 'missing',
      tts: ttsOk ? 'ok' : 'missing',
      timestamp: new Date().toISOString(),
    };
  }
}
