import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/reported_state.dart';
import 'package:smart_waste_to_wealth/features/controls/controls_screen.dart';

class _RecordingRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<(String action, Map<String, dynamic> params)> sent = [];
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
    sent.add((action, params));
    return CommandAck(
      commandId: 'c1766500000000-00000001',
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

Future<void> _pumpControls(
  WidgetTester tester, {
  required _RecordingRepo repo,
  required UserRole role,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  SharedPreferences.setMockInitialValues({});
  final prefs = await PreferencesStore.open();
  final authState = AuthState(
    isInitialized: true,
    session: AuthSession(
      uid: 'uid-1',
      email: 'u@example.com',
      idToken: 'tok',
      refreshToken: 'rt',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      role: role,
    ),
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        preferencesStoreProvider.overrideWithValue(prefs),
        secureKvStoreProvider.overrideWithValue(InMemorySecureKvStore()),
        deviceRepositoryProvider.overrideWithValue(repo),
        deviceSnapshotProvider.overrideWith((ref) => repo.snapshots),
        authControllerProvider.overrideWith(() => _FakeAuth(authState)),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(body: ControlsScreen()),
      ),
    ),
  );
  await repo.start();
  await tester.pump();
}

DeviceSnapshot _snapWithBuzzer({
  bool silenced = false,
  int silenceLeftS = 0,
  String testPattern = 'NONE',
  bool emergency = false,
  String safetyLock = 'NONE',
}) {
  return DeviceSnapshot(
    connectionStatus: ConnectionStatus(
      state: LivenessState.cloudConnected,
      activePath: 'cloud',
      lastHeartbeatChangeAt: DateTime.now(),
      lastHeartbeatSeq: 10,
    ),
    reportedState: ReportedState(
      revision: 3,
      emergency: emergency,
      safetyLock: safetyLock,
      buzzer: BuzzerState(
        silenced: silenced,
        silenceLeftS: silenceLeftS,
        testPattern: testPattern,
      ),
    ),
  );
}

void main() {
  test('BuzzerState.fromJson parses valid fields and sanitizes unknown pattern', () {
    final s = BuzzerState.fromJson({
      'silenced': true,
      'silenceLeftS': 24,
      'testPattern': 'TEMP',
    });
    expect(s.silenced, isTrue);
    expect(s.silenceLeftS, 24);
    expect(s.testPattern, 'TEMP');
    expect(s.isTesting, isTrue);

    final bad = BuzzerState.fromJson({
      'silenced': false,
      'silenceLeftS': 999,
      'testPattern': 'BOGUS',
    });
    expect(bad.silenceLeftS, 300);
    expect(bad.testPattern, 'NONE');
    expect(bad.isTesting, isFalse);
  });

  testWidgets('Unmute disabled when not muted; mute countdown & test buttons dispatch TEST_BUZZER', (tester) async {
    final repo = _RecordingRepo(_snapWithBuzzer(silenced: false, silenceLeftS: 0));
    addTearDown(repo.dispose);

    await _pumpControls(tester, repo: repo, role: UserRole.operator);
    await tester.scrollUntilVisible(
      find.byKey(const Key('buzzer_unmute_button')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Unmute must be disabled when not muted.
    final unmute = tester.widget<FilledButton>(
      find.byKey(const Key('buzzer_unmute_button')),
    );
    expect(unmute.onPressed, isNull);

    // Test Gas, Test Temperature, Test Emergency, Stop Test dispatch TEST_BUZZER.
    for (final entry in const [
      ('buzzer_test_gas_button', 'GAS'),
      ('buzzer_test_temp_button', 'TEMP'),
      ('buzzer_test_emergency_button', 'EMERGENCY'),
      ('buzzer_test_stop_button', 'STOP'),
    ]) {
      await tester.ensureVisible(find.byKey(Key(entry.$1)));
      await tester.tap(find.byKey(Key(entry.$1)));
      await tester.pump();
      expect(repo.sent.last.$1, ProtocolActions.testBuzzer);
      expect(repo.sent.last.$2['pattern'], entry.$2);
    }
  });

  testWidgets('Muted state shows device countdown, enables Unmute, keeps Test enabled', (tester) async {
    final repo = _RecordingRepo(
      _snapWithBuzzer(silenced: true, silenceLeftS: 24, testPattern: 'GAS'),
    );
    addTearDown(repo.dispose);

    await _pumpControls(tester, repo: repo, role: UserRole.admin);
    await tester.scrollUntilVisible(
      find.byKey(const Key('buzzer_unmute_button')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('Muted: 24s left'), findsOneWidget);
    expect(find.text('Testing: GAS'), findsOneWidget);

    final unmute = tester.widget<FilledButton>(
      find.byKey(const Key('buzzer_unmute_button')),
    );
    expect(unmute.onPressed, isNotNull);

    // Test buttons stay enabled even while muted.
    final testGas = tester.widget<FilledButton>(
      find.byKey(const Key('buzzer_test_gas_button')),
    );
    expect(testGas.onPressed, isNotNull);

    await tester.ensureVisible(find.byKey(const Key('buzzer_unmute_button')));
    await tester.tap(find.byKey(const Key('buzzer_unmute_button')));
    await tester.pump();
    expect(repo.sent.last.$1, ProtocolActions.silenceBuzzer);
    expect(repo.sent.last.$2['durationS'], 0);
  });

  testWidgets('Real alarm and viewer role disable buzzer tests', (tester) async {
    final alarmRepo = _RecordingRepo(
      _snapWithBuzzer(emergency: true, safetyLock: 'EMERGENCY'),
    );
    addTearDown(alarmRepo.dispose);

    await _pumpControls(tester, repo: alarmRepo, role: UserRole.operator);
    await tester.scrollUntilVisible(
      find.byKey(const Key('buzzer_test_gas_button')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('buzzer_test_gas_button')))
          .onPressed,
      isNull,
    );
    expect(
      find.textContaining('Tests are disabled while a real alarm is active'),
      findsOneWidget,
    );

    final viewerRepo = _RecordingRepo(_snapWithBuzzer());
    addTearDown(viewerRepo.dispose);
    await _pumpControls(tester, repo: viewerRepo, role: UserRole.viewer);
    await tester.scrollUntilVisible(
      find.byKey(const Key('buzzer_test_gas_button')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('buzzer_test_gas_button')))
          .onPressed,
      isNull,
    );
  });
}
