import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/core/utils/voice_command_parser.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/features/controls/voice_control_card.dart';

class _FakeVoiceEngine implements VoiceEngine {
  bool initResult;
  bool permResult;
  int cancelCalls = 0;
  int stopCalls = 0;
  void Function(String words, bool isFinal)? lastOnResult;
  void Function(String errorMsg, bool permanent)? lastOnError;

  _FakeVoiceEngine({this.initResult = true, this.permResult = true});

  @override
  Future<bool> initialize({
    required void Function(String status) onStatus,
    required void Function(String errorMsg, bool permanent) onError,
  }) async {
    lastOnError = onError;
    return initResult;
  }

  @override
  Future<bool> hasPermission() async => permResult;

  @override
  Future<String?> resolveLocale(String preferredLocaleId) async =>
      preferredLocaleId;

  @override
  Future<void> listen({
    required String localeId,
    required void Function(String words, bool isFinal) onResult,
  }) async {
    lastOnResult = onResult;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
  }
}

class _RecordingRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<(String action, Map<String, dynamic> params, int priority)> sent =
      [];
  final DeviceSnapshot _snap;

  _RecordingRepo(this._snap);

  @override
  Stream<DeviceSnapshot> get snapshots => _ctrl.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snap;

  @override
  Future<void> start() async => _ctrl.add(_snap);

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async => _ctrl.add(_snap);

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    sent.add((action, params, priority));
    return CommandAck(
      commandId: 'c1766500000000-00000007',
      action: action,
      source: 'cloud',
      sender: 'uid-op',
      status: 'EXECUTED',
      result: 'OK',
    );
  }

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() => _ctrl.close();
}

class _FakeAuth extends AuthController {
  final AuthState _state;
  _FakeAuth(this._state);

  @override
  AuthState build() => _state;
}

Future<void> _pumpVoiceCard(
  WidgetTester tester, {
  required _FakeVoiceEngine engine,
  required _RecordingRepo repo,
  String? unsupportedReason,
  double textScale = 1.0,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await PreferencesStore.open();
  final authState = AuthState(
    isInitialized: true,
    session: AuthSession(
      uid: 'uid-op',
      email: 'op@example.com',
      idToken: 'tok',
      refreshToken: 'rt',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      role: UserRole.operator,
    ),
  );

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        preferencesStoreProvider.overrideWithValue(prefs),
        secureKvStoreProvider.overrideWithValue(InMemorySecureKvStore()),
        deviceRepositoryProvider.overrideWithValue(repo),
        deviceSnapshotProvider.overrideWith((ref) => repo.snapshots),
        authControllerProvider.overrideWith(() => _FakeAuth(authState)),
        voiceEngineProvider.overrideWithValue(engine),
        voicePlatformUnsupportedReasonProvider.overrideWithValue(
          unsupportedReason,
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const Scaffold(
          body: SingleChildScrollView(child: VoiceControlCard()),
        ),
      ),
    ),
  );
  await repo.start();
  await tester.pump();
}

DeviceSnapshot _liveSnap() => DeviceSnapshot(
  connectionStatus: ConnectionStatus(
    state: LivenessState.cloudConnected,
    activePath: 'cloud',
    lastHeartbeatChangeAt: DateTime.now(),
    lastHeartbeatSeq: 12,
  ),
);

