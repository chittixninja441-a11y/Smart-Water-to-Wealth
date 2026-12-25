import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/app_shell.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/local/local_lan_client.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/repositories/local_device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/alert_item.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/paired_device.dart';
import 'package:smart_waste_to_wealth/domain/models/reported_state.dart';
import 'package:smart_waste_to_wealth/domain/models/telemetry.dart';

class _FakeRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final DeviceSnapshot _snap;

  _FakeRepo(this._snap);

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
  }) async => CommandAck(
    commandId: 'c1766500000000-00000001',
    action: action,
    source: 'local',
    sender: 'a1b2c3d4',
    status: 'EXECUTED',
    result: 'OK',
  );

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

class _FixedUpdates extends UpdateCheckNotifier {
  @override
  UpdateCheckState build() => const UpdateCheckState();
}

const _paired = PairedDevice(
  pairId: 'a1b2c3d4',
  deviceId: 'w2w-esp32-01',
  name: 'W2W',
  ip: '192.168.4.1',
  sessionKey:
      '0d70f8777f222547228a86e19543ff1c965d3a325a3282d14d55165fdd40f2e0',
  counter: 0,
  pairedAtMs: 0,
);

DeviceSnapshot _gasFaultSnapshot() {
  final now = DateTime.now();
  return DeviceSnapshot(
    connectionStatus: ConnectionStatus(
      state: LivenessState.cloudConnected,
      activePath: 'cloud',
      lastHeartbeatChangeAt: now.subtract(const Duration(seconds: 2)),
      lastHeartbeatSeq: 55,
    ),
    telemetry: Telemetry(
      seq: 55,
      uptimeMs: 60000,
      gas: const GasReading(
        raw: 0,
        pct: 0.0,
        state: 'FAULT',
        threshold: 1800,
      ),
      dht: const DhtReading(
        tempC: 29.0,
        humidity: 52,
        ok: true,
        state: 'NORMAL',
      ),
      turbidity: const TurbidityReading(ntu: 30.0, simulated: true),
      receivedAt: now,
    ),
    reportedState: const ReportedState(
      revision: 12,
      stage1: StageMotorState(on: true, speed: 60, rampPct: 60),
    ),
    activeAlerts: const [
      AlertItem(
        type: 'GAS_SENSOR_FAULT',
        active: true,
        level: 'WARNING',
        message: 'MQ-2 sensor stuck/disconnected (raw 0)',
        sinceMs: 1766500000000,
      ),
    ],
    alertLog: const [
      AlertItem(
        type: 'FAILSAFE',
        active: false,
        level: 'WARNING',
        message: 'Comm lost >30s -> ALL_OFF',
        sinceMs: 1766499900000,
        clearedAtMs: 1766499935000,
      ),
    ],
  );
}

