import { UnauthorizedException } from '@nestjs/common';
import { ConfigService } from '@nestjs/config';
import { JwtService } from '@nestjs/jwt';
import { EncryptionService } from '../common/crypto/encryption.service';
import { AuthService } from './auth.service';

describe('AuthService refresh token rotation & reuse detection', () => {
  const config = new ConfigService({
    JWT_ACCESS_SECRET: '0123456789abcdef0123456789abcdef',
    JWT_ACCESS_EXPIRES_IN: '15m',
    JWT_REFRESH_EXPIRES_DAYS: 30,
    TRANSCRIPT_ENCRYPTION_KEY: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  });
  const crypto = new EncryptionService(config);
  const jwt = new JwtService({});

  it('revokes entire token family when a previously rotated refresh token is reused', async () => {
    const updateMany = jest.fn().mockResolvedValue({ count: 2 });
    const mockPrisma: any = {
      refreshToken: {
        findUnique: jest.fn().mockResolvedValue({
          id: 'tok-1',
          familyId: 'fam-1',
          userId: 'user-1',
          revokedAt: new Date(),
          replacedByTokenId: 'tok-2',
          expiresAt: new Date(Date.now() + 86400000),
          user: { id: 'user-1', email: 'a@b.com' },
        }),
        updateMany,
      },
    };
    const mockRedis: any = { client: {} };

    const auth = new AuthService(mockPrisma, mockRedis, jwt, config, crypto);
    await expect(
      auth.refresh({ refreshToken: 'reused-raw-token' }, { ip: '127.0.0.1', userAgent: 'jest' }),
    ).rejects.toThrow(UnauthorizedException);

    expect(updateMany).toHaveBeenCalledWith({
      where: { familyId: 'fam-1', revokedAt: null },
      data: { revokedAt: expect.any(Date) },
    });
  });
});
