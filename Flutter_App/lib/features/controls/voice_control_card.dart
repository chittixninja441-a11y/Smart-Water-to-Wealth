import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../app/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/voice_command_parser.dart';
import '../../domain/models/device_snapshot.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

/// Supported push-to-talk speech recognition locales on Android.
enum VoiceLocaleOption {
  englishIndia('en_IN', 'English (IN)'),
  hindiIndia('hi_IN', 'हिन्दी (Hindi)');

  final String localeId;
  final String label;
  const VoiceLocaleOption(this.localeId, this.label);
}

/// Thin wrapper around `speech_to_text` so widget tests can exercise every
/// voice flow deterministically without platform microphone plugins.
abstract class VoiceEngine {
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorMsg, bool permanent) onError,
  });

  Future<bool> hasPermission();

  Future<String?> resolveLocale(String preferredLocaleId);

  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
  });

  Future<void> stop();
  Future<void> cancel();
}

class SpeechToTextVoiceEngine implements VoiceEngine {
  final SpeechToText _speech = SpeechToText();
  bool _initialized = false;

  @override
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorMsg, bool permanent) onError,
  }) async {
    try {
      _initialized = await _speech.initialize(
        onStatus: onStatus,
        onError: (SpeechRecognitionError e) => onError(e.errorMsg, e.permanent),
      );
      return _initialized;
    } catch (e) {
      onError('$e', true);
      return false;
    }
  }

  @override
  Future<bool> hasPermission() async {
    try {
      return await _speech.hasPermission;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> resolveLocale(String preferredLocaleId) async {
    if (!_initialized) return preferredLocaleId;
    try {
      final locales = await _speech.locales();
      if (locales.isEmpty) return preferredLocaleId;
      final prefNorm = preferredLocaleId.toLowerCase().replaceAll('-', '_');
      for (final loc in locales) {
        if (loc.localeId.toLowerCase().replaceAll('-', '_') == prefNorm) {
          return loc.localeId;
        }
      }
      final langPrefix = prefNorm.split('_').first;
      for (final loc in locales) {
        if (loc.localeId.toLowerCase().startsWith('${langPrefix}_') ||
            loc.localeId.toLowerCase().startsWith('$langPrefix-')) {
          return loc.localeId;
        }
      }
      // Fall back to system default locale if preferred language pack missing.
      final sys = await _speech.systemLocale();
      return sys?.localeId;
    } catch (_) {
      return preferredLocaleId;
    }
  }

  @override
  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
  }) async {
    await _speech.listen(
      onResult: (SpeechRecognitionResult res) =>
          onResult(res.recognizedWords, res.finalResult),
      listenOptions: SpeechListenOptions(
        listenMode: ListenMode.confirmation,
        cancelOnError: true,
        partialResults: true,
        localeId: localeId,
        listenFor: const Duration(seconds: 8),
        pauseFor: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> cancel() => _speech.cancel();
}

final voiceEngineProvider = Provider<VoiceEngine>(
  (_) => SpeechToTextVoiceEngine(),
);

/// Returns `null` when the current platform supports push-to-talk Hindi and
/// English voice control reliably; otherwise returns a plain explanation.
final voicePlatformUnsupportedReasonProvider = Provider<String?>((_) {
  if (kIsWeb) {
    return 'Voice control is disabled in web builds. Use the Android app.';
  }
  if (Platform.isWindows) {
    return 'Voice control is not supported reliably on Windows: '
        'speech_to_text_windows 1.0.1 uses beta legacy SAPI, ignores localeId, '
        'and lacks Hindi (hi-IN) recognition. Use the Android app for Hindi & English voice commands.';
  }
  if (!Platform.isAndroid && !Platform.isIOS) {
    return 'Voice control is currently supported on Android phones only.';
  }
  return null;
});

/// Push-to-talk Hindi & English voice control card wired to the exact same
/// command path (`dispatchCommandWithFeedback`) as touch controls.
class VoiceControlCard extends ConsumerStatefulWidget {
  const VoiceControlCard({super.key});

  @override
  ConsumerState<VoiceControlCard> createState() => _VoiceControlCardState();
}

class _VoiceControlCardState extends ConsumerState<VoiceControlCard>
    with WidgetsBindingObserver {
  VoiceLocaleOption _locale = VoiceLocaleOption.englishIndia;
  final VoiceDuplicateGuard _dupGuard = VoiceDuplicateGuard();

  bool _listening = false;
  bool _starting = false;
  bool _sessionFinalHandled = false;
  String _partialText = '';
  String _statusMessage = 'Tap the mic and say a command.';
  bool _isError = false;
  bool _isWarning = false;

  // 3-second confirmation state for ON commands only.
  ParsedVoiceCommand? _pendingOn;
  int _confirmLeftS = 0;
  Timer? _confirmTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      unawaited(_stopListeningAndPending(reason: 'Stopped while app was in background.'));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _confirmTimer?.cancel();
    _confirmTimer = null;
    if (_listening) {
      unawaited(ref.read(voiceEngineProvider).cancel());
    }
    super.dispose();
  }

  Future<void> _stopListeningAndPending({String? reason}) async {
    _cancelPendingOn(silent: true);
    if (_listening || _starting) {
      _listening = false;
      _starting = false;
      try {
        await ref.read(voiceEngineProvider).cancel();
      } catch (_) {}
      if (mounted) {
        setState(() {
          if (reason != null) {
            _statusMessage = reason;
            _isError = false;
            _isWarning = true;
          }
        });
      }
    }
  }

  void _cancelPendingOn({bool silent = false}) {
    _confirmTimer?.cancel();
    _confirmTimer = null;
    final had = _pendingOn != null;
    _pendingOn = null;
    _confirmLeftS = 0;
    if (!silent && had && mounted) {
      setState(() {
        _statusMessage = 'Cancelled before sending.';
        _isError = false;
        _isWarning = false;
      });
    }
  }

  Future<void> _toggleListen() async {
    if (_starting) return;
    if (_listening) {
      await _stopListening();
      return;
    }

    final engine = ref.read(voiceEngineProvider);
    _cancelPendingOn(silent: true);
    setState(() {
      _starting = true;
      _sessionFinalHandled = false;
      _partialText = '';
      _isError = false;
      _isWarning = false;
      _statusMessage = 'Checking microphone...';
    });

    final ok = await engine.initialize(
      onStatus: (status) {
        if (!mounted) return;
        if (status == 'done' || status == 'notListening') {
          setState(() => _listening = false);
        }
      },
      onError: (errorMsg, permanent) {
        if (!mounted) return;
        final lower = errorMsg.toLowerCase();
        final denied =
            lower.contains('permission') || lower.contains('denied');
        setState(() {
          _listening = false;
          _starting = false;
          _isError = true;
          _isWarning = false;
          _statusMessage = denied
              ? 'Microphone permission denied. Enable Microphone in Android app settings.'
              : (lower.contains('no_match')
                    ? 'Did not catch a command. Try again clearly.'
                    : 'Voice error: $errorMsg');
        });
      },
    );

    if (!mounted) return;
    if (!ok) {
      final hasPerm = await engine.hasPermission();
      if (!mounted) return;
      setState(() {
        _starting = false;
        _listening = false;
        _isError = true;
        _statusMessage = hasPerm
            ? 'Speech recognition service is unavailable on this device.'
            : 'Microphone permission denied. Enable Microphone in Android app settings.';
      });
      return;
    }

    final hasPerm = await engine.hasPermission();
    if (!mounted) return;
    if (!hasPerm) {
      setState(() {
        _starting = false;
        _listening = false;
        _isError = true;
        _statusMessage =
            'Microphone permission denied. Enable Microphone in Android app settings.';
      });
      return;
    }

    final localeId =
        await engine.resolveLocale(_locale.localeId) ?? _locale.localeId;
    if (!mounted) return;

    setState(() {
      _starting = false;
      _listening = true;
      _statusMessage = 'Listening (${_locale.label})...';
    });

    try {
      await engine.listen(
        localeId: localeId,
        onResult: (words, isFinal) => _onSpeechResult(words, isFinal),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _listening = false;
        _isError = true;
        _statusMessage = 'Could not start microphone: $e';
      });
    }
  }

  Future<void> _stopListening() async {
    _listening = false;
    try {
      await ref.read(voiceEngineProvider).stop();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _statusMessage = 'Stopped listening.';
        _isError = false;
      });
    }
  }

  void _onSpeechResult(String words, bool isFinal) {
    if (!mounted) return;
    if (!isFinal) {
      setState(() => _partialText = words);
      return;
    }
    if (_sessionFinalHandled) return;
    _sessionFinalHandled = true;
    setState(() {
      _listening = false;
      _partialText = words;
    });

    if (!_dupGuard.accept(words)) {
      setState(() {
        _isError = false;
        _isWarning = true;
        _statusMessage = 'Duplicate command ignored: "$words"';
      });
      return;
    }

    final parsed = VoiceCommandParser.parse(words);
    switch (parsed.kind) {
      case VoiceIntentKind.stage2NotSwitchable:
      case VoiceIntentKind.resetRefused:
      case VoiceIntentKind.ignored:
        setState(() {
          _isError = parsed.kind == VoiceIntentKind.resetRefused;
          _isWarning = parsed.kind != VoiceIntentKind.resetRefused;
          _statusMessage = parsed.summary;
        });
        return;

      case VoiceIntentKind.emergencyStop:
      case VoiceIntentKind.stageOff:
      case VoiceIntentKind.allOff:
        setState(() {
          _isError = false;
          _isWarning = false;
          _statusMessage = 'Executing immediately: ${parsed.summary}';
        });
        unawaited(_dispatchParsed(parsed));
        return;

      case VoiceIntentKind.stageOn:
        _startOnCountdown(parsed);
        return;
    }
  }

  void _startOnCountdown(ParsedVoiceCommand parsed) {
    _confirmTimer?.cancel();
    setState(() {
      _pendingOn = parsed;
      _confirmLeftS = 3;
      _isError = false;
      _isWarning = false;
      _statusMessage =
          'Heard "${parsed.rawTranscript}" → ${parsed.summary} in 3s';
    });
    _confirmTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || _pendingOn == null) {
        timer.cancel();
        return;
      }
      if (_confirmLeftS <= 1) {
        final toRun = _pendingOn!;
        timer.cancel();
        _confirmTimer = null;
        setState(() {
          _pendingOn = null;
          _confirmLeftS = 0;
          _statusMessage = 'Sending: ${toRun.summary}';
        });
        unawaited(_dispatchParsed(toRun));
      } else {
        setState(() {
          _confirmLeftS--;
          _statusMessage =
              'Heard "${_pendingOn!.rawTranscript}" → ${_pendingOn!.summary} in ${_confirmLeftS}s';
        });
      }
    });
  }

  Future<void> _dispatchParsed(ParsedVoiceCommand parsed) async {
    final action = parsed.action;
    if (action == null || !mounted) return;
    await dispatchCommandWithFeedback(
      context,
      ref,
      action: action,
      params: parsed.params,
      priority: parsed.priority,
    );
  }

  @override
  Widget build(BuildContext context) {
    final unsupportedReason = ref.watch(voicePlatformUnsupportedReasonProvider);
    final role = ref.watch(authControllerProvider).effectiveRole;
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final canUseMic =
        unsupportedReason == null && role.canControl && snap.isLive;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: 'Voice Control (Push-to-Talk)',
            subtitle:
                'Hindi & English: "stage 1 on/off", "all off", "emergency stop".',
            icon: Icons.mic_rounded,
            accent: AppColors.teal,
          ),
          const SizedBox(height: 10),
          if (unsupportedReason != null) ...[
            Container(
              key: const Key('voice_unsupported_banner'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.warning.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    color: AppColors.warning,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      unsupportedReason,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ] else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: VoiceLocaleOption.values.map((opt) {
                return ChoiceChip(
                  label: Text(opt.label),
                  selected: _locale == opt,
                  onSelected: _listening
                      ? null
                      : (_) => setState(() => _locale = opt),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
          ],
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                key: const Key('voice_ptt_button'),
                style: _listening
                    ? FilledButton.styleFrom(
                        backgroundColor: AppColors.emergency,
                        foregroundColor: Colors.white,
                      )
                    : null,
                onPressed: canUseMic ? _toggleListen : null,
                icon: Icon(_listening ? Icons.stop_rounded : Icons.mic_rounded),
                label: Text(_listening ? 'Stop Listening' : 'Push to Talk'),
              ),
              if (_pendingOn != null)
                OutlinedButton.icon(
                  key: const Key('voice_cancel_on_button'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.emergency,
                    side: const BorderSide(color: AppColors.emergency),
                  ),
                  onPressed: _cancelPendingOn,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  label: Text('Cancel (${_confirmLeftS}s)'),
                ),
              if (_listening)
                const StatusPill(
                  label: 'Listening',
                  color: AppColors.emergency,
                  compact: true,
                ),
            ],
          ),
          if (_partialText.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Heard: "$_partialText"',
              style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            _statusMessage,
            key: const Key('voice_status_text'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _isError
                  ? AppColors.emergency
                  : (_isWarning ? AppColors.warning : null),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'OFF and Emergency Stop run immediately. ON waits 3 seconds so you can cancel. Safety locks, Stage 1+4 power limit, and no-reset-by-voice always apply.',
            style: TextStyle(fontSize: 11),
          ),
        ],
      ),
    );
  }
}