void main() {
  test('ConnectionStatus.primaryHeadline produces plain Online/Offline lines', () {
    final now = DateTime(2026, 12, 25, 12, 0, 10);
    expect(
      ConnectionStatus(
        state: LivenessState.cloudConnected,
        activePath: 'cloud',
        lastHeartbeatChangeAt: now.subtract(const Duration(seconds: 2)),
        lastHeartbeatSeq: 5,
      ).primaryHeadline(now),
      'Online - synced 2s ago',
    );
    expect(
      ConnectionStatus(
        state: LivenessState.localConnected,
        activePath: 'local',
        lastHeartbeatChangeAt: now.subtract(const Duration(seconds: 1)),
        lastHeartbeatSeq: 5,
      ).primaryHeadline(now),
      'Online (Wi-Fi) - synced 1s ago',
    );
    expect(
      ConnectionStatus(
        state: LivenessState.deviceOffline,
        activePath: 'cloud',
        lastHeartbeatChangeAt: now.subtract(const Duration(seconds: 42)),
        lastHeartbeatSeq: 5,
      ).primaryHeadline(now),
      'Offline - no update for 42s',
    );
    expect(
      const ConnectionStatus(state: LivenessState.reconnecting)
          .primaryHeadline(now),
      'Offline - reconnecting to ESP32',
    );
  });

  test('LocalDeviceRepository populates desiredState and parses alertLog', () async {
    final client = MockClient((req) async {
      if (req.url.path == '/api/status') {
        return http.Response(
          jsonEncode({
            'heartbeat': {'seq': 2, 'uptimeMs': 12000, 'online': true},
            'reportedState': {
              'revision': 4,
              'stage1': {'on': false, 'speed': 70, 'rampPct': 0},
              'stage3': {'on': false},
              'stage4': {'on': false, 'speed': 60, 'rampPct': 0},
              'stage5': {'on': false},
            },
            'alerts': [],
            'alertLog': [
              {
                'type': 'FAILSAFE',
                'active': false,
                'level': 'WARNING',
                'message': 'Comm lost >30s -> ALL_OFF',
                'since': 1766500000000,
                'clearedAt': 1766500035000,
              },
              {
                'type': 'GAS_SENSOR_FAULT',
                'active': true,
                'level': 'WARNING',
                'message': 'MQ-2 sensor stuck/disconnected (raw 0)',
                'since': 1766500050000,
                'clearedAt': 0,
              },
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/api/command') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'commandId': body['commandId'],
            'action': body['action'],
            'source': 'local',
            'sender': _paired.pairId,
            'status': 'EXECUTED',
            'result': 'stage1 ON speed 75',
            'error': 'NONE',
            'revision': 5,
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final lan = LocalLanClient(
      client: client,
      secureStore: InMemorySecureKvStore(),
    );
    await lan.savePairedDevice(_paired);

    final repo = LocalDeviceRepository(lanClient: lan, pairedDevice: _paired);
    addTearDown(repo.dispose);
    await repo.start();

    expect(repo.currentSnapshot.alertLog.length, 2);
    expect(repo.currentSnapshot.alertLog.first.type, 'GAS_SENSOR_FAULT');
    expect(repo.currentSnapshot.alertLog.last.type, 'FAILSAFE');

    await repo.sendCommand(
      ProtocolActions.stageSet,
      params: const {'stage': 1, 'on': true, 'speed': 75},
    );
    expect(repo.currentSnapshot.desiredState.stage1.on, isTrue);
    expect(repo.currentSnapshot.desiredState.stage1.speed, 75);
  });

  testWidgets(
    '360x640 with large text shows Stage 2 gas fault in red, plain Controls text, and zero overflows across all tabs',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({});
      final prefs = await PreferencesStore.open();
      final repo = _FakeRepo(_gasFaultSnapshot());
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
          authControllerProvider.overrideWith(() => _FakeAuth(authState)),
          updateCheckProvider.overrideWith(_FixedUpdates.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: const MediaQuery(
              data: MediaQueryData(
                size: Size(360, 640),
                textScaler: TextScaler.linear(1.5),
              ),
              child: AppShell(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 0 (Home): large status line + red gas fault warning (scroll down for KPI / Stage 2 cards)
      expect(find.byKey(const Key('home_status_headline')), findsOneWidget);
      expect(find.textContaining('Online - synced'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Sensor fault: gas protection NOT working'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Sensor fault: gas protection NOT working'),
        findsWidgets,
      );
      expect(find.text('Monitoring'), findsNothing);

      // Tab 1 (Controls): no desiredState/TTL jargon, Stage 2 fault warning, no Active (MQ-2)
      container.read(navigationIndexProvider.notifier).setIndex(1);
      await tester.pumpAndSettle();
      expect(find.textContaining('desiredState'), findsNothing);
      expect(find.textContaining('TTL'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Sensor fault: gas protection NOT working'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Active (MQ-2)'), findsNothing);
      expect(
        find.text('Sensor fault: gas protection NOT working'),
        findsOneWidget,
      );

      // Tab 3 (Alerts): gas fault warning shown + alert history populated
      container.read(navigationIndexProvider.notifier).setIndex(3);
      await tester.pumpAndSettle();
      expect(
        find.text('Sensor fault: gas protection NOT working'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('Alert History (1)'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Alert History (1)'), findsOneWidget);

      // Check all 8 tabs for overflow/exceptions at 360x640 @ 1.5x text scale
      for (var i = 0; i < 8; i++) {
        container.read(navigationIndexProvider.notifier).setIndex(i);
        await tester.pumpAndSettle();
        expect(
          tester.takeException(),
          isNull,
          reason: 'Overflow/exception on tab $i at 360x640 (1.5x text scale)',
        );
      }
    },
  );
}
