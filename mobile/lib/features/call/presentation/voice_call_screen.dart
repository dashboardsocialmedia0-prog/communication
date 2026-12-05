import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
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

class _ChatBubble {
  _ChatBubble({required this.isUser, required this.text, this.emotion});
  final bool isUser;
  String text;
  final String? emotion;
}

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
  final ScrollController _scrollCtrl = ScrollController();
  StreamSubscription<Uint8List>? _micSub;
  Timer? _callTimer;
  Timer? _heartbeatTimer;

  // Idempotent key reused across retries so Try Again never creates duplicate sessions
  final String _sessionIdempotencyKey = const Uuid().v4();

  String? _sessionId;
  String _scenarioTitle = 'Connecting to Subha...';
  String _emotion = 'FRIENDLY';
  String _statusLabel = 'Waking up Subha voice server...';
  int _elapsedSeconds = 0;
  int _remainingSeconds = 3600;
  bool _muted = false;
  bool _speakerOn = true;
  bool _isConnecting = true;
  bool _isAiSpeaking = false;
  bool _permissionDenied = false;
  bool _permanentlyDenied = false;
  String? _error;

  final List<_ChatBubble> _messages = [];
  bool _userHasSpoken = false;
  DateTime _lastSpeechAt = DateTime.now();
  final BytesBuilder _ttsBuffer = BytesBuilder(copy: false);

  @override
  void initState() {
    super.initState();
    _initChatSession();
  }

  @override
  void dispose() {
    _callTimer?.cancel();
    _heartbeatTimer?.cancel();
    _micSub?.cancel();
    _scrollCtrl.dispose();
    _recorder.dispose();
    _player.dispose();
    _channel?.sink.close();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _initChatSession() async {
    setState(() {
      _isConnecting = true;
      _error = null;
      _statusLabel = 'Connecting to Subha...';
    });

    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      if (mounted) {
        setState(() {
          _isConnecting = false;
          _permissionDenied = true;
          _permanentlyDenied = status.isPermanentlyDenied;
        });
      }
      return;
    }

    String currentStep = 'create_session';
    const maxAttempts = 3;

    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final dio = ref.read(dioProvider);

        if (_sessionId == null) {
          currentStep = 'create_session';
          if (mounted && attempt > 1) {
            setState(() => _statusLabel = 'Server is waking up... (attempt $attempt/$maxAttempts)');
          }
          final sessionRes = await dio.post<Map<String, dynamic>>(
            '/sessions',
            data: {if (widget.scenarioId != null) 'scenarioId': widget.scenarioId},
            options: Options(headers: {'idempotency-key': _sessionIdempotencyKey}),
          );
          final sessionData = sessionRes.data!;
          _sessionId = sessionData['session']['id'] as String;
          _remainingSeconds = (sessionData['usage']['remainingSeconds'] as int?) ?? 3600;
        }

        currentStep = 'get_ticket';
        final ticketRes = await dio.post<Map<String, dynamic>>('/auth/ws-ticket');
        final ticket = ticketRes.data!['ticket'] as String;

        currentStep = 'connect_socket';
        final wsUri = Uri.parse('${AppConfig.wsBaseUrl}?ticket=$ticket');
        _channel = WebSocketChannel.connect(wsUri);
        await _channel!.ready;

        _channel!.stream.listen(
          _onWsMessage,
          onError: (err) {
            if (kDebugMode) debugPrint('[Subha WS error] $err');
            _handleDisconnect('Voice connection was interrupted. Tap Try Again to reconnect.');
          },
          onDone: () {},
        );

        _channel!.sink.add(jsonEncode({
          'type': 'session.start',
          'sessionId': _sessionId,
        }));

        await _startMicStream();

        _callTimer?.cancel();
        _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() {
            _elapsedSeconds += 1;
            if (_remainingSeconds > 0) _remainingSeconds -= 1;
          });
        });

        _heartbeatTimer?.cancel();
        _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (_) {
          _channel?.sink.add(jsonEncode({'type': 'session.heartbeat'}));
        });

        if (mounted) {
          setState(() {
            _isConnecting = false;
            _statusLabel = 'Listening — speak naturally in English or Tamil';
          });
        }
        return;
      } on DioException catch (e) {
        if (kDebugMode) {
          debugPrint('[Subha setup failed at $currentStep] status=${e.response?.statusCode} type=${e.type} data=${e.response?.data}');
        }
        final code = e.response?.statusCode;
        // Non-retryable client/policy errors
        if (code == 403) {
          if (mounted) {
            setState(() {
              _isConnecting = false;
              _error = 'You have reached your 60-minute daily practice limit. Come back tomorrow!';
            });
          }
          return;
        }
        if (code == 401) {
          if (mounted) {
            setState(() {
              _isConnecting = false;
              _error = 'Your session expired. Please sign in again.';
            });
          }
          return;
        }

        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }

        final friendly = switch (e.type) {
          DioExceptionType.connectionTimeout ||
          DioExceptionType.receiveTimeout ||
          DioExceptionType.sendTimeout =>
            'Server is still waking up. Tap Try Again in a few seconds.',
          DioExceptionType.connectionError =>
            'No internet connection. Check your Wi-Fi or mobile data and try again.',
          _ => (e.response?.data is Map && e.response?.data['message'] != null)
              ? e.response!.data['message'].toString()
              : 'Voice server is temporarily unavailable ($currentStep). Please try again.',
        };
        if (mounted) {
          setState(() {
            _isConnecting = false;
            _error = friendly;
          });
        }
        return;
      } catch (e) {
        if (kDebugMode) debugPrint('[Subha setup error at $currentStep] $e');
        if (attempt < maxAttempts) {
          await Future<void>.delayed(Duration(seconds: attempt * 2));
          continue;
        }
        if (mounted) {
          setState(() {
            _isConnecting = false;
            _error = 'Could not connect to Subha voice server ($currentStep). Tap Try Again.';
          });
        }
        return;
      }
    }
  }

  Future<void> _startMicStream() async {
    await _micSub?.cancel();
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
        // Barge-in: stop AI playback within <200ms when user starts speaking
        if (_player.playing || _isAiSpeaking) {
          _player.stop();
          _ttsBuffer.clear();
          _isAiSpeaking = false;
          _channel?.sink.add(jsonEncode({'type': 'barge_in'}));
        }
        if (!_userHasSpoken && mounted) {
          setState(() => _statusLabel = 'Listening to you...');
        }
        _userHasSpoken = true;
        _lastSpeechAt = DateTime.now();
        _channel!.sink.add(pcmChunk);
      } else if (_userHasSpoken) {
        _channel!.sink.add(pcmChunk);
        if (DateTime.now().difference(_lastSpeechAt).inMilliseconds >= 1100) {
          _userHasSpoken = false;
          if (mounted) setState(() => _statusLabel = 'Subha is thinking...');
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
    header.setUint32(0, 0x52494646, Endian.big);
    header.setUint32(4, 36 + pcm.length, Endian.little);
    header.setUint32(8, 0x57415645, Endian.big);
    header.setUint32(12, 0x666d7420, Endian.big);
    header.setUint32(16, 16, Endian.little);
    header.setUint16(20, 1, Endian.little);
    header.setUint16(22, 1, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, 2, Endian.little);
    header.setUint16(34, 16, Endian.little);
    header.setUint32(36, 0x64617461, Endian.big);
    header.setUint32(40, pcm.length, Endian.little);
    final out = Uint8List(44 + pcm.length);
    out.setRange(0, 44, header.buffer.asUint8List());
    out.setRange(44, out.length, pcm);
    return out;
  }

  Future<void> _playBufferedTts() async {
    final pcm = _ttsBuffer.takeBytes();
    if (pcm.isEmpty) {
      if (mounted) {
        setState(() {
          _isAiSpeaking = false;
          _statusLabel = 'Listening — speak naturally in English or Tamil';
        });
      }
      return;
    }
    final wav = _wrapPcm16AsWav(pcm);
    try {
      if (mounted) {
        setState(() {
          _isAiSpeaking = true;
          _statusLabel = 'Subha is speaking... (speak anytime to interrupt)';
        });
      }
      await _player.setAudioSource(_MemoryWavSource(wav));
      await _player.play();
      if (mounted) {
        setState(() {
          _isAiSpeaking = false;
          _statusLabel = 'Listening — speak naturally in English or Tamil';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isAiSpeaking = false);
    }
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
            _scenarioTitle = data['scenarioTitle']?.toString() ?? 'Chat with Subha';
            _emotion = data['emotion']?.toString() ?? 'FRIENDLY';
            if (_messages.isEmpty) {
              _messages.add(_ChatBubble(
                isUser: false,
                text: 'Hi! Say hello in English or Tamil whenever you are ready.',
                emotion: _emotion,
              ));
            }
          });
          _scrollToBottom();
        case 'ai.emotion':
          setState(() => _emotion = data['emotion']?.toString() ?? _emotion);
        case 'stt.final':
          final txt = data['text']?.toString() ?? '';
          if (txt.isNotEmpty) {
            setState(() => _messages.add(_ChatBubble(isUser: true, text: txt)));
            _scrollToBottom();
          }
        case 'ai.text.delta':
          final delta = data['delta']?.toString() ?? '';
          setState(() {
            if (_messages.isNotEmpty && !_messages.last.isUser && _messages.last.emotion == _emotion) {
              _messages.last.text += delta;
            } else {
              _messages.add(_ChatBubble(isUser: false, text: delta, emotion: _emotion));
            }
          });
          _scrollToBottom();
        case 'ai.turn.end':
          _playBufferedTts();
        case 'ai.barge_in_ack':
          _player.stop();
          _ttsBuffer.clear();
          setState(() => _isAiSpeaking = false);
        case 'usage.warning':
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(data['message']?.toString() ?? '5 minutes remaining today')),
          );
        case 'usage.limit_reached':
          _endChat();
        case 'language.unsupported':
          setState(() {
            _messages.add(_ChatBubble(
              isUser: false,
              text: data['message']?.toString() ?? 'Only English and Tamil are supported.',
            ));
          });
          _scrollToBottom();
        case 'error':
          setState(() => _statusLabel = data['message']?.toString() ?? 'Voice hiccup — try speaking again');
      }
    }
  }

  void _handleDisconnect(String reason) {
    if (!mounted) return;
    setState(() {
      _isConnecting = false;
      _error = reason;
    });
  }

  Future<void> _endChat() async {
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
                'Subha needs microphone access so you can talk voice-to-voice.',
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
                    _initChatSession();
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
        appBar: AppBar(title: const Text('Chat with Subha')),
        body: AppErrorState(message: _error!, onRetry: _initChatSession),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Subha Voice Chat', style: tt.titleMedium),
            Text(_scenarioTitle, style: tt.labelSmall, overflow: TextOverflow.ellipsis),
          ],
        ),
        actions: [
          Center(
            child: Container(
              margin: const EdgeInsets.only(right: AppSpacing.sm),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 2, vertical: 4),
              decoration: BoxDecoration(
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(AppRadii.full),
                border: Border.all(color: cs.outline),
              ),
              child: Text(_emotion, style: tt.labelSmall),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: AppSpacing.md),
              child: Text(_fmt(_elapsedSeconds), style: AppTheme.monoMedium(context)),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _isConnecting
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(strokeWidth: 2, color: cs.primary),
                          const SizedBox(height: AppSpacing.md),
                          Text(_statusLabel, style: tt.bodyMedium),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      padding: const EdgeInsets.all(AppSpacing.pageMargin),
                      itemCount: _messages.length,
                      itemBuilder: (ctx, i) {
                        final msg = _messages[i];
                        return Align(
                          alignment: msg.isUser ? Alignment.centerRight : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: AppSpacing.md),
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.lg,
                              vertical: AppSpacing.md,
                            ),
                            constraints: BoxConstraints(
                              maxWidth: MediaQuery.of(context).size.width * 0.80,
                            ),
                            decoration: BoxDecoration(
                              color: msg.isUser ? cs.primary : cs.surfaceContainer,
                              borderRadius: BorderRadius.circular(AppRadii.lg),
                              border: msg.isUser ? null : Border.all(color: cs.outline),
                            ),
                            child: Text(
                              msg.text,
                              style: tt.bodyLarge?.copyWith(
                                color: msg.isUser ? cs.onPrimary : cs.onSurface,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.pageMargin,
                AppSpacing.md,
                AppSpacing.pageMargin,
                AppSpacing.lg,
              ),
              decoration: BoxDecoration(
                color: cs.surfaceContainerLow,
                border: Border(top: BorderSide(color: cs.outline)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_statusLabel, style: tt.labelMedium, textAlign: TextAlign.center),
                  const SizedBox(height: AppSpacing.md),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _VoiceAction(
                        icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        label: _muted ? 'Muted' : 'Mic On',
                        highlighted: !_muted,
                        onTap: () => setState(() => _muted = !_muted),
                      ),
                      _VoiceAction(
                        icon: _isAiSpeaking ? Icons.graphic_eq_rounded : Icons.record_voice_over_rounded,
                        label: _isAiSpeaking ? 'Speaking' : 'Live',
                        highlighted: true,
                        large: true,
                        onTap: () {
                          if (_isAiSpeaking) {
                            _player.stop();
                            _ttsBuffer.clear();
                            _channel?.sink.add(jsonEncode({'type': 'barge_in'}));
                            setState(() => _isAiSpeaking = false);
                          }
                        },
                      ),
                      _VoiceAction(
                        icon: Icons.check_circle_outline_rounded,
                        label: 'Finish',
                        highlighted: false,
                        onTap: _endChat,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VoiceAction extends StatelessWidget {
  const _VoiceAction({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.highlighted,
    this.large = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool highlighted;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = large ? 64.0 : 52.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.full),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: highlighted ? cs.primary : cs.surfaceContainer,
              shape: BoxShape.circle,
              border: Border.all(color: cs.outline),
            ),
            child: Icon(
              icon,
              size: large ? 30 : 24,
              color: highlighted ? cs.onPrimary : cs.onSurface,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }
}
