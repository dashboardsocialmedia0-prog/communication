import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_card.dart';
import '../../auth/presentation/auth_controller.dart';

class LeaderboardScreen extends ConsumerStatefulWidget {
  const LeaderboardScreen({super.key});

  @override
  ConsumerState<LeaderboardScreen> createState() => _LeaderboardScreenState();
}

class _LeaderboardScreenState extends ConsumerState<LeaderboardScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref.read(dioProvider).get<Map<String, dynamic>>('/leaderboard');
      if (mounted) {
        setState(() {
          _data = res.data;
          _loading = false;
        });
      }
    } on DioException {
      if (mounted) {
        setState(() {
          _error = 'Unable to load leaderboard.';
          _loading = false;
        });
      }
    }
  }

  Color _medalColor(int rank, ColorScheme cs) {
    if (rank == 1) return AppColors.gold;
    if (rank == 2) return AppColors.silver;
    if (rank == 3) return AppColors.bronze;
    return cs.onSurfaceVariant;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final items = (_data?['items'] as List<dynamic>?) ?? [];
    final myRank = _data?['myRank'] as Map<String, dynamic>?;

    return Scaffold(
      appBar: AppBar(title: const Text('All Streaks')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? AppErrorState(message: _error!, onRetry: _load)
              : Column(
                  children: [
                    Expanded(
                      child: items.isEmpty
                          ? const AppEmptyState(
                              title: 'No streaks yet',
                              subtitle: 'Complete a 60-second practice call to appear on the leaderboard.',
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.all(AppSpacing.pageMargin),
                              itemCount: items.length,
                              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
                              itemBuilder: (ctx, idx) {
                                final e = items[idx] as Map<String, dynamic>;
                                final rank = e['rank'] as int;
                                return AppCard(
                                  elevated: rank <= 3,
                                  child: Row(
                                    children: [
                                      SizedBox(
                                        width: 36,
                                        child: Text(
                                          '#$rank',
                                          style: AppTheme.monoMedium(context)
                                              .copyWith(color: _medalColor(rank, cs)),
                                        ),
                                      ),
                                      Expanded(
                                        child: Text(
                                          e['displayName']?.toString() ?? '',
                                          style: tt.titleMedium,
                                        ),
                                      ),
                                      StreakBadge(streakDays: (e['currentStreak'] as int?) ?? 0),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    if (myRank != null)
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.pageMargin),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerLow,
                          border: Border(top: BorderSide(color: cs.outline)),
                        ),
                        child: Row(
                          children: [
                            Text('Your Rank #${myRank['rank']}', style: AppTheme.monoMedium(context)),
                            const Spacer(),
                            StreakBadge(streakDays: (myRank['currentStreak'] as int?) ?? 0),
                          ],
                        ),
                      ),
                  ],
                ),
    );
  }
}
