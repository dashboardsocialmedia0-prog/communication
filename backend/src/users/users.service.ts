import { Injectable, NotFoundException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { DateTime } from 'luxon';
import { EncryptionService } from '../common/crypto/encryption.service';
import { PrismaService } from '../common/prisma/prisma.service';

@Injectable()
export class UsersService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
    private readonly crypto: EncryptionService,
  ) {}

  async getProfile(userId: string) {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        name: true,
        email: true,
        phone: true,
        dateOfBirth: true,
        timezone: true,
        consentVersion: true,
        consentAcceptedAt: true,
        currentStreak: true,
        longestStreak: true,
        lastQualifyingDate: true,
        notificationPrefs: true,
        country: { select: { id: true, name: true, code: true } },
        state: { select: { id: true, name: true, code: true } },
        district: { select: { id: true, name: true } },
        createdAt: true,
      },
    });
    if (!user) throw new NotFoundException('User not found');

    // Lazy streak reset check on read path
    const todayLocal = DateTime.now().setZone(user.timezone || 'Asia/Kolkata').toISODate()!;
    const yesterdayLocal = DateTime.now()
      .setZone(user.timezone || 'Asia/Kolkata')
      .minus({ days: 1 })
      .toISODate()!;

    let effectiveStreak = user.currentStreak;
    if (
      user.currentStreak > 0 &&
      user.lastQualifyingDate &&
      user.lastQualifyingDate !== todayLocal &&
      user.lastQualifyingDate !== yesterdayLocal
    ) {
      effectiveStreak = 0;
      await this.prisma.user.update({
        where: { id: userId },
        data: { currentStreak: 0 },
      });
    }

    return {
      ...user,
      currentStreak: effectiveStreak,
      requiresConsent:
        user.consentVersion !== this.config.get<string>('CURRENT_CONSENT_VERSION', '1.0.0'),
    };
  }

  async recordConsent(userId: string) {
    const version = this.config.get<string>('CURRENT_CONSENT_VERSION', '1.0.0');
    const updated = await this.prisma.user.update({
      where: { id: userId },
      data: {
        consentVersion: version,
        consentAcceptedAt: new Date(),
      },
      select: { consentVersion: true, consentAcceptedAt: true },
    });
    return updated;
  }

  async updateTimezone(userId: string, timezone: string) {
    const dt = DateTime.now().setZone(timezone);
    if (!dt.isValid) {
      throw new NotFoundException('Invalid IANA timezone');
    }
    return this.prisma.user.update({
      where: { id: userId },
      data: { timezone },
      select: { timezone: true },
    });
  }

  async exportMyData(userId: string) {
    const [user, sessions, reports, dailyUsages] = await Promise.all([
      this.prisma.user.findUnique({
        where: { id: userId },
        select: {
          id: true,
          name: true,
          email: true,
          phone: true,
          dateOfBirth: true,
          timezone: true,
          consentVersion: true,
          consentAcceptedAt: true,
          currentStreak: true,
          longestStreak: true,
          createdAt: true,
        },
      }),
      this.prisma.callSession.findMany({
        where: { userId },
        orderBy: { startedAt: 'desc' },
      }),
      this.prisma.conversationReport.findMany({
        where: { userId },
        orderBy: { createdAt: 'desc' },
      }),
      this.prisma.dailyUsage.findMany({
        where: { userId },
        orderBy: { localDate: 'desc' },
      }),
    ]);

    const decryptedSessions = sessions.map((s) => ({
      id: s.id,
      localDate: s.localDate,
      startedAt: s.startedAt,
      endedAt: s.endedAt,
      durationSeconds: s.durationSeconds,
      userSpeechSeconds: s.userSpeechSeconds,
      languageDetected: s.languageDetected,
      transcript: s.encryptedTranscript
        ? JSON.parse(this.crypto.decrypt(s.encryptedTranscript))
        : [],
    }));

    return {
      exportedAt: new Date().toISOString(),
      user,
      dailyUsages,
      sessions: decryptedSessions,
      reports,
    };
  }

  async deleteMyData(userId: string) {
    await this.prisma.user.delete({ where: { id: userId } });
    return { message: 'Account and all associated data permanently deleted' };
  }
}
