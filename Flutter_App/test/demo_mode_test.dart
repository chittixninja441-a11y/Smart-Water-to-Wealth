import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/services/demo_controller.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/emergency_state.dart';
import 'package:smart_waste_to_wealth/features/monitoring/live_monitoring_screen.dart';
import 'package:smart_waste_to_wealth/shared/widgets/demo_mode_card.dart';

class _RecordingRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<String> log = [];
  DeviceSnapshot _snap;

  _RecordingRepo(this._snap);

  void emit(DeviceSnapshot next) {
    _snap = next;
    _ctrl.add(next);
  }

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
    log.add('$action:${params['stage'] ?? ''}:${params['on'] ?? ''}:${params['speed'] ?? ''}');
    return CommandAck(
      commandId: 'c1',
      action: action,
      source: 'local',
      sender: 'op',
      status: 'EXECUTED',
      result: 'ok',
    );
  }

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() => _ctrl.close();
}

class _OperatorAuth extends AuthController {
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
  test('5-stage demo sequence never overlaps Stage 1 and Stage 4', () async {
    final repo = _RecordingRepo(
      const DeviceSnapshot(
        connectionStatus: ConnectionStatus(
          state: LivenessState.localConnected,
          activePath: 'local',
        ),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_OperatorAuth.new),
        deviceRepositoryProvider.overrideWithValue(repo),
        demoControllerProvider.overrideWith(
          () => DemoController(
            stageOnDuration: const Duration(milliseconds: 10),
            gasCheckDuration: const Duration(milliseconds: 10),
            stage5Duration: const Duration(milliseconds: 10),
            interStagePause: const Duration(milliseconds: 5),
            simTickInterval: const Duration(milliseconds: 10),
          ),
        ),
      ],
    );
    final sub = container.listen(deviceSnapshotProvider, (_, _) {});
    addTearDown(() {
      sub.close();
      container.dispose();
      repo.dispose();
    });
    await repo.start();
    await Future<void>.delayed(Duration.zero);

    await container
        .read(demoControllerProvider.notifier)
        .startHardwareSequence();

    expect(repo.log, [
      'STAGE_SET:1:true:40',
      'STAGE_SET:1:false:',
      'STAGE_SET:3:true:',
      'STAGE_SET:3:false:',
      'STAGE_SET:4:true:40',
      'STAGE_SET:4:false:',
      'STAGE_SET:5:true:',
      'STAGE_SET:5:false:',
      'ALL_OFF:::',
    ]);
    final state = container.read(demoControllerProvider);
    expect(state.sequenceRunning, isFalse);
    expect(state.sequenceError, isNull);
  });

  test('Simulation demo populates Gas/Heat/Turbidity and auto-stops on real emergency', () async {
    final repo = _RecordingRepo(
      const DeviceSnapshot(
        connectionStatus: ConnectionStatus(
          state: LivenessState.localConnected,
          activePath: 'local',
        ),
      ),
    );
    final container = ProviderContainer(
      overrides: [
        authControllerProvider.overrideWith(_OperatorAuth.new),
        deviceRepositoryProvider.overrideWithValue(repo),
        demoControllerProvider.overrideWith(
          () => DemoController(simTickInterval: const Duration(milliseconds: 20)),
        ),
      ],
    );
    final sub = container.listen(deviceSnapshotProvider, (_, _) {});
    addTearDown(() {
      sub.close();
      container.dispose();
      repo.dispose();
    });
    await repo.start();

    expect(container.read(demoControllerProvider).simActive, isFalse);

    container.read(demoControllerProvider.notifier).startSimulationDemo();
    final activeState = container.read(demoControllerProvider);
    expect(activeState.simActive, isTrue);
    expect(activeState.simHistory.length, greaterThanOrEqualTo(20));

    // Real emergency latch immediately turns off simulation mode.
    repo.emit(
      const DeviceSnapshot(
        connectionStatus: ConnectionStatus(
          state: LivenessState.localConnected,
          activePath: 'local',
        ),
        emergency: EmergencyState(latched: true, cause: 'GAS', reason: 'test'),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(container.read(demoControllerProvider).simActive, isFalse);
  });

  test('Default 5-stage demo timing totals exactly 60 seconds (1 minute)', () {
    final ctrl = DemoController();
    expect(ctrl.plannedTotalSeconds, 60);
  });

  testWidgets('DemoModeCard, SensorSimulationCard and simulation banner fit 360x640 with zero overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = _RecordingRepo(
      const DeviceSnapshot(
        connectionStatus: ConnectionStatus(
          state: LivenessState.localConnected,
          activePath: 'local',
        ),
      ),
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_OperatorAuth.new),
          deviceRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(12),
              child: Column(
                children: [
                  DemoModeCard(),
                  SizedBox(height: 10),
                  SensorSimulationCard(),
                  SizedBox(height: 500, child: LiveMonitoringScreen()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('demo_start_sequence_button')), findsOneWidget);
    expect(find.byKey(const Key('demo_toggle_sim_button')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('demo_toggle_sim_button')));
    await tester.pump();
    expect(find.byKey(const Key('monitoring_demo_sim_banner')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
