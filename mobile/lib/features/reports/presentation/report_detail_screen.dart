import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_card.dart';
import '../../auth/presentation/auth_controller.dart';

class ReportDetailScreen extends ConsumerStatefulWidget {
  const ReportDetailScreen({super.key, required this.reportId});
  final String reportId;

  @override
  ConsumerState<ReportDetailScreen> createState() => _ReportDetailScreenState();
}

class _ReportDetailScreenState extends ConsumerState<ReportDetailScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic>? _report;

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
      final res = await ref.read(dioProvider).get<Map<String, dynamic>>('/reports/${widget.reportId}');
      if (mounted) {
        setState(() {
          _report = res.data;
          _loading = false;
        });
      }
    } on DioException {
      if (mounted) {
        setState(() {
          _error = 'Failed to load conversation report.';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Conversation Report')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? AppErrorState(message: _error!, onRetry: _load)
              : _report?['status'] == 'INSUFFICIENT_DATA'
                  ? AppEmptyState(
                      title: 'Insufficient Data',
                      subtitle: _report?['insufficientDataReason']?.toString() ??
                          'This call was too short to evaluate.',
                      icon: Icons.info_outline_rounded,
                    )
                  : ListView(
                      padding: const EdgeInsets.all(AppSpacing.pageMargin),
                      children: [
                        AppCard(
                          elevated: true,
                          child: Column(
                            children: [
                              Text('Overall Score', style: tt.labelMedium),
                              const SizedBox(height: AppSpacing.sm),
                              Text('${_report?['overallScore'] ?? 0}/100', style: AppTheme.monoLarge(context)),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        _ScoreRow('Tone', _report?['toneScore']),
                        _ScoreRow('Politeness & Respect', _report?['politenessScore']),
                        _ScoreRow('Empathy & Listening', _report?['empathyScore']),
                        _ScoreRow('Problem Solving & Clarity', _report?['problemSolvingScore']),
                        _ScoreRow('Emotional Control', _report?['emotionalControlScore']),
                        _ScoreRow('Scenario Handling', _report?['scenarioCorrectnessScore']),
                        const SizedBox(height: AppSpacing.lg),
                        if (_report?['nextRecommendation'] != null)
                          AppCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Next Practice Recommendation', style: tt.titleMedium),
                                const SizedBox(height: AppSpacing.sm),
                                Text(_report!['nextRecommendation'].toString(), style: tt.bodyMedium),
                              ],
                            ),
                          ),
                      ],
                    ),
    );
  }
}

class _ScoreRow extends StatelessWidget {
  const _ScoreRow(this.label, this.score);
  final String label;
  final dynamic score;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: AppCard(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodyLarge),
            Text('${score ?? 0}/100', style: AppTheme.monoMedium(context)),
          ],
        ),
      ),
    );
  }
}
