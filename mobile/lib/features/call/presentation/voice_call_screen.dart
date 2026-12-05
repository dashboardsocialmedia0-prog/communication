import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';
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
  final SpeechToText _stt = SpeechToText();
  final FlutterTts _localTts = FlutterTts();
  final AudioPlayer _player = AudioPlayer();
  final ScrollController _scrollCtrl = ScrollController();

  Timer? _callTimer;
  Timer? _heartbeatTimer;

  final String _sessionIdempotencyKey = const Uuid().v4();

  String? _sessionId;
  String _scenarioTitle = 'Connecting to Subha...';
  String _emotion = 'FRIENDLY';
  String _statusLabel = 'Connecting to Subha...';
  String _partialSpeech = '';
  String _selectedLang = 'en'; // 'en' or 'ta'
  int _elapsedSeconds = 0;
  int _remainingSeconds = 3600;
  bool _muted = false;
  bool _isConnecting = true;
  bool _isListening = false;
  bool _isAiSpeaking = false;
  bool _sttReady = false;
  bool _permissionDenied = false;
  bool _permanentlyDenied = false;
  String? _error;

  final List<_ChatBubble> _messages = [];
  final BytesBuilder _ttsBuffer = BytesBuilder(copy: false);

  @override
  void initState() {
    super.initState();
    _initLocalTts();
    _initChatSession();
  }

  Future<void> _initLocalTts() async {
    await _localTts.setSpeechRate(0.5);
    await _localTts.setPitch(1.08); // Warm natural female pitch
    _localTts.setCompletionHandler(() {
      if (!mounted) return;
      setState(() => _isAiSpeaking = false);
      if (!_muted) _startListening();
    });
  }

  @override
  void dispose() {
    _callTimer?.cancel();
    _heartbeatTimer?.cancel();
    _stt.stop();
    _localTts.stop();
    _scrollCtrl.dispose();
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

    _sttReady = await _stt.initialize(
      onStatus: (s) {
        if (!mounted) return;
        if (s == 'done' || s == 'notListening') {
          setState(() => _isListening = false);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
      },
    );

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
          _startListening();
        }
        return;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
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

  Future<void> _startListening() async {
    if (!_sttReady || _muted || _isAiSpeaking || _channel == null) return;
    if (_stt.isListening) return;

    setState(() {
      _isListening = true;
      _partialSpeech = '';
      _statusLabel = _selectedLang == 'ta'
          ? 'Listening in Tamil... speak naturally'
          : 'Listening in English... speak naturally';
    });

    await _stt.listen(
      localeId: _selectedLang == 'ta' ? 'ta_IN' : 'en_IN',
      listenOptions: SpeechListenOptions(
        partialResults: true,
        cancelOnError: false,
        listenMode: ListenMode.dictation,
      ),
      pauseFor: const Duration(seconds: 2),
      onResult: (result) {
        if (!mounted) return;
        setState(() => _partialSpeech = result.recognizedWords);
        if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
          final spoken = result.recognizedWords.trim();
          setState(() {
            _isListening = false;
            _partialSpeech = '';
            _messages.add(_ChatBubble(isUser: true, text: spoken));
            _statusLabel = 'Subha is replying...';
          });
          _scrollToBottom();
          _channel?.sink.add(jsonEncode({
            'type': 'user.text.turn',
            'text': spoken,
            'language': _selectedLang,
          }));
        }
      },
    );
  }

  Future<void> _interruptAi() async {
    await _player.stop();
    await _localTts.stop();
    _ttsBuffer.clear();
    _channel?.sink.add(jsonEncode({'type': 'barge_in'}));
    if (mounted) {
      setState(() => _isAiSpeaking = false);
      _startListening();
    }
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

  Future<void> _speakReply(String fallbackText, String lang) async {
    final pcm = _ttsBuffer.takeBytes();
    if (mounted) {
      setState(() {
        _isAiSpeaking = true;
        _statusLabel = 'Subha is speaking... (tap mic to interrupt)';
      });
    }

    if (pcm.isNotEmpty) {
      try {
        final wav = _wrapPcm16AsWav(pcm);
        await _player.setAudioSource(_MemoryWavSource(wav));
        await _player.play();
        if (mounted) {
          setState(() => _isAiSpeaking = false);
          if (!_muted) _startListening();
        }
        return;
      } catch (_) {}
    }

    // Seamless on-device female TTS fallback if ElevenLabs audio wasn't sent
    if (fallbackText.isNotEmpty) {
      await _localTts.setLanguage(lang == 'ta' ? 'ta-IN' : 'en-IN');
      await _localTts.speak(fallbackText);
    } else if (mounted) {
      setState(() => _isAiSpeaking = false);
      if (!_muted) _startListening();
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
                text: 'Hi! Speak naturally in English or Tamil whenever you are ready.',
                emotion: _emotion,
              ));
            }
          });
          _scrollToBottom();
        case 'ai.emotion':
          setState(() => _emotion = data['emotion']?.toString() ?? _emotion);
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
          final text = data['text']?.toString() ?? (_messages.isNotEmpty ? _messages.last.text : '');
          final lang = data['language']?.toString() ?? _selectedLang;
          _speakReply(text, lang);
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
          setState(() => _statusLabel = data['message']?.toString() ?? 'Voice hiccup — tap mic to speak');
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
    await _stt.stop();
    await _localTts.stop();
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
          TextButton(
            onPressed: () async {
              await _stt.stop();
              setState(() => _selectedLang = _selectedLang == 'en' ? 'ta' : 'en');
              if (!_isAiSpeaking && !_muted) _startListening();
            },
            child: Text(
              _selectedLang == 'en' ? 'EN' : 'தமிழ்',
              style: tt.labelLarge?.copyWith(color: cs.primary),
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
                      itemCount: _messages.length + (_partialSpeech.isNotEmpty ? 1 : 0),
                      itemBuilder: (ctx, i) {
                        if (i == _messages.length) {
                          return Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: AppSpacing.md),
                              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(AppRadii.lg),
                                border: Border.all(color: cs.outline),
                              ),
                              child: Text('$_partialSpeech ...', style: tt.bodyMedium),
                            ),
                          );
                        }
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
                        onTap: () async {
                          setState(() => _muted = !_muted);
                          if (_muted) {
                            await _stt.stop();
                          } else if (!_isAiSpeaking) {
                            _startListening();
                          }
                        },
                      ),
                      _VoiceAction(
                        icon: _isAiSpeaking
                            ? Icons.graphic_eq_rounded
                            : (_isListening ? Icons.hearing_rounded : Icons.record_voice_over_rounded),
                        label: _isAiSpeaking ? 'Interrupt' : (_isListening ? 'Listening' : 'Tap to Talk'),
                        highlighted: true,
                        large: true,
                        onTap: () {
                          if (_isAiSpeaking) {
                            _interruptAi();
                          } else if (!_isListening) {
                            _startListening();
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
