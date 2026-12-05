import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';

export interface SttResult {
  transcript: string;
  isFinal: boolean;
  language: string;
  confidence: number;
}

export interface SttAdapter {
  transcribePcm16(pcmBuffer: Buffer): Promise<SttResult>;
}

export interface LlmMessage {
  role: 'system' | 'user' | 'assistant';
  content: string;
}

export interface LlmAdapter {
  streamReply(messages: LlmMessage[], signal: AbortSignal): AsyncIterable<string>;
}

export interface TtsAdapter {
  synthesize(text: string, language: 'en' | 'ta', signal: AbortSignal): Promise<Buffer>;
}

class CircuitBreaker {
  private failures = 0;
  private openUntil = 0;

  constructor(private readonly threshold = 3, private readonly resetMs = 30000) {}

  isOpen(): boolean {
    if (Date.now() < this.openUntil) return true;
    if (this.openUntil > 0) {
      this.failures = 0;
      this.openUntil = 0;
    }
    return false;
  }

  recordSuccess() {
    this.failures = 0;
    this.openUntil = 0;
  }

  recordFailure() {
    this.failures += 1;
    if (this.failures >= this.threshold) {
      this.openUntil = Date.now() + this.resetMs;
    }
  }
}

@Injectable()
export class VoicePipelineAdapters {
  private readonly logger = new Logger(VoicePipelineAdapters.name);
  private readonly sttBreaker = new CircuitBreaker();
  private readonly llmBreaker = new CircuitBreaker();
  private readonly ttsBreaker = new CircuitBreaker();

  constructor(private readonly config: ConfigService) {}

  async transcribe(pcmBuffer: Buffer): Promise<SttResult> {
    const primary = this.config.get<string>('STT_PROVIDER', 'deepgram');
    const fallback = this.config.get<string>('STT_FALLBACK_PROVIDER', 'google');

    if (!this.sttBreaker.isOpen()) {
      try {
        const res = await this.callSttProvider(primary, pcmBuffer);
        this.sttBreaker.recordSuccess();
        return res;
      } catch (err) {
        this.sttBreaker.recordFailure();
        this.logger.warn(`Primary STT (${primary}) failed, falling back to ${fallback}`);
      }
    }
    return this.callSttProvider(fallback, pcmBuffer);
  }

  async *streamLlm(messages: LlmMessage[], signal: AbortSignal): AsyncIterable<string> {
    const primary = this.config.get<string>('LLM_PROVIDER', 'openai');
    const fallback = this.config.get<string>('LLM_FALLBACK_PROVIDER', 'gemini');

    if (!this.llmBreaker.isOpen()) {
      try {
        for await (const chunk of this.callLlmProvider(primary, messages, signal)) {
          yield chunk;
        }
        this.llmBreaker.recordSuccess();
        return;
      } catch (err) {
        if (signal.aborted) return;
        this.llmBreaker.recordFailure();
        this.logger.warn(`Primary LLM (${primary}) failed, falling back to ${fallback}`);
      }
    }

    for await (const chunk of this.callLlmProvider(fallback, messages, signal)) {
      yield chunk;
    }
  }

  async synthesizeTts(text: string, language: 'en' | 'ta', signal: AbortSignal): Promise<Buffer> {
    const primary = this.config.get<string>('TTS_PROVIDER', 'elevenlabs');
    const fallback = this.config.get<string>('TTS_FALLBACK_PROVIDER', 'google');

    if (!this.ttsBreaker.isOpen()) {
      try {
        const buf = await this.callTtsProvider(primary, text, language, signal);
        this.ttsBreaker.recordSuccess();
        return buf;
      } catch (err) {
        if (signal.aborted) return Buffer.alloc(0);
        this.ttsBreaker.recordFailure();
        this.logger.warn(`Primary TTS (${primary}) failed, falling back to ${fallback}`);
      }
    }
    return this.callTtsProvider(fallback, text, language, signal);
  }