void main() {
  test('VoiceCommandParser handles English, spoken numbers, Hindi, Hinglish, Stage 2, negations, reset block, and duplicates', () {
    expect(VoiceCommandParser.parse('stage 1 on').kind, VoiceIntentKind.stageOn);
    expect(VoiceCommandParser.parse('stage 1 on').stage, 1);
    expect(VoiceCommandParser.parse('stage one start').stage, 1);
    expect(VoiceCommandParser.parse('stage three off').kind, VoiceIntentKind.stageOff);
    expect(VoiceCommandParser.parse('stage three off').stage, 3);
    expect(VoiceCommandParser.parse('stage four on').stage, 4);
    expect(VoiceCommandParser.parse('stage five off').stage, 5);

    // Hindi Devanagari & Hinglish
    final hiOn = VoiceCommandParser.parse('स्टेज एक चालू करो');
    expect(hiOn.kind, VoiceIntentKind.stageOn);
    expect(hiOn.stage, 1);

    final hiOff = VoiceCommandParser.parse('स्टेज पाँच बंद');
    expect(hiOff.kind, VoiceIntentKind.stageOff);
    expect(hiOff.stage, 5);

    final hinglishOff = VoiceCommandParser.parse('stage teen band karo');
    expect(hinglishOff.kind, VoiceIntentKind.stageOff);
    expect(hinglishOff.stage, 3);

    // All off & emergency stop
    expect(VoiceCommandParser.parse('all off').kind, VoiceIntentKind.allOff);
    expect(VoiceCommandParser.parse('सब बंद करो').kind, VoiceIntentKind.allOff);
    expect(
      VoiceCommandParser.parse('emergency stop').kind,
      VoiceIntentKind.emergencyStop,
    );
    expect(
      VoiceCommandParser.parse('इमरजेंसी स्टॉप').kind,
      VoiceIntentKind.emergencyStop,
    );

    // Stage 2 cannot be switched
    expect(
      VoiceCommandParser.parse('stage 2 off').kind,
      VoiceIntentKind.stage2NotSwitchable,
    );
    expect(
      VoiceCommandParser.parse('स्टेज दो बंद').kind,
      VoiceIntentKind.stage2NotSwitchable,
    );

    // Emergency reset refused
    expect(
      VoiceCommandParser.parse('emergency reset').kind,
      VoiceIntentKind.resetRefused,
    );
    expect(
      VoiceCommandParser.parse('इमरजेंसी रीसेट').kind,
      VoiceIntentKind.resetRefused,
    );

    // Negations ignored
    expect(
      VoiceCommandParser.parse("don't turn on stage 1").kind,
      VoiceIntentKind.ignored,
    );
    expect(
      VoiceCommandParser.parse('stage 1 mat chalao').kind,
      VoiceIntentKind.ignored,
    );
    expect(
      VoiceCommandParser.parse('स्टेज 1 मत चालू करो').kind,
      VoiceIntentKind.ignored,
    );

    // Unclear / conflicting / unsupported phrases ignored
    expect(
      VoiceCommandParser.parse('stage 1 on off').kind,
      VoiceIntentKind.ignored,
    );
    expect(
      VoiceCommandParser.parse('stage 1 and stage 3 on').kind,
      VoiceIntentKind.ignored,
    );
    expect(VoiceCommandParser.parse('all on').kind, VoiceIntentKind.ignored);
    expect(VoiceCommandParser.parse('hello').kind, VoiceIntentKind.ignored);

    // Duplicate suppression window
    final guard = VoiceDuplicateGuard(window: const Duration(seconds: 3));
    final t0 = DateTime(2026, 12, 25, 12, 0, 0);
    expect(guard.accept('stage 3 off', now: t0), isTrue);
    expect(
      guard.accept('Stage 3 off!', now: t0.add(const Duration(seconds: 1))),
      isFalse,
    );
    expect(
      guard.accept('stage 3 off', now: t0.add(const Duration(seconds: 4))),
      isTrue,
    );
  });

  testWidgets('OFF and E-STOP run immediately; ON has 3s Cancel; Stage 2 & reset refused; duplicate ignored', (tester) async {
    final engine = _FakeVoiceEngine();
    final repo = _RecordingRepo(_liveSnap());
    addTearDown(repo.dispose);
    await _pumpVoiceCard(tester, engine: engine, repo: repo);

    // 1. Stage 3 OFF runs immediately
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('stage 3 off', true);
    await tester.pump();
    expect(repo.sent.length, 1);
    expect(repo.sent[0].$1, ProtocolActions.stageSet);
    expect(repo.sent[0].$2, {'stage': 3, 'on': false});

    // 2. Duplicate within 3s ignored
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('stage 3 off', true);
    await tester.pump();
    expect(repo.sent.length, 1);
    expect(find.textContaining('Duplicate'), findsOneWidget);

    // 3. Emergency stop runs immediately with priority 10
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('emergency stop', true);
    await tester.pump();
    expect(repo.sent.length, 2);
    expect(repo.sent[1].$1, ProtocolActions.emergencyStop);
    expect(repo.sent[1].$3, 10);

    // 4. Stage 1 ON shows 3s Cancel; Cancel prevents sending
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('stage 1 on', true);
    await tester.pump();
    expect(repo.sent.length, 2);
    expect(find.byKey(const Key('voice_cancel_on_button')), findsOneWidget);
    await tester.tap(find.byKey(const Key('voice_cancel_on_button')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(repo.sent.length, 2);

    // 5. Stage 4 ON allowed after 3s countdown completes
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('stage 4 on', true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(repo.sent.length, 3);
    expect(repo.sent[2].$1, ProtocolActions.stageSet);
    expect(repo.sent[2].$2, {'stage': 4, 'on': true});

    // 6. Stage 2 notice & emergency reset refused
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('stage 2 off', true);
    await tester.pump();
    expect(find.textContaining('cannot be switched'), findsOneWidget);
    expect(repo.sent.length, 3);

    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    engine.lastOnResult!('emergency reset', true);
    await tester.pump();
    expect(find.textContaining('disabled for voice'), findsOneWidget);
    expect(repo.sent.length, 3);
  });

  testWidgets('handles microphone denial, background stop, and Windows unsupported message at 360x640 large text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // 1. Microphone denied
    final deniedEngine = _FakeVoiceEngine(initResult: false, permResult: false);
    final repo = _RecordingRepo(_liveSnap());
    addTearDown(repo.dispose);
    await _pumpVoiceCard(
      tester,
      engine: deniedEngine,
      repo: repo,
      textScale: 1.5,
    );
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    expect(find.textContaining('Microphone permission denied'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 2. Background pauses active listening
    final activeEngine = _FakeVoiceEngine();
    await _pumpVoiceCard(
      tester,
      engine: activeEngine,
      repo: repo,
      textScale: 1.5,
    );
    await tester.tap(find.byKey(const Key('voice_ptt_button')));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(activeEngine.cancelCalls, 1);
    expect(find.textContaining('background'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows unsupported message displays clearly and disables mic button at 360x640 large text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final activeEngine = _FakeVoiceEngine();
    final repo = _RecordingRepo(_liveSnap());
    addTearDown(repo.dispose);
    await _pumpVoiceCard(
      tester,
      engine: activeEngine,
      repo: repo,
      unsupportedReason:
          'Voice control is not supported reliably on Windows yet.',
      textScale: 1.5,
    );
    expect(find.byKey(const Key('voice_unsupported_banner')), findsOneWidget);
    final btn = tester.widget<FilledButton>(
      find.byKey(const Key('voice_ptt_button')),
    );
    expect(btn.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}
