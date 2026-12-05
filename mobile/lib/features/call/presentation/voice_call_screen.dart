import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../../core/config/app_config.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_card.dart';
import '../../auth/presentation/auth_controller.dart';

class _MemoryWavSource extends StreamAudioSource {
  _MemoryWavSource(this._bytes);
  final Uint8List _bytes;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final s = start ?? 0;
    final e = end ?? _bytes.length;
    return StreamAudioResponse(
      sourceLength: _bytes.length,
      contentLength: e - s,
      offset: s,
      stream: Stream.value(_bytes.sublist(s, e)),
      contentType: 'audio/wav',
    );
  }
}

class VoiceCallScreen extends ConsumerStatefulWidget {
  const VoiceCallScreen({super.key, this.scenarioId});
  final String? scenarioId;

  @override
  ConsumerState<VoiceCallScreen> createState() => _VoiceCallScreenState();
}

class _VoiceCallScreenState extends ConsumerState<VoiceCallScreen> {
  WebSocketChannel? _channel;
  final AudioRecorder _recorder = AudioRecorder();
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<Uint8List>? _micSub;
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

  // VAD + TTS playback buffers
  bool _userHasSpoken = false;
  DateTime _lastSpeechAt = DateTime.now();
  final BytesBuilder _ttsBuffer = BytesBuilder(copy: false);

  @override
  void initState() {
    super.initState();
    _initCall();
  }

  @override
  void dispose() {
    _callTimer?.cancel();
    _heartbeatTimer?.cancel();
    _micSub?.cancel();
    _recorder.dispose();
    _player.dispose();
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

      await _startMicStream();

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

  Future<void> _startMicStream() async {
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ),
    );

    _micSub = stream.listen((Uint8List pcmChunk) {
      if (_muted || _channel == null) return;

      final rms = _computeRms(pcmChunk);
      if (rms > 650) {
        // Barge-in: stop AI playback immediately if user starts speaking
        if (_player.playing) {
          _player.stop();
          _ttsBuffer.clear();
          _channel?.sink.add(jsonEncode({'type': 'barge_in'}));
        }
        _userHasSpoken = true;
        _lastSpeechAt = DateTime.now();
        _channel!.sink.add(pcmChunk);
      } else if (_userHasSpoken) {
        _channel!.sink.add(pcmChunk);
        if (DateTime.now().difference(_lastSpeechAt).inMilliseconds >= 1200) {
          _userHasSpoken = false;
          _channel!.sink.add(jsonEncode({'type': 'user.turn.end'}));
        }
      }
    });
  }

  double _computeRms(Uint8List pcm16) {
    if (pcm16.length < 2) return 0;
    final bd = ByteData.sublistView(pcm16);
    final samples = pcm16.length ~/ 2;
    double sumSq = 0;
    for (int i = 0; i < samples; i++) {
      final s = bd.getInt16(i * 2, Endian.little);
      sumSq += s * s;
    }
    return sqrt(sumSq / samples);
  }

  Uint8List _wrapPcm16AsWav(Uint8List pcm, {int sampleRate = 16000}) {
    final byteRate = sampleRate * 2;
    final header = ByteData(44);
    header.setUint32(0, 0x52494646, Endian.big); // RIFF
    header.setUint32(4, 36 + pcm.length, Endian.little);
    header.setUint32(8, 0x57415645, Endian.big); // WAVE
    header.setUint32(12, 0x666d7420, Endian.big); // fmt
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little); // PCM
    header.setUint16(22, 1, Endian.little); // mono
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    header.setUint32(36, 0x64617461, Endian.big); // data
    header.setUint32(40, pcm.length, Endian.little);
    final out = Uint8List(44 + pcm.length);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, out.length, pcm);
    return out;
  }

  Future<void> _playBufferedTts() async {
    final pcm = _ttsBuffer.takeBytes();
    if (pcm.isEmpty) return;
    final wav = _wrapPcm16AsWav(pcm);
    try {
      await _player.setAudioSource(_MemoryWavSource(wav));
      await _player.play();
    } catch (_) {}
  }

  void _onWsMessage(dynamic event) {
    if (!mounted) return;
    if (event is List<int>) {
      _ttsBuffer.add(event);
      return;
    }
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
          setState(() {
            final base = _liveCaption.startsWith('Listening') || _liveCaption.startsWith('You:')
                ? ''
                : _liveCaption;
            _liveCaption = '$base${data['delta']}';
          });
        case 'ai.turn.end':
          _playBufferedTts();
        case 'ai.barge_in_ack':
          _player.stop();
          _ttsBuffer.clear();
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
    await _micSub?.cancel();
    await _recorder.stop();
    await _player.stop();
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
