import 'dart:async';

import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../domain/models/command_ack.dart';
import '../../domain/models/connection_status.dart';
import '../../domain/models/device_command.dart';
import '../../domain/models/device_snapshot.dart';
import 'device_repository.dart';

/// Orchestrates CLOUD / LOCAL / HYBRID repository access.
///
/// Safety rule: In HYBRID mode, prefers local when the paired ESP32 is
/// reachable/live on LAN, otherwise uses cloud. A single command is NEVER
/// sent over both paths.
class HybridDeviceRepository implements DeviceRepository {
  final ConnectionMode mode;
  final DeviceRepository? cloudRepo;
  final DeviceRepository? localRepo;
  final Duration failoverGrace;

  final _controller = StreamController<DeviceSnapshot>.broadcast();
  StreamSubscription<DeviceSnapshot>? _cloudSub;
  StreamSubscription<DeviceSnapshot>? _localSub;
  DeviceSnapshot _latestCloud = const DeviceSnapshot();
  DeviceSnapshot _latestLocal = const DeviceSnapshot();
  DeviceSnapshot _current = const DeviceSnapshot();
  bool _usingLocal = false;
  Timer? _failoverTimer;

  HybridDeviceRepository({
    required this.mode,
    this.cloudRepo,
    this.localRepo,
    this.failoverGrace = const Duration(seconds: 6),
  });

  bool get _preferLocal {
    if (mode == ConnectionMode.local) return true;
    if (mode == ConnectionMode.cloud) return false;
    if (localRepo == null) return false;
    if (cloudRepo == null) return true;
    return _usingLocal;
  }

  void _updateFailoverState() {
    if (mode != ConnectionMode.hybrid ||
        localRepo == null ||
        cloudRepo == null) {
      return;
    }
    if (_latestLocal.isLive) {
      _failoverTimer?.cancel();
      _failoverTimer = null;
      _usingLocal = true;
      return;
    }
    if (_usingLocal && _failoverTimer == null) {
      _failoverTimer = Timer(failoverGrace, () {
        _failoverTimer = null;
        if (!_latestLocal.isLive) {
          _usingLocal = false;
          _emitMerged();
        }
      });
    }
  }

  DeviceRepository? get _activeRepo {
    if (mode == ConnectionMode.local) return localRepo;
    if (mode == ConnectionMode.cloud) return cloudRepo;
    return _preferLocal ? localRepo : (cloudRepo ?? localRepo);
  }

  @override
  Stream<DeviceSnapshot> get snapshots => _controller.stream;

  @override
  DeviceSnapshot get currentSnapshot => _current;

  @override
  Future<void> start() async {
    final starts = <Future<void>>[];
    if (mode != ConnectionMode.cloud && localRepo != null) {
      _localSub = localRepo!.snapshots.listen((snap) {
        _latestLocal = snap;
        _updateFailoverState();
        _emitMerged();
      });
      starts.add(localRepo!.start());
    }
    if (mode != ConnectionMode.local && cloudRepo != null) {
      _cloudSub = cloudRepo!.snapshots.listen((snap) {
        _latestCloud = snap;
        _updateFailoverState();
        _emitMerged();
      });
      starts.add(cloudRepo!.start());
    }
    _emitMerged();
    if (starts.isNotEmpty) {
      await Future.wait(starts);
    }
    _emitMerged();
  }

  @override
  Future<void> stop() async {
    _failoverTimer?.cancel();
    _failoverTimer = null;
    await _cloudSub?.cancel();
    await _localSub?.cancel();
    _cloudSub = null;
    _localSub = null;
    await cloudRepo?.stop();
    await localRepo?.stop();
  }

  @override
  Future<void> refresh() async {
    final tasks = <Future<void>>[];
    if (mode != ConnectionMode.cloud && localRepo != null) {
      tasks.add(localRepo!.refresh());
    }
    if (mode != ConnectionMode.local && cloudRepo != null) {
      tasks.add(cloudRepo!.refresh());
    }
    if (tasks.isNotEmpty) {
      await Future.wait(tasks);
    }
  }

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    // Decide ONE target path before sending; never duplicate across both.
    final target = _activeRepo;
    if (target == null) {
      return CommandAck(
        commandId: 'none',
        action: action,
        source: 'none',
        sender: 'app',
        status: 'REJECTED',
        error: 'UNAUTHORIZED',
        result: 'No active connection path available.',
      );
    }
    return target.sendCommand(
      action,
      params: params,
      ttlMs: ttlMs,
      priority: priority,
    );
  }

  @override
  void acknowledgeAppAlert(String alertType) {
    cloudRepo?.acknowledgeAppAlert(alertType);
    localRepo?.acknowledgeAppAlert(alertType);
  }

  @override
  void clearAcknowledgedAppAlerts() {
    cloudRepo?.clearAcknowledgedAppAlerts();
    localRepo?.clearAcknowledgedAppAlerts();
  }

  void _emitMerged() {
    if (_controller.isClosed) return;
    final active = _activeRepo;
    if (active == null) {
      _current = const DeviceSnapshot(
        connectionStatus: ConnectionStatus(
          state: LivenessState.unconfigured,
          activePath: 'none',
          detail: 'No cloud login or paired local device.',
        ),
      );
      _controller.add(_current);
      return;
    }

    final base = identical(active, localRepo) ? _latestLocal : _latestCloud;
    final other = identical(active, localRepo) ? _latestCloud : _latestLocal;
    final mergedPending = <String, PendingCommand>{
      ...other.pendingCommands,
      ...base.pendingCommands,
    };
    final mergedAcks = <String, CommandAck>{
      ...other.acks,
      ...base.acks,
    };
    final combinedBytes =
        _latestCloud.downloadedBytes + _latestLocal.downloadedBytes;
    _current = base.copyWith(
      downloadedBytes: combinedBytes,
      pendingCommands: mergedPending,
      acks: mergedAcks,
    );
    _controller.add(_current);
  }

  @override
  void dispose() {
    _failoverTimer?.cancel();
    _failoverTimer = null;
    unawaited(_cloudSub?.cancel());
    unawaited(_localSub?.cancel());
    cloudRepo?.dispose();
    localRepo?.dispose();
    _controller.close();
  }
}