  private async callSttProvider(provider: string, pcmBuffer: Buffer): Promise<SttResult> {
    if (provider === 'deepgram') {
      const apiKey = this.config.get<string>('DEEPGRAM_API_KEY');
      if (!apiKey) throw new Error('DEEPGRAM_API_KEY is not configured');

      const url =
        'https://api.deepgram.com/v1/listen?encoding=linear16&sample_rate=16000&channels=1&detect_language=true&model=nova-2';
      const res = await fetch(url, {
        method: 'POST',
        headers: {
          Authorization: `Token ${apiKey}`,
          'Content-Type': 'audio/raw',
        },
        body: new Uint8Array(pcmBuffer),
        signal: AbortSignal.timeout(8000),
      });
      if (!res.ok) throw new Error(`Deepgram STT error: ${res.status}`);
      const json: any = await res.json();
      const alt = json?.results?.channels?.[0]?.alternatives?.[0];
      const detectedLang = json?.results?.channels?.[0]?.detected_language || 'en';
      return {
        transcript: alt?.transcript || '',
        isFinal: true,
        language: detectedLang,
        confidence: alt?.confidence ?? 0.9,
      };
    }

    const googleKey = this.config.get<string>('GOOGLE_STT_API_KEY');
    if (!googleKey) throw new Error('GOOGLE_STT_API_KEY is not configured');

    const res = await fetch(
      `https://speech.googleapis.com/v1/speech:recognize?key=${googleKey}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          config: {
            encoding: 'LINEAR16',
            sampleRateHertz: 16000,
            languageCode: 'en-IN',
            alternativeLanguageCodes: ['en-US', 'ta-IN'],
          },
          audio: { content: pcmBuffer.toString('base64') },
        }),
        signal: AbortSignal.timeout(8000),
      },
    );
    if (!res.ok) throw new Error(`Google STT error: ${res.status}`);
    const json: any = await res.json();
    const first = json?.results?.[0];
    const alt = first?.alternatives?.[0];
    return {
      transcript: alt?.transcript || '',
      isFinal: true,
      language: first?.languageCode || 'en-IN',
      confidence: alt?.confidence ?? 0.9,
    };
  }

  private async *callLlmProvider(
    provider: string,
    messages: LlmMessage[],
    signal: AbortSignal,
  ): AsyncIterable<string> {
    if (provider === 'openai') {
      const apiKey = this.config.get<string>('OPENAI_API_KEY');
      const model = this.config.get<string>('OPENAI_MODEL', 'gpt-4o-mini');
      if (!apiKey) throw new Error('OPENAI_API_KEY is not configured');

      const res = await fetch('https://api.openai.com/v1/chat/completions', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ model, messages, stream: true, temperature: 0.7, max_tokens: 180 }),
        signal,
      });
      if (!res.ok || !res.body) throw new Error(`OpenAI LLM error: ${res.status}`);

      const reader = res.body.getReader();
      const decoder = new TextDecoder();
      let buffer = '';
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });
        const lines = buffer.split('\n');
        buffer = lines.pop() || '';
        for (const line of lines) {
          if (!line.startsWith('data: ')) continue;
          const payload = line.slice(6).trim();
          if (payload === '[DONE]') return;
          try {
            const parsed = JSON.parse(payload);
            const delta = parsed?.choices?.[0]?.delta?.content;
            if (delta) yield delta;
          } catch {
            // ignore partial SSE JSON
          }
        }
      }
      return;
    }

    const geminiKey = this.config.get<string>('GEMINI_API_KEY');
    const model = this.config.get<string>('GEMINI_MODEL', 'gemini-2.5-flash');
    if (!geminiKey) throw new Error('GEMINI_API_KEY is not configured');

    const systemMsg = messages.find((m) => m.role === 'system')?.content || '';
    const contents = messages
      .filter((m) => m.role !== 'system')
      .map((m) => ({
        role: m.role === 'assistant' ? 'model' : 'user',
        parts: [{ text: m.content }],
      }));

    const res = await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': geminiKey,
        },
        body: JSON.stringify({
          systemInstruction: { parts: [{ text: systemMsg }] },
          contents,
        }),
        signal,
      },
    );
    if (!res.ok) throw new Error(`Gemini LLM error: ${res.status}`);
    const json: any = await res.json();
    const text = json?.candidates?.[0]?.content?.parts?.[0]?.text || '';
    if (text) yield text;
  }

  private async callTtsProvider(
    provider: string,
    text: string,
    language: 'en' | 'ta',
    signal: AbortSignal,
  ): Promise<Buffer> {
    if (provider === 'elevenlabs') {
      const apiKey = this.config.get<string>('ELEVENLABS_API_KEY');
      if (!apiKey) throw new Error('ELEVENLABS_API_KEY is not configured');
      const voiceId =
        language === 'ta'
          ? this.config.get<string>('ELEVENLABS_VOICE_TA')
          : this.config.get<string>('ELEVENLABS_VOICE_EN');

      const res = await fetch(
        `https://api.elevenlabs.io/v1/text-to-speech/${voiceId}/stream?output_format=pcm_16000`,
        {
          method: 'POST',
          headers: {
            'xi-api-key': apiKey,
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({
            text,
            model_id: 'eleven_multilingual_v2',
          }),
          signal,
        },
      );
      if (!res.ok) throw new Error(`ElevenLabs TTS error: ${res.status}`);
      return Buffer.from(await res.arrayBuffer());
    }

    const googleKey = this.config.get<string>('GOOGLE_TTS_API_KEY');
    if (!googleKey) throw new Error('GOOGLE_TTS_API_KEY is not configured');

    const res = await fetch(
      `https://texttospeech.googleapis.com/v1/text:synthesize?key=${googleKey}`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          input: { text },
          voice: { languageCode: language === 'ta' ? 'ta-IN' : 'en-IN' },
          audioConfig: { audioEncoding: 'LINEAR16', sampleRateHertz: 16000 },
        }),
        signal,
      },
    );
    if (!res.ok) throw new Error(`Google TTS error: ${res.status}`);
    const json: any = await res.json();
    return Buffer.from(json.audioContent || '', 'base64');
  }
}
