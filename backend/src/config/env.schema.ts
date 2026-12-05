import { z } from 'zod';

export const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(3000),
  CORS_ORIGINS: z.string().default('http://localhost:3000'),

  DATABASE_URL: z.string().min(1),
  REDIS_URL: z.string().min(1),

  JWT_ACCESS_SECRET: z.string().min(32),
  JWT_ACCESS_EXPIRES_IN: z.string().default('15m'),
  JWT_REFRESH_EXPIRES_DAYS: z.coerce.number().int().positive().default(30),
  WS_TICKET_SECRET: z.string().min(32),
  TRANSCRIPT_ENCRYPTION_KEY: z.string().regex(/^[0-9a-fA-F]{64}$/, 'Must be 64 hex chars (32 bytes)'),

  LOGIN_MAX_ATTEMPTS: z.coerce.number().int().positive().default(5),
  LOGIN_LOCKOUT_SECONDS: z.coerce.number().int().positive().default(900),
  FORGOT_PWD_MAX_ATTEMPTS: z.coerce.number().int().positive().default(5),
  FORGOT_PWD_WINDOW_SECONDS: z.coerce.number().int().positive().default(900),

  DAILY_LIMIT_SECONDS: z.coerce.number().int().positive().default(3600),
  DAILY_WARNING_SECONDS: z.coerce.number().int().positive().default(3300),
  MIN_VALID_SPEECH_SECONDS: z.coerce.number().int().positive().default(60),
  DEFAULT_TIMEZONE: z.string().default('Asia/Kolkata'),
  STORE_RAW_AUDIO: z
    .string()
    .transform((v) => v === 'true')
    .default('false'),
  RAW_AUDIO_RETENTION_DAYS: z.coerce.number().int().positive().default(7),
  CURRENT_CONSENT_VERSION: z.string().default('1.0.0'),
  RUBRIC_VERSION: z.string().default('1.0.0'),

  STT_PROVIDER: z.enum(['deepgram', 'google']).default('deepgram'),
  STT_FALLBACK_PROVIDER: z.enum(['deepgram', 'google']).default('google'),
  DEEPGRAM_API_KEY: z.string().optional().default(''),
  GOOGLE_STT_API_KEY: z.string().optional().default(''),

  LLM_PROVIDER: z.enum(['openai', 'gemini']).default('openai'),
  LLM_FALLBACK_PROVIDER: z.enum(['openai', 'gemini']).default('gemini'),
  OPENAI_API_KEY: z.string().optional().default(''),
  OPENAI_MODEL: z.string().default('gpt-4o-mini'),
  GEMINI_API_KEY: z.string().optional().default(''),
  GEMINI_MODEL: z.string().default('gemini-2.0-flash'),

  TTS_PROVIDER: z.enum(['elevenlabs', 'google']).default('elevenlabs'),
  TTS_FALLBACK_PROVIDER: z.enum(['elevenlabs', 'google']).default('google'),
  ELEVENLABS_API_KEY: z.string().optional().default(''),
  ELEVENLABS_VOICE_EN: z.string().default('21m00Tcm4TlvDq8ikWAM'),
  ELEVENLABS_VOICE_TA: z.string().default('EXAVITQu4vr4xnSDxMaL'),
  GOOGLE_TTS_API_KEY: z.string().optional().default(''),

  FIREBASE_PROJECT_ID: z.string().optional().default(''),
  FIREBASE_CLIENT_EMAIL: z.string().optional().default(''),
  FIREBASE_PRIVATE_KEY: z.string().optional().default(''),
});

export type EnvConfig = z.infer<typeof envSchema>;

export function validateEnv(config: Record<string, unknown>): EnvConfig {
  const parsed = envSchema.safeParse(config);
  if (!parsed.success) {
    const formatted = parsed.error.issues
      .map((i) => `${i.path.join('.')}: ${i.message}`)
      .join('; ');
    throw new Error(`Environment validation failed: ${formatted}`);
  }
  return parsed.data;
}
