import { computeNextStreak } from './streaks.service';

describe('computeNextStreak', () => {
  it('starts a streak at 1 on the first qualifying day', () => {
    const res = computeNextStreak({
      currentStreak: 0,
      longestStreak: 0,
      lastQualifyingDate: null,
      sessionLocalDate: '2026-12-05',
    });
    expect(res).toEqual({ currentStreak: 1, longestStreak: 1, changed: true });
  });

  it('does not change streak when practising again on the same local day', () => {
    const res = computeNextStreak({
      currentStreak: 4,
      longestStreak: 7,
      lastQualifyingDate: '2026-12-05',
      sessionLocalDate: '2026-12-05',
    });
    expect(res).toEqual({ currentStreak: 4, longestStreak: 7, changed: false });
  });

  it('increments streak when last qualifying date was yesterday', () => {
    const res = computeNextStreak({
      currentStreak: 4,
      longestStreak: 4,
      lastQualifyingDate: '2026-12-04',
      sessionLocalDate: '2026-12-05',
    });
    expect(res).toEqual({ currentStreak: 5, longestStreak: 5, changed: true });
  });

  it('resets currentStreak to 1 while preserving longestStreak after a missed day', () => {
    const res = computeNextStreak({
      currentStreak: 6,
      longestStreak: 10,
      lastQualifyingDate: '2026-12-02',
      sessionLocalDate: '2026-12-05',
    });
    expect(res).toEqual({ currentStreak: 1, longestStreak: 10, changed: true });
  });
});
