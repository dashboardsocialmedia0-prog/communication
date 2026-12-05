import { Processor, WorkerHost } from '@nestjs/bullmq';
import { Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { NotificationType, ReportStatus } from '@prisma/client';
import { Job } from 'bullmq';
import { z } from 'zod';
import { EncryptionService } from '../common/crypto/encryption.service';
import { PrismaService } from '../common/prisma/prisma.service';
import { LeaderboardService } from '../leaderboard/leaderboard.service';
import { NotificationsService } from '../notifications/notifications.service';
import { StreaksService } from '../streaks/streaks.service';
import { VoicePipelineAdapters } from '../voice-gateway/adapters/voice-adapters';

const ReportRubricSchema = z.object({
  overallScore: z.number().int().min(0).max(100),
  toneScore: z.number().int().min(0).max(100),
  politenessScore: z.number().int().min(0).max(100),
  empathyScore: z.number().int().min(0).max(100),
  problemSolvingScore: z.number().int().min(0).max(100),
  emotionalControlScore: z.number().int().min(0).max(100),
  scenarioCorrectnessScore: z.number().int().min(0).max(100),
  strengths: z.array(z.string()).min(1).max(6),
  mistakes: z.array(
    z.object({
      quote: z.string(),
      timestampIso: z.string(),
      issue: z.string(),
    }),
  ),
  improvedPhrases: z.array(
    z.object({
      original: z.string(),
      improved: z.string(),
    }),
  ),
  nextRecommendation: z.string().min(10),
});

@Processor('analysis')
export class AnalysisProcessor extends WorkerHost {
  private readonly logger = new Logger(AnalysisProcessor.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly crypto: EncryptionService,
    private readonly streaksService: StreaksService,
    private readonly leaderboardService: LeaderboardService,
    private readonly notificationsService: NotificationsService,
    private readonly adapters: VoicePipelineAdapters,
  ) {
    super();
  }

  async process(job: Job<{ sessionId: string; userId: string }>) {
    const { sessionId, userId } = job.data;
    const rubricVersion = this.config.get<string>('RUBRIC_VERSION', '1.0.0');

    const session = await this.prisma.callSession.findUnique({
      where: { id: sessionId },
      include: { scenario: true, report: true },
    });
    if (!session) return;

    // 1. Evaluate streak qualification & update leaderboard
    const streakRes = await this.streaksService.recordQualifyingSession(
      userId,
      session.id,
      session.localDate,
      session.userSpeechSeconds,
    );
    if (streakRes.qualified) {
      await this.leaderboardService.updateUserScore(
        userId,
        streakRes.currentStreak,
        streakRes.longestStreak,
        new Date(),
      );
    }

    if (session.report && session.report.status !== ReportStatus.PENDING) {
      return; // Idempotent guard
    }

    const transcript: any[] = session.encryptedTranscript
      ? JSON.parse(this.crypto.decrypt(session.encryptedTranscript))
      : [];
    const userTurns = transcript.filter((t) => t.speaker === 'user');

    // Silent or very short sessions produce "insufficient data", never a fake score
    if (session.userSpeechSeconds < 15 || userTurns.length < 2) {
      await this.prisma.conversationReport.upsert({
        where: { sessionId },
        create: {
          sessionId,
          userId,
          rubricVersion,
          status: ReportStatus.INSUFFICIENT_DATA,
          insufficientDataReason:
            'Session was too short or had insufficient user speech to generate a reliable evaluation.',
        },
        update: {
          status: ReportStatus.INSUFFICIENT_DATA,
          insufficientDataReason:
            'Session was too short or had insufficient user speech to generate a reliable evaluation.',
        },
      });
      return;
    }

    const prompt = [
      `You are an objective communication coach evaluating a customer-service practice call (rubric v${rubricVersion}).`,
      `Scenario: ${session.scenario.title} (${session.scenario.industry}) - ${session.scenario.issue}`,
      `Real-time signals: interruptions=${session.interruptionCount}, speakingPaceWpm=${session.wordsPerMinute}.`,
      `Diarised transcript JSON:\n${JSON.stringify(transcript)}`,
      `Return ONLY valid JSON matching this exact schema (scores 0..100):`,
      `{"overallScore":int,"toneScore":int,"politenessScore":int,"empathyScore":int,"problemSolvingScore":int,"emotionalControlScore":int,"scenarioCorrectnessScore":int,"strengths":[string],"mistakes":[{"quote":string,"timestampIso":string,"issue":string}],"improvedPhrases":[{"original":string,"improved":string}],"nextRecommendation":string}`,
    ].join('\n');

    let parsed: z.infer<typeof ReportRubricSchema> | null = null;
    for (let attempt = 1; attempt <= 2; attempt++) {
      let raw = '';
      for await (const delta of this.adapters.streamLlm(
        [{ role: 'system', content: prompt }],
        AbortSignal.timeout(25000),
      )) {
        raw += delta;
      }

      const jsonMatch = raw.match(/\{[\s\S]*\}/);
      if (jsonMatch) {
        try {
          const candidate = JSON.parse(jsonMatch[0]);
          const result = ReportRubricSchema.safeParse(candidate);
          if (result.success) {
            parsed = result.data;
            break;
          }
        } catch {
          this.logger.warn(`Report JSON parse failed on attempt ${attempt}`);
        }
      }
    }

    if (!parsed) {
      throw new Error('Failed to generate valid schema-compliant report');
    }

    const report = await this.prisma.conversationReport.upsert({
      where: { sessionId },
      create: {
        sessionId,
        userId,
        rubricVersion,
        status: ReportStatus.COMPLETED,
        ...parsed,
      },
      update: {
        status: ReportStatus.COMPLETED,
        ...parsed,
      },
    });

    await this.notificationsService.sendDedupedNotification({
      userId,
      type: NotificationType.REPORT_READY,
      dateKey: sessionId,
      title: 'Your Subha report is ready',
      body: `Overall score: ${report.overallScore}/100. Tap to review insights and suggestions.`,
      deepLink: `/reports/${report.id}`,
    });
  }
}
