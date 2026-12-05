import { Injectable, Logger } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { NotificationType } from '@prisma/client';
import * as admin from 'firebase-admin';
import { PrismaService } from '../common/prisma/prisma.service';

@Injectable()
export class NotificationsService {
  private readonly logger = new Logger(NotificationsService.name);
  private fcmEnabled = false;

  constructor(
    private readonly prisma: PrismaService,
    private readonly config: ConfigService,
  ) {
    const projectId = this.config.get<string>('FIREBASE_PROJECT_ID');
    const clientEmail = this.config.get<string>('FIREBASE_CLIENT_EMAIL');
    const privateKey = this.config.get<string>('FIREBASE_PRIVATE_KEY');

    if (projectId && clientEmail && privateKey) {
      if (admin.apps.length === 0) {
        admin.initializeApp({
          credential: admin.credential.cert({
            projectId,
            clientEmail,
            privateKey: privateKey.replace(/\\n/g, '\n'),
          }),
        });
      }
      this.fcmEnabled = true;
    }
  }

  async registerToken(userId: string, fcmToken: string, platform: string, deviceId: string) {
    return this.prisma.deviceToken.upsert({
      where: { fcmToken },
      update: { userId, platform, deviceId },
      create: { userId, fcmToken, platform, deviceId },
    });
  }

  async updatePreferences(userId: string, prefs: Record<string, boolean>) {
    return this.prisma.user.update({
      where: { id: userId },
      data: { notificationPrefs: prefs },
      select: { notificationPrefs: true },
    });
  }

  async sendDedupedNotification(params: {
    userId: string;
    type: NotificationType;
    dateKey: string;
    title: string;
    body: string;
    deepLink: string;
  }) {
    const dedupeKey = `${params.userId}:${params.type}:${params.dateKey}`;

    const user = await this.prisma.user.findUnique({
      where: { id: params.userId },
      select: { notificationPrefs: true, deviceTokens: true },
    });
    if (!user) return;

    const prefs = (user.notificationPrefs || {}) as Record<string, boolean>;
    if (prefs[params.type] === false) return;

    // Dedupe via unique constraint
    try {
      await this.prisma.notificationLog.create({
        data: {
          userId: params.userId,
          dedupeKey,
          type: params.type,
          title: params.title,
          body: params.body,
        },
      });
    } catch {
      return; // Already sent for this (user, type, date)
    }

    if (!this.fcmEnabled || user.deviceTokens.length === 0) return;

    for (const dt of user.deviceTokens) {
      try {
        await admin.messaging().send({
          token: dt.fcmToken,
          notification: { title: params.title, body: params.body },
          data: { type: params.type, deepLink: params.deepLink },
        });
      } catch (err: any) {
        const code = err?.errorInfo?.code || '';
        if (code === 'messaging/registration-token-not-registered') {
          await this.prisma.deviceToken.deleteMany({ where: { fcmToken: dt.fcmToken } });
          this.logger.log('Removed UNREGISTERED FCM token');
        }
      }
    }
  }
}
