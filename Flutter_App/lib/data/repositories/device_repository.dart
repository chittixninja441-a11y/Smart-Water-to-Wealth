import 'dart:async';

import '../../core/config/app_config.dart';
import '../../domain/models/command_ack.dart';
import '../../domain/models/connection_status.dart';
import '../../domain/models/device_snapshot.dart';

/// Single shared repository contract for Cloud, Local, and Hybrid modes.
abstract class DeviceRepository {
  Stream<DeviceSnapshot> get snapshots;
  DeviceSnapshot get currentSnapshot;

  Future<void> start();
  Future<void> stop();
  Future<void> refresh();

  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  });

  void acknowledgeAppAlert(String alertType);
  void clearAcknowledgedAppAlerts();

  void dispose();
}

/// Safe idle repository when neither Firebase nor a local ESP32 is active.
class OfflineDeviceRepository implements DeviceRepository {
  final _controller = StreamController<DeviceSnapshot>.broadcast();
  final DeviceSnapshot _snapshot;

  OfflineDeviceRepository({ConnectionStatus? status, String? error})
    : _snapshot = DeviceSnapshot(
        connectionStatus:
            status ??
            const ConnectionStatus(
              state: LivenessState.unconfigured,
              activePath: 'none',
              detail: 'Configure Firebase and sign in, or pair an ESP32 in Local Wi-Fi Mode.',
            ),
        lastError: error,
      );

  @override
  Stream<DeviceSnapshot> get snapshots => _controller.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snapshot;

  @override
  Future<void> start() async {
    _controller.add(_snapshot);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async {
    _controller.add(_snapshot);
  }

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    return CommandAck(
      commandId: 'offline',
      action: action,
      source: 'none',
      sender: 'app',
      status: 'REJECTED',
      result: '',
      error: 'UNAUTHORIZED',
    );
  }

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() {
    _controller.close();
  }
}
