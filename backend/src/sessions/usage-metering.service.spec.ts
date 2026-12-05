import { ConfigService } from '@nestjs/config';
import { UsageMeteringService } from './sessions.service';

describe('UsageMeteringService', () => {
  const store = new Map<string, string>();
  const mockRedis: any = {
    client: {
      get: jest.fn(async (k: string) => store.get(k) ?? null),
      set: jest.fn(async (k: string, v: string) => {
        store.set(k, v);
        return 'OK';
      }),
      exists: jest.fn(async (k: string) => (store.has(k) ? 1 : 0)),
      incrby: jest.fn(async (k: string, d: number) => {
        const next = Number(store.get(k) ?? '0') + d;
        store.set(k, String(next));
        return next;
      }),
    },
  };

  const mockPrisma: any = {
    dailyUsage: {
      findUnique: jest.fn(async () => null),
      upsert: jest.fn(async () => ({})),
    },
  };

  const config = new ConfigService({
    DAILY_LIMIT_SECONDS: 3600,
    DAILY_WARNING_SECONDS: 3300,
  });

  beforeEach(() => {
    store.clear();
    jest.clearAllMocks();
  });

  it('triggers warning at 55 minutes and limitReached at 60 minutes', async () => {
    const service = new UsageMeteringService(mockPrisma, mockRedis, config);
    store.set('usage:u1:2026-12-05', '3295');

    const warnSnap = await service.recordSeconds('u1', '2026-12-05', 5);
    expect(warnSnap.secondsUsed).toBe(3300);
    expect(warnSnap.justCrossedWarning).toBe(true);
    expect(warnSnap.limitReached).toBe(false);

    store.set('usage:u1:2026-12-05', '3595');
    const limitSnap = await service.recordSeconds('u1', '2026-12-05', 5);
    expect(limitSnap.secondsUsed).toBe(3600);
    expect(limitSnap.remainingSeconds).toBe(0);
    expect(limitSnap.limitReached).toBe(true);
  });
});
