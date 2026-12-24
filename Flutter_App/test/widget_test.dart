import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/app_shell.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/alert_item.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/emergency_state.dart';
import 'package:smart_waste_to_wealth/domain/models/reported_state.dart';
import 'package:smart_waste_to_wealth/domain/models/telemetry.dart';
import 'package:smart_waste_to_wealth/features/login/login_screen.dart';

class FakeDeviceRepository implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<(String action, Map<String, dynamic> params, int priority)> sent =
      [];
  DeviceSnapshot _snap;

  FakeDeviceRepository(this._snap);

  @override
  Stream<DeviceSnapshot> get snapshots => _ctrl.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snap;

  void emit(DeviceSnapshot snap) {
    _snap = snap;
    _ctrl.add(snap);
  }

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

class _FakeAuthController extends AuthController {
  final AuthState _initial;
  _FakeAuthController(this._initial);

  @override
  AuthState build() => _initial;
}

class _FixedUpdateNotifier extends UpdateCheckNotifier {
  @override
  UpdateCheckState build() => const UpdateCheckState();
}

DeviceSnapshot _sampleSnapshot({bool emergencyLatched = false}) {
  final now = DateTime.now();
  return DeviceSnapshot(
    connectionStatus: ConnectionStatus(
      state: LivenessState.cloudConnected,
      activePath: 'cloud',
      lastHeartbeatChangeAt: now,
      lastHeartbeatSeq: 42,
    ),
    telemetry: Telemetry(
      seq: 42,
      uptimeMs: 120000,
      gas: const GasReading(
        raw: 850,
        pct: 20.7,
        state: 'NORMAL',
        threshold: 1800,
      ),
      dht: const DhtReading(
        tempC: 30.5,
        humidity: 58,
        ok: true,
        state: 'NORMAL',
      ),
      turbidity: const TurbidityReading(ntu: 12.4, simulated: true),
      receivedAt: now,
    ),
    history: List.generate(
      10,
      (i) => TelemetrySample(
        seq: 32 + i,
        timestamp: now.subtract(Duration(seconds: (10 - i) * 3)),
        gasRaw: 800 + i * 5.0,
        tempC: 29.0 + i * 0.2,
        humidity: 55.0 + i * 0.3,
        turbidityNtu: 12.0 + i * 0.1,
      ),
    ),
    reportedState: ReportedState(
      revision: 9,
      stage1: const StageMotorState(on: true, speed: 60, rampPct: 60),
      emergency: emergencyLatched,
      safetyLock: emergencyLatched ? 'EMERGENCY' : 'NONE',
    ),
    emergency: EmergencyState(
      latched: emergencyLatched,
      cause: emergencyLatched ? 'REMOTE' : '',
      reason: emergencyLatched ? 'Test stop' : '',
      by: emergencyLatched ? 'uid-op' : '',
    ),
    activeAlerts: [
      const AlertItem(
        type: 'GAS_HIGH',
        active: true,
        level: 'WARNING',
        message: 'Sample warning',
        sinceMs: 1766500000000,
      ),
    ],
  );
}

Future<PreferencesStore> _fakePrefs() async {
  SharedPreferences.setMockInitialValues({});
  return PreferencesStore.open();
}

