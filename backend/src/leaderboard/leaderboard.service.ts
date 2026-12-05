import { Injectable } from '@nestjs/common';
import { PrismaService } from '../common/prisma/prisma.service';
import { RedisService } from '../common/redis/redis.service';

const LEADERBOARD_KEY = 'leaderboard:streaks';

@Injectable()
export class LeaderboardService {
  constructor(
    private readonly prisma: PrismaService,
    private readonly redis: RedisService,
  ) {}

  /**
   * Deterministic composite score:
   * - Primary: currentStreak
   * - Secondary: longestStreak
   * - Tertiary: earliest streakAchievedAt (smaller timestamp -> slightly higher score)
   */
  computeCompositeScore(currentStreak: number, longestStreak: number, achievedAt: Date | null): number {
    const tsSeconds = achievedAt ? Math.floor(achievedAt.getTime() / 1000) : 9999999999;
    const invTime = Math.max(0, 9999999999 - tsSeconds) / 1e10;
    return currentStreak * 1e6 + longestStreak * 1e2 + invTime;
  }

  async updateUserScore(userId: string, currentStreak: number, longestStreak: number, achievedAt: Date | null) {
    const score = this.computeCompositeScore(currentStreak, longestStreak, achievedAt);
    await this.redis.client.zadd(LEADERBOARD_KEY, score, userId);
  }

  async rebuildFromDb() {
    const users = await this.prisma.user.findMany({
      select: { id: true, currentStreak: true, longestStreak: true, streakAchievedAt: true },
    });
    if (users.length === 0) return;

    const pipeline = this.redis.client.pipeline();
    pipeline.del(LEADERBOARD_KEY);
    for (const u of users) {
      const score = this.computeCompositeScore(u.currentStreak, u.longestStreak, u.streakAchievedAt);
      pipeline.zadd(LEADERBOARD_KEY, score, u.id);
    }
    await pipeline.exec();
  }

  async getLeaderboard(currentUserId: string, page = 1, limit = 20) {
    const count = await this.redis.client.zcard(LEADERBOARD_KEY);
    if (count === 0) {
      await this.rebuildFromDb();
    }

    const start = (page - 1) * limit;
    const end = start + limit - 1;

    const [top3Ids, pageIds, myZeroRank, totalUsers] = await Promise.all([
      this.redis.client.zrevrange(LEADERBOARD_KEY, 0, 2),
      this.redis.client.zrevrange(LEADERBOARD_KEY, start, end),
      this.redis.client.zrevrank(LEADERBOARD_KEY, currentUserId),
      this.redis.client.zcard(LEADERBOARD_KEY),
    ]);

    const allIds = Array.from(new Set([...top3Ids, ...pageIds, currentUserId]));
    const users = await this.prisma.user.findMany({
      where: { id: { in: allIds } },
      select: {
        id: true,
        name: true, // Display name only; never email or phone
        currentStreak: true,
        longestStreak: true,
      },
    });
    const userMap = new Map(users.map((u) => [u.id, u]));

    const mapEntries = (ids: string[], offset: number) =>
      ids
        .map((id, idx) => {
          const u = userMap.get(id);
          if (!u) return null;
          return {
            rank: offset + idx + 1,
            userId: u.id,
            displayName: u.name,
            currentStreak: u.currentStreak,
            longestStreak: u.longestStreak,
            isMe: u.id === currentUserId,
          };
        })
        .filter(Boolean);

    const meUser = userMap.get(currentUserId);
    return {
      top3: mapEntries(top3Ids, 0),
      items: mapEntries(pageIds, start),
      myRank: meUser
        ? {
            rank: myZeroRank !== null ? myZeroRank + 1 : totalUsers,
            userId: meUser.id,
            displayName: meUser.name,
            currentStreak: meUser.currentStreak,
            longestStreak: meUser.longestStreak,
          }
        : null,
      pagination: { page, limit, total: totalUsers },
    };
  }
}
