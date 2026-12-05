import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../../main.dart';
import '../../auth/presentation/auth_controller.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _profile;
  Map<String, dynamic>? _usage;
  List<dynamic> _scenarios = [];
  List<dynamic> _reports = [];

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
    final dio = ref.read(dioProvider);
    try {
      final results = await Future.wait<Response<dynamic>>([
        dio.get<Map<String, dynamic>>('/users/me'),
        dio.get<Map<String, dynamic>>('/sessions/usage/today'),
        dio.get<List<dynamic>>('/scenarios'),
        dio.get<Map<String, dynamic>>('/reports', queryParameters: {'limit': 5}),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = results[0].data as Map<String, dynamic>?;
        _usage = results[1].data as Map<String, dynamic>?;
        _scenarios = (results[2].data as List<dynamic>?) ?? [];
        _reports = ((results[3].data as Map<String, dynamic>?)?['items'] as List<dynamic>?) ?? [];
        _loading = false;
      });
    } on DioException {
      if (mounted) {
        setState(() {
          _error = 'Unable to load dashboard. Please check your internet connection.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _startCall({String? scenarioId}) async {
    if (_usage?['limitReached'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Daily 60-minute limit reached. Come back tomorrow!')),
      );
      return;
    }

    if (_profile?['requiresConsent'] == true) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Recording & Analysis Consent'),
          content: const Text(
            'Subha processes your voice in real time to simulate customer calls and generate communication reports. Transcripts are encrypted at rest and raw audio is not stored by default. You can export or delete your data anytime from Profile.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('I Agree')),
          ],
        ),
      );
      if (accepted != true) return;
      await ref.read(dioProvider).post('/users/me/consent');
      await _load();
    }

    if (!mounted) return;
    context.push('/call', extra: {'scenarioId': scenarioId});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final themeMode = ref.watch(themeModeProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Speak with Subha'),
        actions: [
          if (_profile != null)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: StreakBadge(
                streakDays: (_profile!['currentStreak'] as int?) ?? 0,
                onTap: () => context.push('/streak'),
              ),
            ),
          IconButton(
            icon: Icon(themeMode == ThemeMode.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: () {
              ref.read(themeModeProvider.notifier).state =
                  themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? AppErrorState(message: _error!, onRetry: _load)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(AppSpacing.pageMargin),
                    children: [
                      AppCard(
                        radius: AppRadii.xl,
                        elevated: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ready to practice, ${_profile?['name'] ?? ''}',
                              style: tt.headlineMedium,
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              'Talk naturally in English or Tamil with an AI customer who responds to your tone and empathy.',
                              style: tt.bodyMedium,
                            ),
                            const SizedBox(height: AppSpacing.lg),
                            _UsageBar(usage: _usage),
                            const SizedBox(height: AppSpacing.lg),
                            AppButton(
                              label: 'Speak with Subha',
                              icon: Icons.call_rounded,
                              onPressed: _usage?['limitReached'] == true ? null : () => _startCall(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      Text('Practice Scenarios', style: tt.titleLarge),
                      const SizedBox(height: AppSpacing.md),
                      if (_scenarios.isEmpty)
                        const AppEmptyState(
                          title: 'No scenarios available',
                          subtitle: 'Pull to refresh to load practice scenarios.',
                        )
                      else
                        ..._scenarios.map((s) {
                          final map = s as Map<String, dynamic>;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: AppSpacing.md),
                            child: AppCard(
                              onTap: () => _startCall(scenarioId: map['id'] as String?),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(map['title']?.toString() ?? '', style: tt.titleMedium),
                                        const SizedBox(height: AppSpacing.xs),
                                        Text(
                                          '${map['industry']} • ${map['initialEmotion']} • ${map['difficulty']}',
                                          style: tt.labelMedium,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(Icons.chevron_right_rounded, color: cs.onSurfaceVariant),
                                ],
                              ),
                            ),
                          );
                        }),
                      const SizedBox(height: AppSpacing.lg),
                      Text('Recent Reports', style: tt.titleLarge),
                      const SizedBox(height: AppSpacing.md),
                      if (_reports.isEmpty)
                        const AppEmptyState(
                          title: 'No reports yet',
                          subtitle: 'Complete your first conversation to see your coaching report.',
                          icon: Icons.assessment_outlined,
                        )
                      else
                        ..._reports.map((r) {
                          final map = r as Map<String, dynamic>;
                          final score = map['overallScore'];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: AppSpacing.md),
                            child: AppCard(
                              onTap: () => context.push('/reports/${map['id']}'),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          map['session']?['scenario']?['title']?.toString() ?? 'Practice Call',
                                          style: tt.titleMedium,
                                        ),
                                        const SizedBox(height: AppSpacing.xs),
                                        Text(map['status']?.toString() ?? '', style: tt.labelMedium),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    score != null ? '$score/100' : '—',
                                    style: AppTheme.monoMedium(context),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
    );
  }
}

class _UsageBar extends StatelessWidget {
  const _UsageBar({required this.usage});
  final Map<String, dynamic>? usage;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final used = (usage?['secondsUsed'] as int?) ?? 0;
    final limit = (usage?['dailyLimitSeconds'] as int?) ?? 3600;
    final ratio = (used / limit).clamp(0.0, 1.0);
    final usedMin = (used / 60).floor();
    final limitMin = (limit / 60).floor();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Daily Practice Time', style: Theme.of(context).textTheme.labelMedium),
            Text('$usedMin / $limitMin minutes', style: AppTheme.monoMedium(context)),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.full),
          child: LinearProgressIndicator(
            value: ratio,
            minHeight: 6,
            backgroundColor: cs.outline,
            valueColor: AlwaysStoppedAnimation<Color>(cs.primary),
          ),
        ),
      ],
    );
  }
}
