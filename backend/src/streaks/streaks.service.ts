import { Injectable } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { DateTime } from 'luxon';
import { PrismaService } from '../common/prisma/prisma.service';

export interface StreakUpdateResult {
  qualified: boolean;
  currentStreak: number;
  longestStreak: number;
  lastQualifyingDate: string | null;
}

/**
 * Pure deterministic streak transition function (easy to unit test).
 */
export function computeNextStreak(params: {
  currentStreak: number;
  longestStreak: number;
  lastQualifyingDate: string | null;
  sessionLocalDate: string;
}): { currentStreak: number; longestStreak: number; changed: boolean } {
  const { currentStreak, longestStreak, lastQualifyingDate, sessionLocalDate } = params;

  if (lastQualifyingDate === sessionLocalDate) {
    return { currentStreak, longestStreak, changed: false };
  }

  const sessionDay = DateTime.fromISO(sessionLocalDate, { zone: 'utc' });
  const yesterdayStr = sessionDay.minus({ days: 1 }).toISODate()!;

  const nextCurrent = lastQualifyingDate === yesterdayStr ? currentStreak + 1 : 1;
  const nextLongest = Math.max(longestStreak, nextCurrent);

  return { currentStreak: nextCurrent, longestStreak: nextLongest, changed: true };
}

@Injectable()
export class StreaksService {
  public readonly minValidSpeechSeconds: number;

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
  ) {
    this.minValidSpeechSeconds = this.config.get<number>('MIN_VALID_SPEECH_SECONDS', 60);
  }

  async recordQualifyingSession(
    userId: string,
    sessionId: string,
    sessionLocalDate: string,
    userSpeechSeconds: number,
  ): Promise<StreakUpdateResult> {
    if (userSpeechSeconds < this.minValidSpeechSeconds) {
      const user = await this.prisma.user.findUniqueOrThrow({
        where: { id: userId },
        select: { currentStreak: true, longestStreak: true, lastQualifyingDate: true },
      });
      return { qualified: false, ...user };
    }

    return this.prisma.$transaction(async (tx) => {
      const session = await tx.callSession.findUniqueOrThrow({ where: { id: sessionId } });
      if (session.streakQualified) {
        const user = await tx.user.findUniqueOrThrow({
          where: { id: userId },
          select: { currentStreak: true, longestStreak: true, lastQualifyingDate: true },
        });
        return { qualified: true, ...user };
      }

      const user = await tx.user.findUniqueOrThrow({
        where: { id: userId },
        select: { currentStreak: true, longestStreak: true, lastQualifyingDate: true },
      });

      const next = computeNextStreak({
        currentStreak: user.currentStreak,
        longestStreak: user.longestStreak,
        lastQualifyingDate: user.lastQualifyingDate,
        sessionLocalDate,
      });

      await tx.callSession.update({
        where: { id: sessionId },
        data: { streakQualified: true },
      });

      if (next.changed) {
        await tx.user.update({
          where: { id: userId },
          data: {
            currentStreak: next.currentStreak,
            longestStreak: next.longestStreak,
            lastQualifyingDate: sessionLocalDate,
            streakAchievedAt: new Date(),
          },
        });
      }

      return {
        qualified: true,
        currentStreak: next.currentStreak,
        longestStreak: next.longestStreak,
        lastQualifyingDate: next.changed ? sessionLocalDate : user.lastQualifyingDate,
      };
    });
  }

  async getStreakSummary(userId: string, year: number, month: number) {
    const user = await this.prisma.user.findUniqueOrThrow({
      where: { id: userId },
      select: {
        currentStreak: true,
        longestStreak: true,
        lastQualifyingDate: true,
        timezone: true,
      },
    });

    const tz = user.timezone || 'Asia/Kolkata';
    const today = DateTime.now().setZone(tz).toISODate()!;
    const yesterday = DateTime.now().setZone(tz).minus({ days: 1 }).toISODate()!;

    let effectiveStreak = user.currentStreak;
    if (
      user.currentStreak > 0 &&
      user.lastQualifyingDate &&
      user.lastQualifyingDate !== today &&
      user.lastQualifyingDate !== yesterday
    ) {
      effectiveStreak = 0;
      await this.prisma.user.update({
        where: { id: userId },
        data: { currentStreak: 0 },
      });
    }

    const prefix = `${year}-${String(month).padStart(2, '0')}`;
    const sessions = await this.prisma.callSession.findMany({
      where: {
        userId,
        streakQualified: true,
        localDate: { startsWith: prefix },
      },
      select: { localDate: true },
      distinct: ['localDate'],
      orderBy: { localDate: 'asc' },
    });

    return {
      currentStreak: effectiveStreak,
      longestStreak: user.longestStreak,
      lastQualifyingDate: user.lastQualifyingDate,
      practisedDates: sessions.map((s) => s.localDate),
      minValidSpeechSeconds: this.minValidSpeechSeconds,
    };
  }
}
