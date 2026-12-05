import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../../core/config/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../auth/presentation/auth_controller.dart';

class VoiceCallScreen extends ConsumerStatefulWidget {
  const VoiceCallScreen({super.key, this.scenarioId});
  final String? scenarioId;

  @override
  ConsumerState<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

class _VoiceCallScreenState extends ConsumerState<VoiceCallScreen> {
  WebSocketChannel? _channel;
  Timer? _callTimer;
  Timer? _heartbeatTimer;

  String? _sessionId;
  String _scenarioTitle = 'Connecting...';
  String _emotion = 'CONNECTING';
  String _liveCaption = 'Establishing secure voice connection...';
  int _elapsedSeconds = 0;
  int _remainingSeconds = 3600;
  bool _muted = false;
  bool _speakerOn = true;
  bool _permissionDenied = false;
  bool _permanentlyDenied = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCall();
  }

  @override
  void dispose() {
    _callTimer?.cancel();
    _heartbeatTimer?.cancel();
    _channel?.sink.close();
    super.dispose();
  }

  Future<void> _initCall() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(() {
          _permissionDenied = true;
          _permanentlyDenied = status.isPermanentlyDenied;
        });
      }
      return;
    }

    try {
      final dio = ref.read(dioProvider);
      final idempotencyKey = const Uuid().v4();
      final sessionRes = await dio.post<Map<String, dynamic>>(
        '/sessions',
        data: {if (widget.scenarioId != null) 'scenarioId': widget.scenarioId},
        options: Options(headers: {'idempotency-key': idempotencyKey}),
      );
      final sessionData = sessionRes.data!;
      _sessionId = sessionData['session']['id'] as String;
      _remainingSeconds = (sessionData['usage']['remainingSeconds'] as int?) ?? 3600;

      final ticketRes = await dio.post<Map<String, dynamic>>('/auth/ws-ticket');
      final ticket = ticketRes.data!['ticket'] as String;

      final wsUri = Uri.parse('${AppConfig.wsBaseUrl}?ticket=$ticket');
      _channel = WebSocketChannel.connect(wsUri);

      _channel!.stream.listen(
        _onWsMessage,
        onError: (_) => _handleDisconnect('Connection interrupted'),
        onDone: () {},
      );

      _channel!.sink.add(jsonEncode({
        'type': 'session.start',
        'sessionId': _sessionId,
      }));

      _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {
          _elapsedSeconds += 1;
          if (_remainingSeconds > 0) _remainingSeconds -= 1;
        });
      });

      _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        _channel?.sink.add(jsonEncode({'type': 'session.heartbeat'}));
      });
    } on DioException catch (e) {
      final msg = (e.response?.data is Map)
          ? (e.response?.data['message']?.toString() ?? 'Could not start call')
          : 'Network error starting call';
      if (mounted) setState(() => _error = msg);
    }
  }

  void _onWsMessage(dynamic event) {
    if (!mounted) return;
    if (event is String) {
      final data = jsonDecode(event) as Map<String, dynamic>;
      switch (data['type']) {
        case 'session.ready':
          setState(() {
            _scenarioTitle = data['scenarioTitle']?.toString() ?? 'Live Call';
            _emotion = data['emotion']?.toString() ?? 'LISTENING';
            _liveCaption = 'Listening... speak naturally in English or Tamil.';
          });
        case 'ai.emotion':
          setState(() => _emotion = data['emotion']?.toString() ?? _emotion);
        case 'ai.text.delta':
          setState(() => _liveCaption = '${_liveCaption == 'Listening... speak naturally in English or Tamil.' ? '' : _liveCaption}${data['delta']}');
        case 'stt.final':
          setState(() => _liveCaption = 'You: ${data['text']}');
        case 'usage.warning':
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data['message']?.toString() ?? '5 minutes remaining today')),
          );
        case 'usage.limit_reached':
          _endCall();
        case 'language.unsupported':
          setState(() => _liveCaption = data['message']?.toString() ?? 'Only English and Tamil are supported.');
        case 'error':
          setState(() => _liveCaption = data['message']?.toString() ?? 'Voice error');
      }
    }
  }

  void _handleDisconnect(String reason) {
    if (!mounted) return;
    setState(() => _error = reason);
  }

  Future<void> _endCall() async {
    _callTimer?.cancel();
    _heartbeatTimer?.cancel();
    _channel?.sink.add(jsonEncode({'type': 'session.end'}));
    await _channel?.sink.close();
    if (_sessionId != null) {
      try {
        await ref.read(dioProvider).post('/sessions/$_sessionId/end');
      } catch (_) {}
    }
    if (mounted) context.pop();
  }

  String _fmt(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;

    if (_permissionDenied) {
      return Scaffold(
        appBar: AppBar(title: const Text('Microphone Required')),
        body: Padding(
          padding: const EdgeInsets.all(AppSpacing.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.mic_off_rounded, size: 48, color: cs.onSurfaceVariant),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Subha needs microphone access for live voice practice.',
                style: tt.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xl),
              AppButton(
                label: _permanentlyDenied ? 'Open App Settings' : 'Grant Permission',
                onPressed: () async {
                  if (_permanentlyDenied) {
                    await openAppSettings();
                  } else {
                    setState(() => _permissionDenied = false);
                    _initCall();
                  }
                },
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Voice Call')),
        body: AppErrorState(message: _error!, onRetry: () => context.pop()),
      );
    }

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.pageMargin),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_fmt(_elapsedSeconds), style: AppTheme.monoMedium(context)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.xs),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(AppRadii.full),
                      border: Border.all(color: cs.outline),
                    ),
                    child: Text(_emotion, style: tt.labelMedium),
                  ),
                  Text('Left ${_fmt(_remainingSeconds)}', style: AppTheme.monoMedium(context)),
                ],
              ),
              const Spacer(),
              Text(_scenarioTitle, style: tt.headlineMedium, textAlign: TextAlign.center),
              const SizedBox(height: AppSpacing.xl),
              Container(
                width: 168,
                height: 168,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.surfaceContainerHigh,
                  border: Border.all(color: cs.primary, width: 2),
                ),
                child: Icon(
                  _muted ? Icons.mic_off_rounded : Icons.graphic_eq_rounded,
                  size: 64,
                  color: cs.primary,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              Text(_liveCaption, style: tt.bodyMedium, textAlign: TextAlign.center, maxLines: 4),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _CallControl(
                    icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    label: _muted ? 'Unmute' : 'Mute',
                    active: _muted,
                    onTap: () => setState(() => _muted = !_muted),
                  ),
                  _CallControl(
                    icon: Icons.call_end_rounded,
                    label: 'End Call',
                    isPrimaryEnd: true,
                    onTap: _endCall,
                  ),
                  _CallControl(
                    icon: _speakerOn ? Icons.volume_up_rounded : Icons.hearing_rounded,
                    label: _speakerOn ? 'Speaker' : 'Earpiece',
                    active: _speakerOn,
                    onTap: () => setState(() => _speakerOn = !_speakerOn),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallControl extends StatelessWidget {
  const _CallControl({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.isPrimaryEnd = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool isPrimaryEnd;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = isPrimaryEnd
        ? cs.primary
        : active
            ? cs.surfaceContainerHigh
            : cs.surfaceContainer;
    final fg = isPrimaryEnd ? cs.onPrimary : cs.onSurface;

    return Column(
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.full),
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
              border: Border.all(color: cs.outline),
            ),
            child: Icon(icon, color: fg, size: 28),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(label, style: Theme.of(context).textTheme.labelMedium),
      ],
    );
  }
}
