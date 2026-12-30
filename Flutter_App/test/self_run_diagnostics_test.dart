import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/diag_report.dart';
import 'package:smart_waste_to_wealth/shared/widgets/system_health_card.dart';

class _FakeDiagRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<(String, Map<String, dynamic>)> sent = [];
  final DeviceSnapshot _snap;

  _FakeDiagRepo(this._snap);

  @override
  Stream<DeviceSnapshot> get snapshots => _ctrl.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snap;

  @override
  Future<void> start() async => _ctrl.add(_snap);

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    sent.add((action, params));
    return CommandAck(
      commandId: 'c-diag',
      action: action,
      source: 'local',
      sender: 'op',
      status: 'EXECUTED',
      result: 'diagnostics started',
    );
  }

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() => _ctrl.close();
}

class _OpAuth extends AuthController {
  @override
  AuthState build() => AuthState(
    isInitialized: true,
    session: AuthSession(
      uid: 'u1',
      email: 'op@test.com',
      idToken: 't',
      refreshToken: 'r',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      role: UserRole.operator,
    ),
  );
}

void main() {
  test('DiagReport.fromJson parses statuses, counts, and metadata', () {
    final report = DiagReport.fromJson({
      'seq': 3,
      'ts': 1766500000000,
      'uptimeMs': 12345,
      'overall': 'WARN',
      'source': 'COMMAND',
      'freeHeap': 143360,
      'resetReason': 'POWERON',
      'abnormalResets': 0,
      'buzzerChirped': true,
      'checks': {
        'oled': {'status': 'PASS', 'detail': 'SH1106 0x3C OK'},
        'dht11': {'status': 'PASS', 'detail': '30.5C 52%'},
        'mq2': {'status': 'WARN', 'detail': 'Warmup 20s raw=400'},
        'nvs': {'status': 'PASS', 'detail': 'WiFi+Cloud+custom PIN OK'},
        'network': {'status': 'PASS', 'detail': 'RSSI -58 NTP+Cloud OK'},
        'memory': {'status': 'PASS', 'detail': 'heap 140KB, POWERON'},
        'buzzer': {'status': 'PASS', 'detail': '50ms chirp sent (GPIO23)'},
        'waterLower': {'status': 'PASS', 'detail': '0% (off=0 on=0)'},
        'waterUpper': {'status': 'PASS', 'detail': '0% (off=0 on=0)'},
        'l298n': {'status': 'PASS', 'detail': 'S1=OFF S4=OFF (no FB sensor)'},
        'relays': {'status': 'PASS', 'detail': 'S3=OFF S5=OFF (no FB sensor)'},
      },
    });
    expect(report.seq, 3);
    expect(report.sourceLabel, 'App Check');
    expect(report.passCount, 10);
    expect(report.warnCount, 1);
    expect(report.failCount, 0);
    expect(report.buzzerChirped, isTrue);
  });

  testWidgets('SystemHealthCard renders 11 checks and dispatches RUN_DIAG', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final report = DiagReport.fromJson({
      'seq': 1,
      'overall': 'PASS',
      'source': 'BOOT',
      'freeHeap': 148000,
      'resetReason': 'POWERON',
      'abnormalResets': 0,
      'checks': {
        'oled': {'status': 'PASS', 'detail': 'SH1106 0x3C OK'},
        'dht11': {'status': 'PASS', 'detail': '29.0C 50%'},
        'mq2': {'status': 'PASS', 'detail': 'raw=700 (1.10V)'},
        'nvs': {'status': 'PASS', 'detail': 'WiFi+Cloud+custom PIN OK'},
        'network': {'status': 'PASS', 'detail': 'RSSI -55 NTP+Cloud OK'},
        'memory': {'status': 'PASS', 'detail': 'heap 144KB, POWERON'},
        'buzzer': {'status': 'PASS', 'detail': 'Ready (no chirp)'},
        'waterLower': {'status': 'PASS', 'detail': '0% (off=0 on=0)'},
        'waterUpper': {'status': 'PASS', 'detail': '0% (off=0 on=0)'},
        'l298n': {'status': 'PASS', 'detail': 'S1=OFF S4=OFF (no FB sensor)'},
        'relays': {'status': 'PASS', 'detail': 'S3=OFF S5=OFF (no FB sensor)'},
      },
    });
    final repo = _FakeDiagRepo(
      DeviceSnapshot(
        diag: report,
        connectionStatus: const ConnectionStatus(
          state: LivenessState.localConnected,
          activePath: 'local',
        ),
      ),
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_OpAuth.new),
          deviceRepositoryProvider.overrideWithValue(repo),
          deviceSnapshotProvider.overrideWith((_) => Stream.value(repo.currentSnapshot)),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(12),
              child: SystemHealthCard(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('System Health'), findsOneWidget);
    expect(find.text('ALL PASS'), findsOneWidget);
    expect(find.text('OLED Display'), findsOneWidget);
    expect(find.text('Water Lower (D34)'), findsOneWidget);
    expect(find.text('L298N Motor Driver'), findsOneWidget);
    expect(find.text('Buzzer (BC547)'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byKey(const Key('diag_run_check_button')));
    await tester.tap(find.byKey(const Key('diag_run_check_button')));
    await tester.pumpAndSettle();
    expect(repo.sent.length, 1);
    expect(repo.sent.first.$1, ProtocolActions.runDiag);
    expect(repo.sent.first.$2['chirpBuzzer'], isFalse);

    // Dismiss the acknowledgement SnackBar before tapping the second button.
    final ctx = tester.element(find.byType(SystemHealthCard));
    ScaffoldMessenger.of(ctx).removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('diag_run_chirp_button')));
    await tester.tap(find.byKey(const Key('diag_run_chirp_button')));
    await tester.pumpAndSettle();
    expect(repo.sent.length, 2);
    expect(repo.sent.last.$2['chirpBuzzer'], isTrue);
  });
}
