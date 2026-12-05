import { Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import {
  OnGatewayConnection,
  OnGatewayDisconnect,
  WebSocketGateway,
} from '@nestjs/websockets';
import { Emotion, SessionStatus } from '@prisma/client';
import { IncomingMessage } from 'http';
import { WebSocket } from 'ws';
import { PrismaService } from '../common/prisma/prisma.service';
import { SessionsService, UsageMeteringService } from '../sessions/sessions.service';
import { LlmMessage, VoicePipelineAdapters } from './adapters/voice-adapters';
import {
  buildCustomerSystemPrompt,
  detectLanguageSupport,
  TranscriptTurn,
  transitionEmotion,
} from './persona/emotion-engine';

interface ActiveSocketState {
  userId: string;
  sessionId?: string;
  localDate?: string;
  scenario?: {
    industry: string;
    issue: string;
    systemPromptContext: string;
  };
  emotion: Emotion;
  language: 'en' | 'ta';
  transcript: TranscriptTurn[];
  pcmBuffer: Buffer[];
  userSpeechSeconds: number;
  interruptionCount: number;
  totalUserWords: number;
  isAiSpeaking: boolean;
  abortController?: AbortController;
  lastHeartbeatAt: number;
}

@WebSocketGateway({ path: '/ws/voice' })
export class VoiceGateway implements OnGatewayConnection, OnGatewayDisconnect {
  private readonly logger = new Logger(VoiceGateway.name);
  private readonly clients = new Map<WebSocket, ActiveSocketState>();

  constructor(
    private readonly jwtService: JwtService,
    private readonly config: ConfigService,
    private readonly prisma: PrismaService,
    private readonly sessionsService: SessionsService,
    private readonly usageService: UsageMeteringService,
    private readonly adapters: VoicePipelineAdapters,
  ) {}

  async handleConnection(client: WebSocket, req: IncomingMessage) {
    try {
      const url = new URL(req.url || '', 'http://localhost');
      const ticket = url.searchParams.get('ticket');
      const authHeader = req.headers.authorization?.replace('Bearer ', '');

      let userId: string;
      if (ticket) {
        const payload = await this.jwtService.verifyAsync<{ sub: string }>(ticket, {
          secret: this.config.getOrThrow<string>('WS_TICKET_SECRET'),
        });
        userId = payload.sub;
      } else if (authHeader) {
        const payload = await this.jwtService.verifyAsync<{ sub: string }>(authHeader, {
          secret: this.config.getOrThrow<string>('JWT_ACCESS_SECRET'),
        });
        userId = payload.sub;
      } else {
        client.close(4001, 'Unauthorized');
        return;
      }

      const state: ActiveSocketState = {
        userId,
        emotion: Emotion.FRUSTRATED,
        language: 'en',
        transcript: [],
        pcmBuffer: [],
        userSpeechSeconds: 0,
        interruptionCount: 0,
        totalUserWords: 0,
        isAiSpeaking: false,
        lastHeartbeatAt: Date.now(),
      };
      this.clients.set(client, state);

      client.on('message', (data: Buffer, isBinary: boolean) => {
        if (isBinary) {
          this.handleBinaryAudio(client, data);
        } else {
          this.handleJsonControl(client, data.toString('utf8'));
        }
      });
    } catch {
      client.close(4001, 'Invalid token');
    }
  }

  async handleDisconnect(client: WebSocket) {
    const state = this.clients.get(client);
    if (!state) return;
    state.abortController?.abort();
    if (state.sessionId) {
      const wpm = state.userSpeechSeconds > 0
        ? Math.round((state.totalUserWords / state.userSpeechSeconds) * 60)
        : 0;
      await this.sessionsService.endSession(
        state.sessionId,
        state.userId,
        SessionStatus.COMPLETED,
        'ws_disconnected',
        state.transcript,
        state.userSpeechSeconds,
        state.interruptionCount,
        wpm,
      );
    }
    this.clients.delete(client);
  }

  private handleBinaryAudio(client: WebSocket, chunk: Buffer) {
    const state = this.clients.get(client);
    if (!state || !state.sessionId) return;

    // Barge-in detection: if user sends speech while AI is talking, immediately stop TTS
    if (state.isAiSpeaking && this.hasVoiceEnergy(chunk)) {
      state.abortController?.abort();
      state.isAiSpeaking = false;
      state.interruptionCount += 1;
      this.sendJson(client, { type: 'ai.barge_in_ack' });
    }

    state.pcmBuffer.push(chunk);
  }

  private async handleJsonControl(client: WebSocket, raw: string) {
    const state = this.clients.get(client);
    if (!state) return;

    let msg: any;
    try {
      msg = JSON.parse(raw);
    } catch {
      this.sendJson(client, { type: 'error', code: 'INVALID_JSON', message: 'Malformed payload' });
      return;
    }

    switch (msg.type) {
      case 'session.start': {
        const session = await this.prisma.callSession.findFirst({
          where: { id: msg.sessionId, userId: state.userId, status: SessionStatus.ACTIVE },
          include: { scenario: true },
        });
        if (!session) {
          this.sendJson(client, { type: 'error', code: 'SESSION_NOT_FOUND', message: 'Active session not found' });
          return;
        }
        state.sessionId = session.id;
        state.localDate = session.localDate;
        state.emotion = session.currentEmotion;
        state.scenario = {
          industry: session.scenario.industry,
          issue: session.scenario.issue,
          systemPromptContext: session.scenario.systemPromptContext,
        };
        this.sendJson(client, {
          type: 'session.ready',
          sessionId: session.id,
          emotion: state.emotion,
          scenarioTitle: session.scenario.title,
        });
        break;
      }

      case 'auth.refresh': {
        try {
          await this.jwtService.verifyAsync(msg.accessToken, {
            secret: this.config.getOrThrow<string>('JWT_ACCESS_SECRET'),
          });
          this.sendJson(client, { type: 'auth.refreshed' });
        } catch {
          client.close(4001, 'Re-authentication failed');
        }
        break;
      }

      case 'session.heartbeat': {
        if (!state.sessionId || !state.localDate) return;
        const now = Date.now();
        const delta = Math.max(1, Math.min(10, Math.round((now - state.lastHeartbeatAt) / 1000)));
        state.lastHeartbeatAt = now;

        const snap = await this.usageService.recordSeconds(state.userId, state.localDate, delta);
        await this.prisma.callSession.update({
          where: { id: state.sessionId },
          data: { lastHeartbeatAt: new Date() },
        });

        if (snap.justCrossedWarning) {
          this.sendJson(client, {
            type: 'usage.warning',
            remainingSeconds: snap.remainingSeconds,
            message: '5 minutes remaining in your daily 1-hour limit.',
          });
        }

        if (snap.limitReached) {
          this.sendJson(client, {
            type: 'usage.limit_reached',
            remainingSeconds: 0,
            message: 'You have reached your 60-minute daily limit.',
          });
          await this.sessionsService.endSession(
            state.sessionId,
            state.userId,
            SessionStatus.TERMINATED_LIMIT,
            'daily_limit_reached',
            state.transcript,
            state.userSpeechSeconds,
            state.interruptionCount,
          );
          client.close(4003, 'Daily limit reached');
        }
        break;
      }

      case 'user.turn.end': {
        await this.processUserTurn(client, state);
        break;
      }

      case 'user.text.turn': {
        const text = typeof msg.text === 'string' ? msg.text.trim() : '';
        const langHint = msg.language === 'ta' ? 'ta' : 'en';
        if (text) {
          await this.processTextTurn(client, state, text, langHint);
        }
        break;
      }

      case 'barge_in': {
        state.abortController?.abort();
        state.isAiSpeaking = false;
        state.interruptionCount += 1;
        this.sendJson(client, { type: 'ai.barge_in_ack' });
        break;
      }

      case 'session.end': {
        if (state.sessionId) {
          const wpm = state.userSpeechSeconds > 0
            ? Math.round((state.totalUserWords / state.userSpeechSeconds) * 60)
            : 0;
          await this.sessionsService.endSession(
            state.sessionId,
            state.userId,
            SessionStatus.COMPLETED,
            'user_ended',
            state.transcript,
            state.userSpeechSeconds,
            state.interruptionCount,
            wpm,
          );
          state.sessionId = undefined;
        }
        client.close(1000, 'Session ended');
        break;
      }
    }
  }

  private async processTextTurn(
    client: WebSocket,
    state: ActiveSocketState,
    transcriptText: string,
    langHint: 'en' | 'ta',
  ) {
    if (!state.scenario) return;
    const words = transcriptText.split(/\s+/).length;
    state.userSpeechSeconds += Math.max(2, Math.round(words / 2.2));
    state.totalUserWords += words;

    try {
      const langCheck = detectLanguageSupport(langHint, 0.95, transcriptText);
      if (!langCheck.supported) {
        const refusal =
          'Sorry, I can only speak in English or Tamil. Please continue in English or Tamil.';
        this.sendJson(client, { type: 'language.unsupported', message: refusal });
        await this.speakReply(client, state, refusal, 'en');
        return;
      }

      state.language = langCheck.language;
      state.emotion = transitionEmotion(state.emotion, transcriptText);

      state.transcript.push({
        speaker: 'user',
        text: transcriptText,
        language: state.language,
        timestampIso: new Date().toISOString(),
      });

      this.sendJson(client, { type: 'ai.emotion', emotion: state.emotion });

      const systemPrompt = buildCustomerSystemPrompt({
        industry: state.scenario.industry,
        issue: state.scenario.issue,
        scenarioContext: state.scenario.systemPromptContext,
        emotion: state.emotion,
        language: state.language,
      });

      const messages: LlmMessage[] = [
        { role: 'system', content: systemPrompt },
        ...state.transcript.slice(-12).map((t) => ({
          role: (t.speaker === 'user' ? 'user' : 'assistant') as 'user' | 'assistant',
          content: t.text,
        })),
      ];

      state.abortController = new AbortController();
      state.isAiSpeaking = true;

      let fullReply = '';
      for await (const delta of this.adapters.streamLlm(messages, state.abortController.signal)) {
        if (state.abortController.signal.aborted) break;
        fullReply += delta;
        this.sendJson(client, { type: 'ai.text.delta', delta });
      }

      if (fullReply.trim() && !state.abortController.signal.aborted) {
        try {
          const audio = await this.adapters.synthesizeTts(
            fullReply.trim(),
            state.language,
            state.abortController.signal,
          );
          if (audio.length > 0 && !state.abortController.signal.aborted) {
            client.send(audio, { binary: true });
          }
        } catch {
          // Client will smoothly fall back to on-device FlutterTts
        }

        state.transcript.push({
          speaker: 'customer',
          text: fullReply.trim(),
          emotion: state.emotion,
          language: state.language,
          timestampIso: new Date().toISOString(),
        });
      }

      state.isAiSpeaking = false;
      this.sendJson(client, { type: 'ai.turn.end', text: fullReply.trim(), language: state.language });
    } catch (err) {
      state.isAiSpeaking = false;
      this.logger.error('Voice text turn failed', err instanceof Error ? err.stack : String(err));
      this.sendJson(client, {
        type: 'error',
        code: 'VOICE_PIPELINE_ERROR',
        message: 'Temporary AI hiccup. Please speak again.',
      });
    }
  }

  private async processUserTurn(client: WebSocket, state: ActiveSocketState) {
    if (state.pcmBuffer.length === 0 || !state.scenario) return;
    const pcm = Buffer.concat(state.pcmBuffer);
    state.pcmBuffer = [];

    // 16kHz * 2 bytes/sample = 32000 bytes per second
    const speechSecs = Math.max(1, Math.round(pcm.length / 32000));
    state.userSpeechSeconds += speechSecs;

    try {
      const stt = await this.adapters.transcribe(pcm);
      if (!stt.transcript.trim()) return;

      this.sendJson(client, { type: 'stt.final', text: stt.transcript, language: stt.language });

      const langCheck = detectLanguageSupport(stt.language, stt.confidence, stt.transcript);
      if (!langCheck.supported) {
        const refusal = 'Sorry, I can only speak in English or Tamil. Please continue in English or Tamil.';
        this.sendJson(client, { type: 'language.unsupported', message: refusal });
        await this.speakReply(client, state, refusal, 'en');
        return;
      }

      state.language = langCheck.language;
      state.totalUserWords += stt.transcript.trim().split(/\s+/).length;
      state.emotion = transitionEmotion(state.emotion, stt.transcript);

      state.transcript.push({
        speaker: 'user',
        text: stt.transcript,
        language: state.language,
        timestampIso: new Date().toISOString(),
      });

      this.sendJson(client, { type: 'ai.emotion', emotion: state.emotion });

      const systemPrompt = buildCustomerSystemPrompt({
        industry: state.scenario.industry,
        issue: state.scenario.issue,
        scenarioContext: state.scenario.systemPromptContext,
        emotion: state.emotion,
        language: state.language,
      });

      const messages: LlmMessage[] = [
        { role: 'system', content: systemPrompt },
        ...state.transcript.slice(-12).map((t) => ({
          role: (t.speaker === 'user' ? 'user' : 'assistant') as 'user' | 'assistant',
          content: t.text,
        })),
      ];

      state.abortController = new AbortController();
      state.isAiSpeaking = true;

      let fullReply = '';
      let sentenceBuf = '';
      for await (const delta of this.adapters.streamLlm(messages, state.abortController.signal)) {
        if (state.abortController.signal.aborted) break;
        fullReply += delta;
        sentenceBuf += delta;
        this.sendJson(client, { type: 'ai.text.delta', delta });

        if (/[.!?।]\s*$/.test(sentenceBuf) && sentenceBuf.trim().length >= 12) {
          const chunkAudio = await this.adapters.synthesizeTts(
            sentenceBuf.trim(),
            state.language,
            state.abortController.signal,
          );
          if (chunkAudio.length > 0 && !state.abortController.signal.aborted) {
            client.send(this.ensureWavHeader(chunkAudio), { binary: true });
          }
          sentenceBuf = '';
        }
      }

      if (sentenceBuf.trim().length > 0 && !state.abortController.signal.aborted) {
        const chunkAudio = await this.adapters.synthesizeTts(
          sentenceBuf.trim(),
          state.language,
          state.abortController.signal,
        );
        if (chunkAudio.length > 0) {
          client.send(this.ensureWavHeader(chunkAudio), { binary: true });
        }
      }

      if (fullReply.trim()) {
        state.transcript.push({
          speaker: 'customer',
          text: fullReply.trim(),
          emotion: state.emotion,
          language: state.language,
          timestampIso: new Date().toISOString(),
        });
      }

      state.isAiSpeaking = false;
      this.sendJson(client, { type: 'ai.turn.end' });
    } catch (err) {
      state.isAiSpeaking = false;
      this.logger.error('Voice turn pipeline failed', err instanceof Error ? err.stack : String(err));
      this.sendJson(client, {
        type: 'error',
        code: 'VOICE_PIPELINE_ERROR',
        message: 'Temporary voice service interruption. Please try speaking again.',
      });
    }
  }

  private async speakReply(client: WebSocket, state: ActiveSocketState, text: string, lang: 'en' | 'ta') {
    state.abortController = new AbortController();
    state.isAiSpeaking = true;
    const audio = await this.adapters.synthesizeTts(text, lang, state.abortController.signal);
    if (audio.length > 0) {
      client.send(this.ensureWavHeader(audio), { binary: true });
    }
    state.isAiSpeaking = false;
    this.sendJson(client, { type: 'ai.turn.end' });
  }

  private hasVoiceEnergy(pcm16: Buffer): boolean {
    if (pcm16.length < 4) return false;
    let sumSq = 0;
    const samples = Math.floor(pcm16.length / 2);
    for (let i = 0; i < samples; i++) {
      const sample = pcm16.readInt16LE(i * 2);
      sumSq += sample * sample;
    }
    const rms = Math.sqrt(sumSq / samples);
    return rms > 900;
  }

  private ensureWavHeader(audio: Buffer, sampleRate = 16000): Buffer {
    // If provider (e.g., Google TTS LINEAR16) already returned a RIFF/WAVE header, return as-is
    if (
      audio.length >= 44 &&
      audio.toString('ascii', 0, 4) === 'RIFF' &&
      audio.toString('ascii', 8, 12) === 'WAVE'
    ) {
      return audio;
    }
    const header = Buffer.alloc(44);
    const byteRate = sampleRate * 2;
    header.write('RIFF', 0, 'ascii');
    header.writeUInt32LE(36 + audio.length, 4);
    header.write('WAVE', 8, 'ascii');
    header.write('fmt ', 12, 'ascii');
    header.writeUInt32LE(16, 16); // PCM chunk size
    header.writeUInt16LE(1, 20); // PCM format
    header.writeUInt16LE(1, 22); // mono
    header.writeUInt32LE(sampleRate, 24);
    header.writeUInt32LE(byteRate, 28);
    header.writeUInt16LE(2, 32); // block align
    header.writeUInt16LE(16, 34); // bits per sample
    header.write('data', 36, 'ascii');
    header.writeUInt32LE(audio.length, 40);
    return Buffer.concat([header, audio]);
  }

  private sendJson(client: WebSocket, payload: Record<string, unknown>) {
    if (client.readyState === WebSocket.OPEN) {
      client.send(JSON.stringify(payload));
    }
  }
}