void main() {
  testWidgets(
    'Emergency flow: stop -> confirm -> latched banner -> RESET rearm',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final prefs = await _fakePrefs();
      final repo = FakeDeviceRepository(
        _sampleSnapshot(emergencyLatched: false),
      );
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

      final container = ProviderContainer(
        overrides: [
          preferencesStoreProvider.overrideWithValue(prefs),
          secureKvStoreProvider.overrideWithValue(InMemorySecureKvStore()),
          deviceRepositoryProvider.overrideWithValue(repo),
          deviceSnapshotProvider.overrideWith((ref) => repo.snapshots),
          authControllerProvider.overrideWith(
            () => _FakeAuthController(authState),
          ),
          updateCheckProvider.overrideWith(_FixedUpdateNotifier.new),
          navigationIndexProvider.overrideWith(_FixedIndexNotifier.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(theme: AppTheme.dark(), home: const AppShell()),
        ),
      );
      repo.emit(_sampleSnapshot(emergencyLatched: false));
      await tester.pumpAndSettle();

      // Tap big EMERGENCY STOP button
      await tester.tap(find.byKey(const Key('emergency_big_stop_button')));
      await tester.pumpAndSettle();
      expect(find.text('Trigger Emergency Stop?'), findsOneWidget);

      await tester.tap(find.text('STOP ALL NOW'));
      await tester.pumpAndSettle();
      expect(repo.sent.length, 1);
      expect(repo.sent.first.$1, ProtocolActions.emergencyStop);
      expect(repo.sent.first.$3, 10);

      // Emit latched emergency state over stream
      repo.emit(_sampleSnapshot(emergencyLatched: true));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('emergency_latched_banner')), findsOneWidget);

      // Open rearm dialog and confirm RESET gate
      await tester.tap(find.byKey(const Key('emergency_rearm_button')));
      await tester.pumpAndSettle();

      final submitBtn = tester.widget<FilledButton>(
        find.byKey(const Key('rearm_submit_button')),
      );
      expect(submitBtn.onPressed, isNull);

      await tester.enterText(
        find.byKey(const Key('rearm_confirm_field')),
        'WRONG',
      );
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('rearm_submit_button')))
            .onPressed,
        isNull,
      );

      await tester.enterText(
        find.byKey(const Key('rearm_confirm_field')),
        'RESET',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('rearm_submit_button')));
      await tester.pumpAndSettle();

      expect(repo.sent.last.$1, ProtocolActions.emergencyReset);
      expect(repo.sent.last.$2['confirm'], 'RESET-EMERGENCY');
    },
  );

  group('Responsive layout overflow checks (360x640, 640x360, 1280x800)', () {
    final sizes = const [Size(360, 640), Size(640, 360), Size(1280, 800)];

    for (final size in sizes) {
      testWidgets(
        'LoginScreen has no overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final prefs = await _fakePrefs();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                preferencesStoreProvider.overrideWithValue(prefs),
                secureKvStoreProvider.overrideWithValue(
                  InMemorySecureKvStore(),
                ),
                authControllerProvider.overrideWith(
                  () =>
                      _FakeAuthController(const AuthState(isInitialized: true)),
                ),
                updateCheckProvider.overrideWith(_FixedUpdateNotifier.new),
              ],
              child: MaterialApp(
                theme: AppTheme.dark(),
                home: const LoginScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'All shell screens have no overflow at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final prefs = await _fakePrefs();
          final repo = FakeDeviceRepository(_sampleSnapshot());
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

          final container = ProviderContainer(
            overrides: [
              preferencesStoreProvider.overrideWithValue(prefs),
              secureKvStoreProvider.overrideWithValue(InMemorySecureKvStore()),
              deviceRepositoryProvider.overrideWithValue(repo),
              deviceSnapshotProvider.overrideWith(
                (ref) => Stream.value(repo.currentSnapshot),
              ),
              authControllerProvider.overrideWith(
                () => _FakeAuthController(authState),
              ),
              updateCheckProvider.overrideWith(_FixedUpdateNotifier.new),
            ],
          );
          addTearDown(container.dispose);

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: AppTheme.dark(),
                home: const AppShell(),
              ),
            ),
          );
          for (var i = 0; i < 8; i++) {
            container.read(navigationIndexProvider.notifier).setIndex(i);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason:
                  'Exception/overflow on tab $i at ${size.width.toInt()}x${size.height.toInt()}',
            );
          }
        },
      );
    }
  });
}

class _FixedIndexNotifier extends NavigationIndexNotifier {
  @override
  int build() => 4; // Emergency screen
}
