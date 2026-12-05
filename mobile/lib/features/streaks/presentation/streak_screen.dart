import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_card.dart';
import '../../auth/presentation/auth_controller.dart';

class StreakScreen extends ConsumerStatefulWidget {
  const StreakScreen({super.key});

  @override
  ConsumerState<StreakScreen> createState() => _StreakScreenState();
}

class _StreakScreenState extends ConsumerState<StreakScreen> {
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
      final now = DateTime.now();
      final res = await ref.read(dioProvider).get<Map<String, dynamic>>(
        '/streaks/me',
        queryParameters: {'year': now.year, 'month': now.month},
      );
      if (mounted) {
        setState(() {
          _data = res.data;
          _loading = false;
        });
      }
    } on DioException {
      if (mounted) {
        setState(() {
          _error = 'Failed to load streak data.';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final practised = Set<String>.from((_data?['practisedDates'] as List<dynamic>?) ?? []);
    final now = DateTime.now();
    final daysInMonth = DateUtils.getDaysInMonth(now.year, now.month);

    return Scaffold(
      appBar: AppBar(title: const Text('Streak')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? AppErrorState(message: _error!, onRetry: _load)
              : ListView(
                  padding: const EdgeInsets.all(AppSpacing.pageMargin),
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: AppCard(
                            elevated: true,
                            child: Column(
                              children: [
                                Text('Current Streak', style: tt.labelMedium),
                                const SizedBox(height: AppSpacing.sm),
                                Text('${_data?['currentStreak'] ?? 0}', style: AppTheme.monoLarge(context)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: AppCard(
                            child: Column(
                              children: [
                                Text('Longest Streak', style: tt.labelMedium),
                                const SizedBox(height: AppSpacing.sm),
                                Text('${_data?['longestStreak'] ?? 0}', style: AppTheme.monoLarge(context)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    Text('This Month', style: tt.titleLarge),
                    const SizedBox(height: AppSpacing.md),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 7,
                        mainAxisSpacing: AppSpacing.sm,
                        crossAxisSpacing: AppSpacing.sm,
                      ),
                      itemCount: daysInMonth,
                      itemBuilder: (ctx, idx) {
                        final day = idx + 1;
                        final key =
                            '${now.year}-${now.month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
                        final active = practised.contains(key);
                        return Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: active ? cs.primary : cs.surfaceContainer,
                            borderRadius: BorderRadius.circular(AppRadii.sm),
                            border: Border.all(color: cs.outline),
                          ),
                          child: Text(
                            '$day',
                            style: AppTheme.monoMedium(context).copyWith(
                              color: active ? cs.onPrimary : cs.onSurfaceVariant,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
    );
  }
}
