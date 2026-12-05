import {
  BadRequestException,
  ConflictException,
  HttpException,
  HttpStatus,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import * as argon2 from 'argon2';
import { DateTime } from 'luxon';
import { EncryptionService } from '../common/crypto/encryption.service';
import { PrismaService } from '../common/prisma/prisma.service';
import { RedisService } from '../common/redis/redis.service';
import {
  ForgotPasswordVerifyDto,
  LoginDto,
  LogoutDto,
  RefreshTokenDto,
  RegisterDto,
  ResetPasswordDto,
} from './dto/auth.dto';

export interface RequestMeta {
  ip: string;
  userAgent: string;
}

@Injectable()
export class AuthService {
  private readonly refreshExpiresDays: number;
  private readonly loginMaxAttempts: number;
  private readonly loginLockoutSeconds: number;
  private readonly forgotMaxAttempts: number;
  private readonly forgotWindowSeconds: number;
  private readonly defaultTimezone: string;

  constructor(
    private readonly prisma: PrismaService,
    private readonly redis: RedisService,
    private readonly jwtService: JwtService,
    private readonly config: ConfigService,
    private readonly crypto: EncryptionService,
  ) {
    this.refreshExpiresDays = this.config.get<number>('JWT_REFRESH_EXPIRES_DAYS', 30);
    this.loginMaxAttempts = this.config.get<number>('LOGIN_MAX_ATTEMPTS', 5);
    this.loginLockoutSeconds = this.config.get<number>('LOGIN_LOCKOUT_SECONDS', 900);
    this.forgotMaxAttempts = this.config.get<number>('FORGOT_PWD_MAX_ATTEMPTS', 5);
    this.forgotWindowSeconds = this.config.get<number>('FORGOT_PWD_WINDOW_SECONDS', 900);
    this.defaultTimezone = this.config.get<string>('DEFAULT_TIMEZONE', 'Asia/Kolkata');
  }

  async register(dto: RegisterDto, meta: RequestMeta) {
    if (dto.password !== dto.confirmPassword) {
      throw new BadRequestException('Passwords do not match');
    }

    const dob = DateTime.fromISO(dto.dateOfBirth, { zone: 'utc' });
    if (!dob.isValid) {
      throw new BadRequestException('Invalid date of birth');
    }
    const age = DateTime.utc().diff(dob, 'years').years;
    if (age < 13) {
      throw new BadRequestException('You must be at least 13 years old to register');
    }

    const district = await this.prisma.district.findUnique({
      where: { id: dto.districtId },
      include: { state: true },
    });
    if (
      !district ||
      district.stateId !== dto.stateId ||
      district.state.countryId !== dto.countryId
    ) {
      throw new BadRequestException('Invalid country, state, or district selection');
    }

    const email = dto.email.trim().toLowerCase();
    const existing = await this.prisma.user.findFirst({
      where: { OR: [{ email }, { phone: dto.phone }] },
      select: { email: true, phone: true },
    });
    if (existing) {
      if (existing.email === email) {
        throw new ConflictException('An account with this email already exists');
      }
      throw new ConflictException('An account with this phone number already exists');
    }

    const passwordHash = await argon2.hash(dto.password, {
      type: argon2.argon2id,
      memoryCost: 65536,
      timeCost: 3,
      parallelism: 1,
    });

    const user = await this.prisma.user.create({
      data: {
        name: dto.name,
        email,
        phone: dto.phone,
        dateOfBirth: dob.toJSDate(),
        countryId: dto.countryId,
        stateId: dto.stateId,
        districtId: dto.districtId,
        passwordHash,
        timezone: dto.timezone || this.defaultTimezone,
      },
      select: {
        id: true,
        name: true,
        email: true,
        phone: true,
        dateOfBirth: true,
        timezone: true,
        currentStreak: true,
        longestStreak: true,
      },
    });

    const tokens = await this.issueTokenPair(
      user.id,
      user.email,
      dto.deviceId || 'unknown',
      meta,
    );

    return { user, ...tokens };
  }

  async login(dto: LoginDto, meta: RequestMeta) {
    const normalizedId = dto.identifier.includes('@')
      ? dto.identifier.toLowerCase()
      : dto.identifier;

    const lockKey = `auth:lock:${this.crypto.sha256(normalizedId)}`;
    const attempts = Number((await this.redis.client.get(lockKey)) || '0');
    if (attempts >= this.loginMaxAttempts) {
      const ttl = await this.redis.client.ttl(lockKey);
      throw new HttpException(
        {
          code: 'ACCOUNT_LOCKED',
          message: 'Too many failed login attempts. Please try again later.',
          retryAfterSeconds: ttl > 0 ? ttl : this.loginLockoutSeconds,
        },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }

    const user = await this.prisma.user.findFirst({
      where: dto.identifier.includes('@')
        ? { email: normalizedId }
        : { phone: normalizedId },
    });

    let valid = false;
    if (user) {
      valid = await argon2.verify(user.passwordHash, dto.password);
    } else {
      // Constant-work dummy hash verification to prevent timing user enumeration
      await argon2.hash('dummy-password-for-timing', { type: argon2.argon2id });
    }

    if (!user || !valid) {
      const newCount = await this.redis.client.incr(lockKey);
      if (newCount === 1) {
        await this.redis.client.expire(lockKey, this.loginLockoutSeconds);
      }
      throw new UnauthorizedException('Invalid credentials');
    }

    await this.redis.client.del(lockKey);

    const tokens = await this.issueTokenPair(
      user.id,
      user.email,
      dto.deviceId || 'unknown',
      meta,
    );

    return {
      user: {
        id: user.id,
        name: user.name,
        email: user.email,
        phone: user.phone,
        dateOfBirth: user.dateOfBirth,
        timezone: user.timezone,
        currentStreak: user.currentStreak,
        longestStreak: user.longestStreak,
        consentVersion: user.consentVersion,
      },
      ...tokens,
    };
  }

  async refresh(dto: RefreshTokenDto, meta: RequestMeta) {
    const tokenHash = this.crypto.sha256(dto.refreshToken);
    const stored = await this.prisma.refreshToken.findUnique({
      where: { tokenHash },
      include: { user: true },
    });

    if (!stored) {
      throw new UnauthorizedException('Invalid refresh token');
    }

    // Reuse detection: if token was already revoked or replaced, revoke the entire family!
    if (stored.revokedAt || stored.replacedByTokenId) {
      await this.prisma.refreshToken.updateMany({
        where: { familyId: stored.familyId, revokedAt: null },
        data: { revokedAt: new Date() },
      });
      throw new UnauthorizedException('Refresh token reuse detected. Please log in again.');
    }

    if (stored.expiresAt < new Date()) {
      await this.prisma.refreshToken.update({
        where: { id: stored.id },
        data: { revokedAt: new Date() },
      });
      throw new UnauthorizedException('Refresh token expired');
    }

    const newRawRefresh = this.crypto.randomToken(48);
    const newHash = this.crypto.sha256(newRawRefresh);
    const expiresAt = DateTime.utc().plus({ days: this.refreshExpiresDays }).toJSDate();

    const newToken = await this.prisma.$transaction(async (tx) => {
      const created = await tx.refreshToken.create({
        data: {
          tokenHash: newHash,
          familyId: stored.familyId,
          userId: stored.userId,
          deviceId: dto.deviceId || stored.deviceId,
          ipAddress: meta.ip,
          userAgent: meta.userAgent,
          expiresAt,
        },
      });

      await tx.refreshToken.update({
        where: { id: stored.id },
        data: {
          revokedAt: new Date(),
          replacedByTokenId: created.id,
        },
      });

      return created;
    });

    const accessToken = await this.signAccessToken(stored.user.id, stored.user.email);

    return {
      accessToken,
      refreshToken: newRawRefresh,
      expiresAt: newToken.expiresAt.toISOString(),
    };
  }

  async forgotPasswordVerify(dto: ForgotPasswordVerifyDto, ip: string) {
    const email = dto.email.trim().toLowerCase();
    const ipKey = `auth:forgot:ip:${this.crypto.sha256(ip)}`;
    const emailKey = `auth:forgot:email:${this.crypto.sha256(email)}`;

    const [ipCount, emailCount] = await Promise.all([
      this.redis.client.incr(ipKey),
      this.redis.client.incr(emailKey),
    ]);
    if (ipCount === 1) await this.redis.client.expire(ipKey, this.forgotWindowSeconds);
    if (emailCount === 1) await this.redis.client.expire(emailKey, this.forgotWindowSeconds);

    if (ipCount > this.forgotMaxAttempts || emailCount > this.forgotMaxAttempts) {
      throw new HttpException(
        {
          code: 'RATE_LIMITED',
          message: 'Too many password reset attempts. Please try again later.',
        },
        HttpStatus.TOO_MANY_REQUESTS,
      );
    }

    const user = await this.prisma.user.findUnique({
      where: { email },
      select: { id: true, email: true, dateOfBirth: true },
    });

    const submittedDob = DateTime.fromISO(dto.dateOfBirth, { zone: 'utc' }).toISODate() || '';
    const storedDob = user
      ? DateTime.fromJSDate(user.dateOfBirth, { zone: 'utc' }).toISODate() || ''
      : '0000-00-00';

    const emailMatch = this.crypto.constantTimeEqual(email, user?.email || '');
    const dobMatch = this.crypto.constantTimeEqual(submittedDob, storedDob);

    if (!user || !emailMatch || !dobMatch) {
      return {
        message: 'If the details match, you can continue',
        resetToken: null,
      };
    }

    const rawResetToken = this.crypto.randomToken(32); // 256-bit
    const tokenHash = this.crypto.sha256(rawResetToken);
    const expiresAt = DateTime.utc().plus({ minutes: 10 }).toJSDate();

    await this.prisma.passwordResetToken.create({
      data: {
        tokenHash,
        userId: user.id,
        expiresAt,
      },
    });

    return {
      message: 'If the details match, you can continue',
      resetToken: rawResetToken,
    };
  }

  async resetPassword(dto: ResetPasswordDto) {
    if (dto.newPassword !== dto.confirmPassword) {
      throw new BadRequestException('Passwords do not match');
    }

    const tokenHash = this.crypto.sha256(dto.resetToken);
    const resetRecord = await this.prisma.passwordResetToken.findUnique({
      where: { tokenHash },
    });

    if (!resetRecord || resetRecord.usedAt || resetRecord.expiresAt < new Date()) {
      throw new BadRequestException('Invalid or expired reset token');
    }

    const passwordHash = await argon2.hash(dto.newPassword, {
      type: argon2.argon2id,
      memoryCost: 65536,
      timeCost: 3,
      parallelism: 1,
    });

    await this.prisma.$transaction([
      this.prisma.user.update({
        where: { id: resetRecord.userId },
        data: { passwordHash },
      }),
      this.prisma.refreshToken.updateMany({
        where: { userId: resetRecord.userId, revokedAt: null },
        data: { revokedAt: new Date() },
      }),
      this.prisma.passwordResetToken.delete({
        where: { id: resetRecord.id },
      }),
    ]);

    return { message: 'Password updated successfully' };
  }

  async logout(userId: string, dto: LogoutDto) {
    if (dto.refreshToken) {
      const tokenHash = this.crypto.sha256(dto.refreshToken);
      await this.prisma.refreshToken.updateMany({
        where: { tokenHash, userId, revokedAt: null },
        data: { revokedAt: new Date() },
      });
    }

    if (dto.fcmToken) {
      await this.prisma.deviceToken.deleteMany({
        where: { userId, fcmToken: dto.fcmToken },
      });
    }

    return { message: 'Signed out successfully' };
  }

  async issueWsTicket(userId: string, email: string) {
    const ticket = await this.jwtService.signAsync(
      { sub: userId, email, type: 'ws_ticket' },
      {
        secret: this.config.getOrThrow<string>('WS_TICKET_SECRET'),
        expiresIn: '60s',
      },
    );
    return { ticket, expiresInSeconds: 60 };
  }

  private async issueTokenPair(
    userId: string,
    email: string,
    deviceId: string,
    meta: RequestMeta,
  ) {
    const accessToken = await this.signAccessToken(userId, email);
    const rawRefresh = this.crypto.randomToken(48);
    const tokenHash = this.crypto.sha256(rawRefresh);
    const familyId = this.crypto.randomToken(16);
    const expiresAt = DateTime.utc().plus({ days: this.refreshExpiresDays }).toJSDate();

    await this.prisma.refreshToken.create({
      data: {
        tokenHash,
        familyId,
        userId,
        deviceId,
        ipAddress: meta.ip,
        userAgent: meta.userAgent,
        expiresAt,
      },
    });

    return {
      accessToken,
      refreshToken: rawRefresh,
      expiresAt: expiresAt.toISOString(),
    };
  }

  private async signAccessToken(userId: string, email: string): Promise<string> {
    return this.jwtService.signAsync(
      { sub: userId, email },
      {
        secret: this.config.getOrThrow<string>('JWT_ACCESS_SECRET'),
        expiresIn: this.config.get<string>('JWT_ACCESS_EXPIRES_IN', '15m'),
      },
    );
  }
}
