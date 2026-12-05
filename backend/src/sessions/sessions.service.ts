import {
  ConflictException,
  ForbiddenException,
  Injectable,
  NotFoundException,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { InjectQueue } from '@nestjs/bullmq';
import { SessionStatus } from '@prisma/client';
import { Queue } from 'bullmq';
import { DateTime } from 'luxon';
import { EncryptionService } from '../common/crypto/encryption.service';
import { PrismaService } from '../common/prisma/prisma.service';
import { RedisService } from '../common/redis/redis.service';

export interface UsageSnapshot {
  localDate: string;
  secondsUsed: number;
  dailyLimitSeconds: number;
  remainingSeconds: number;
  warningThresholdSeconds: number;
  warningReached: boolean;
  limitReached: boolean;
}

@Injectable()
export class UsageMeteringService {
  public readonly dailyLimitSeconds: number;
  public readonly dailyWarningSeconds: number;

  constructor(
    private readonly prisma: PrismaService,
    private readonly redis: RedisService,
    private readonly config: ConfigService,
  ) {
    this.dailyLimitSeconds = this.config.get<number>('DAILY_LIMIT_SECONDS', 3600);
    this.dailyWarningSeconds = this.config.get<number>('DAILY_WARNING_SECONDS', 3300);
  }

  getLocalDate(timezone: string): string {
    return DateTime.now().setZone(timezone || 'Asia/Kolkata').toISODate()!;
  }

  async getDailyUsage(userId: string, timezone: string): Promise<UsageSnapshot> {
    const localDate = this.getLocalDate(timezone);
    const redisKey = `usage:${userId}:${localDate}`;
    const cached = await this.redis.client.get(redisKey);

    let secondsUsed: number;
    if (cached !== null) {
      secondsUsed = Number(cached);
    } else {
      const record = await this.prisma.dailyUsage.findUnique({
        where: { userId_localDate: { userId, localDate } },
      });
      secondsUsed = record?.secondsUsed ?? 0;
      await this.redis.client.set(redisKey, String(secondsUsed), 'EX', 90000);
    }

    const remainingSeconds = Math.max(0, this.dailyLimitSeconds - secondsUsed);
    return {
      localDate,
      secondsUsed,
      dailyLimitSeconds: this.dailyLimitSeconds,
      remainingSeconds,
      warningThresholdSeconds: this.dailyWarningSeconds,
      warningReached: secondsUsed >= this.dailyWarningSeconds,
      limitReached: remainingSeconds <= 0,
    };
  }

  /**
   * Atomically increments daily usage in Redis and flushes to Postgres.
   */
  async recordSeconds(
    userId: string,
    localDate: string,
    deltaSeconds: number,
  ): Promise<UsageSnapshot & { justCrossedWarning: boolean }> {
    const safeDelta = Math.max(0, Math.min(deltaSeconds, 30));
    const redisKey = `usage:${userId}:${localDate}`;

    // Ensure key is hydrated from DB if missing
    const exists = await this.redis.client.exists(redisKey);
    if (!exists) {
      const existing = await this.prisma.dailyUsage.findUnique({
        where: { userId_localDate: { userId, localDate } },
      });
      await this.redis.client.set(redisKey, String(existing?.secondsUsed ?? 0), 'EX', 90000);
    }

    const newTotal = await this.redis.client.incrby(redisKey, safeDelta);
    const prevTotal = newTotal - safeDelta;

    const justCrossedWarning =
      prevTotal < this.dailyWarningSeconds && newTotal >= this.dailyWarningSeconds;

    await this.prisma.dailyUsage.upsert({
      where: { userId_localDate: { userId, localDate } },
      create: {
        userId,
        localDate,
        secondsUsed: newTotal,
        warningSentAt: justCrossedWarning ? new Date() : null,
      },
      update: {
        secondsUsed: newTotal,
        ...(justCrossedWarning ? { warningSentAt: new Date() } : {}),
      },
    });

    const remainingSeconds = Math.max(0, this.dailyLimitSeconds - newTotal);
    return {
      localDate,
      secondsUsed: newTotal,
      dailyLimitSeconds: this.dailyLimitSeconds,
      remainingSeconds,
      warningThresholdSeconds: this.dailyWarningSeconds,
      warningReached: newTotal >= this.dailyWarningSeconds,
      limitReached: remainingSeconds <= 0,
      justCrossedWarning,
    };
  }
}

@Injectable()
export class SessionsService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly usage: UsageMeteringService,
    private readonly crypto: EncryptionService,
    @InjectQueue('analysis') private readonly analysisQueue: Queue,
  ) {}

  async createSession(userId: string, timezone: string, scenarioId: string | undefined, idempotencyKey: string) {
    // Idempotency check
    const existingByKey = await this.prisma.callSession.findUnique({
      where: { idempotencyKey },
      include: { scenario: true },
    });
    if (existingByKey && existingByKey.userId === userId) {
      const usageSnap = await this.usage.getDailyUsage(userId, timezone);
      return { session: existingByKey, usage: usageSnap };
    }

    // Check daily 1-hour limit (server-authoritative)
    const usageSnap = await this.usage.getDailyUsage(userId, timezone);
    if (usageSnap.limitReached) {
      throw new ForbiddenException({
        code: 'DAILY_LIMIT_REACHED',
        message: 'You have reached your 60-minute daily practice limit.',
        remainingSeconds: 0,
      });
    }

    // Auto-close any stale active session older than 30s without heartbeat so retries never get stuck
    const activeCall = await this.prisma.callSession.findFirst({
      where: { userId, status: SessionStatus.ACTIVE },
    });
    if (activeCall) {
      const staleMs = Date.now() - activeCall.lastHeartbeatAt.getTime();
      if (staleMs > 30000) {
        await this.prisma.callSession.update({
          where: { id: activeCall.id },
          data: {
            status: SessionStatus.TERMINATED_TIMEOUT,
            endedAt: new Date(),
            endReason: 'stale_reclaimed',
          },
        });
      } else {
        // Return the existing active session idempotently so Try Again never fails with 409
        const resumeToken = this.crypto.randomToken(24);
        return {
          session: await this.prisma.callSession.findUniqueOrThrow({
            where: { id: activeCall.id },
            include: { scenario: true },
          }),
          resumeToken,
          usage: usageSnap,
        };
      }
    }

    // Pick requested scenario or a random active scenario
    const scenario = scenarioId
      ? await this.prisma.scenario.findUnique({ where: { id: scenarioId } })
      : await this.prisma.scenario.findFirst({ where: { isActive: true } });

    if (!scenario) {
      throw new NotFoundException('Scenario not found');
    }

    const resumeToken = this.crypto.randomToken(24);
    const session = await this.prisma.callSession.create({
      data: {
        idempotencyKey,
        userId,
        scenarioId: scenario.id,
        localDate: usageSnap.localDate, // Attributed to start date (midnight-spanning rule)
        currentEmotion: scenario.initialEmotion,
        resumeTokenHash: this.crypto.sha256(resumeToken),
      },
      include: { scenario: true },
    });

    return { session, resumeToken, usage: usageSnap };
  }

  async endSession(
    sessionId: string,
    userId: string,
    status: SessionStatus,
    endReason: string,
    transcriptTurns?: unknown[],
    userSpeechSeconds?: number,
    interruptionCount?: number,
    wordsPerMinute?: number,
  ) {
    const session = await this.prisma.callSession.findFirst({
      where: { id: sessionId, userId },
    });
    if (!session) throw new NotFoundException('Session not found');
    if (session.status !== SessionStatus.ACTIVE) {
      return session;
    }

    const durationSeconds = Math.max(
      1,
      Math.floor((Date.now() - session.startedAt.getTime()) / 1000),
    );

    const encryptedTranscript = transcriptTurns
      ? this.crypto.encrypt(JSON.stringify(transcriptTurns))
      : session.encryptedTranscript;

    const updated = await this.prisma.callSession.update({
      where: { id: session.id },
      data: {
        status,
        endedAt: new Date(),
        durationSeconds,
        endReason,
        ...(userSpeechSeconds !== undefined ? { userSpeechSeconds } : {}),
        ...(interruptionCount !== undefined ? { interruptionCount } : {}),
        ...(wordsPerMinute !== undefined ? { wordsPerMinute } : {}),
        ...(encryptedTranscript ? { encryptedTranscript } : {}),
      },
    });

    // Trigger idempotent post-call analysis & streak qualification job
    await this.analysisQueue.add(
      'analyze-session',
      { sessionId: updated.id, userId },
      {
        jobId: `analysis:${updated.id}`,
        attempts: 3,
        backoff: { type: 'exponential', delay: 3000 },
      },
    );

    return updated;
  }
}
