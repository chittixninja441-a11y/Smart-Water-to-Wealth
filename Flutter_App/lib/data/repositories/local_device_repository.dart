import 'dart:async';

import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/utils/command_utils.dart';
import '../../core/utils/result.dart';
import '../../domain/models/alert_item.dart';
import '../../domain/models/command_ack.dart';
import '../../domain/models/connection_status.dart';
import '../../domain/models/desired_state.dart';
import '../../domain/models/device_command.dart';
import '../../domain/models/device_settings.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/diag_report.dart';
import '../../domain/models/display_state.dart';
import '../../domain/models/emergency_state.dart';
import '../../domain/models/heartbeat.dart';
import '../../domain/models/paired_device.dart';
import '../../domain/models/reported_state.dart';
import '../../domain/models/telemetry.dart';
import '../local/local_lan_client.dart';
import 'device_repository.dart';

/// Local LAN HTTP API implementation of [DeviceRepository].
class LocalDeviceRepository implements DeviceRepository {
  final LocalLanClient lanClient;
  final PairedDevice pairedDevice;
  final void Function(int bytes)? onBytesReceived;

  final _controller = StreamController<DeviceSnapshot>.broadcast();
  final _liveness = LivenessEvaluator();
  final Map<String, AlertItem> _deviceAlerts = {};
  final Map<String, AlertItem> _appAlerts = {};
  final Map<String, CommandAck> _acks = {};
  final List<TelemetrySample> _history = [];

  Timer? _pollTimer;
  DeviceSnapshot _snapshot = const DeviceSnapshot();
  DesiredState _desiredState = const DesiredState();
  bool _started = false;
  int _lifecycleGen = 0;
  bool _polling = false;
  bool _authFailed = false;
  bool _reconnecting = false;
  String? _lastError;
  int _sessionBytes = 0;

  LocalDeviceRepository({
    required this.lanClient,
    required this.pairedDevice,
    this.onBytesReceived,
  });

  @override
  Stream<DeviceSnapshot> get snapshots => _controller.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snapshot;

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    final gen = ++_lifecycleGen;
    _liveness.reset();
    _reconnecting = true;
    _authFailed = false;
    _emit();

    await refresh();
    if (!_started || gen != _lifecycleGen || _controller.isClosed) return;
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      AppConfig.localPollInterval,
      (_) {
        if (!_started || gen != _lifecycleGen || _controller.isClosed) return;
        unawaited(refresh());
      },
    );
  }

  @override
  Future<void> stop() async {
    _lifecycleGen++;
    _started = false;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  @override
  Future<void> refresh() async {
    if (_polling || !_started) return;
    final gen = _lifecycleGen;
    _polling = true;
    try {
      final res = await lanClient.getStatus(pairedDevice);
      if (!_started || gen != _lifecycleGen || _controller.isClosed) return;

      switch (res) {
        case Ok(:final value):
          _authFailed = false;
          _reconnecting = false;
          _lastError = null;
          _applyStatusPayload(value);
        case Err(:final failure):
          if (failure.code == 'STALE_POLL') {
            return;
          }
          if (failure.code == 'UNAUTHORIZED') {
            _authFailed = true;
          } else {
            _reconnecting = true;
          }
          _lastError = failure.message;
      }
      _emit();
    } finally {
      _polling = false;
    }
  }

  void _applyStatusPayload(Map<String, dynamic> map) {
    final now = DateTime.now();

    if (map['telemetry'] is Map) {
      final t = Telemetry.fromJson(
        asStringMap(map['telemetry']),
        receivedAt: now,
      );
      _snapshot = _snapshot.copyWith(telemetry: t);
      final sample = TelemetrySample.fromTelemetry(t);
      if (_history.isEmpty || _history.last.seq != sample.seq) {
        _history.add(sample);
        if (_history.length > AppConfig.maxHistoryPoints) {
          _history.removeRange(0, _history.length - AppConfig.maxHistoryPoints);
        }
      }
    }

    if (map['reportedState'] is Map) {
      _snapshot = _snapshot.copyWith(
        reportedState: ReportedState.fromJson(
          asStringMap(map['reportedState']),
        ),
      );
    }

    if (map['settings'] is Map) {
      _snapshot = _snapshot.copyWith(
        settings: DeviceSettings.fromJson(asStringMap(map['settings'])),
      );
    }

    if (map['display'] is Map) {
      _snapshot = _snapshot.copyWith(
        display: DisplayState.fromJson(asStringMap(map['display'])),
      );
    }

    if (map['diag'] is Map) {
      _snapshot = _snapshot.copyWith(
        diag: DiagReport.fromJson(asStringMap(map['diag'])),
      );
    }

    if (map['emergency'] is Map) {
      _snapshot = _snapshot.copyWith(
        emergency: EmergencyState.fromJson(asStringMap(map['emergency'])),
      );
    }

    if (map['heartbeat'] is Map) {
      final hb = Heartbeat.fromJson(asStringMap(map['heartbeat']));
      _snapshot = _snapshot.copyWith(heartbeat: hb);
      if (_liveness.recordHeartbeat(hb.seq, now)) {
        _appAlerts.remove('DEVICE_OFFLINE');
      }
    }

    if (map['alerts'] is List) {
      _deviceAlerts.clear();
      for (final raw in map['alerts'] as List) {
        if (raw is Map) {
          final alert = AlertItem.fromJson(asStringMap(raw));
          _deviceAlerts[alert.type] = alert;
        }
      }
    }

    if (map['alertLog'] is List) {
      final logs = <AlertItem>[];
      for (final raw in map['alertLog'] as List) {
        if (raw is Map) {
          logs.add(AlertItem.fromJson(asStringMap(raw)));
        }
      }
      logs.sort((a, b) => b.sinceMs.compareTo(a.sinceMs));
      _snapshot = _snapshot.copyWith(
        alertLog: logs.length > 50 ? logs.sublist(0, 50) : logs,
      );
    }

    if (_snapshot.meta == null) {
      _snapshot = _snapshot.copyWith(
        meta: DeviceMeta(
          deviceId: pairedDevice.deviceId,
          name: pairedDevice.name,
          fwVersion: pairedDevice.fwVersion,
        ),
      );
    }
  }

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    final commandId = generateCommandId();
    final effectiveTtl = action == ProtocolActions.emergencyStop
        ? AppConfig.emergencyCommandTtlMs
        : ttlMs;
    final command = DeviceCommand(
      commandId: commandId,
      deviceId: pairedDevice.deviceId,
      sender: pairedDevice.pairId,
      senderRole: 'local',
      source: 'local',
      action: action,
      params: params,
      ttlMs: effectiveTtl,
      priority: action == ProtocolActions.emergencyStop ? 10 : priority,
      createdAtEstimateMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );

    _recordDesiredState(command);
    if (!_controller.isClosed) _emit();

    final res = await lanClient.sendCommand(pairedDevice, command);
    switch (res) {
      case Ok(:final value):
        _acks[value.commandId] = value;
        _emit();
        if (_started && !_controller.isClosed) {
          unawaited(refresh());
        }
        return value;
      case Err(:final failure):
        final ack = CommandAck(
          commandId: commandId,
          action: action,
          source: 'local',
          sender: pairedDevice.pairId,
          status: 'REJECTED',
          error: failure.code == 'UNAUTHORIZED' ? 'UNAUTHORIZED' : 'BUSY',
          result: failure.message,
        );
        _acks[commandId] = ack;
        _lastError = failure.message;
        _emit();
        return ack;
    }
  }

  void _recordDesiredState(DeviceCommand command) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var s1 = _desiredState.stage1;
    var s3 = _desiredState.stage3;
    var s4 = _desiredState.stage4;
    var s5 = _desiredState.stage5;

    switch (command.action) {
      case ProtocolActions.stageSet:
        final stage = asInt(command.params['stage']);
        final hasOn = command.params.containsKey('on');
        final hasSpeed = command.params.containsKey('speed');
        if (stage == 1) {
          s1 = DesiredStage(
            on: hasOn ? asBool(command.params['on']) : s1.on,
            speed: hasSpeed
                ? asInt(command.params['speed']).clamp(0, 100)
                : (s1.speed ?? _snapshot.reportedState.stage1.speed),
          );
        } else if (stage == 3) {
          s3 = DesiredStage(on: hasOn ? asBool(command.params['on']) : s3.on);
        } else if (stage == 4) {
          s4 = DesiredStage(
            on: hasOn ? asBool(command.params['on']) : s4.on,
            speed: hasSpeed
                ? asInt(command.params['speed']).clamp(0, 100)
                : (s4.speed ?? _snapshot.reportedState.stage4.speed),
          );
        } else if (stage == 5) {
          s5 = DesiredStage(on: hasOn ? asBool(command.params['on']) : s5.on);
        }
      case ProtocolActions.setSpeed:
        final stage = asInt(command.params['stage']);
        final speed = asInt(command.params['speed']).clamp(0, 100);
        if (stage == 1) {
          s1 = DesiredStage(
            on: s1.on ?? _snapshot.reportedState.stage1.on,
            speed: speed,
          );
        } else if (stage == 4) {
          s4 = DesiredStage(
            on: s4.on ?? _snapshot.reportedState.stage4.on,
            speed: speed,
          );
        }
      case ProtocolActions.allOn:
        s1 = DesiredStage(
          on: true,
          speed: s1.speed ?? _snapshot.reportedState.stage1.speed,
        );
        s3 = const DesiredStage(on: true);
        s4 = DesiredStage(
          on: true,
          speed: s4.speed ?? _snapshot.reportedState.stage4.speed,
        );
        s5 = const DesiredStage(on: true);
      case ProtocolActions.allOff:
      case ProtocolActions.emergencyStop:
        s1 = DesiredStage(
          on: false,
          speed: s1.speed ?? _snapshot.reportedState.stage1.speed,
        );
        s3 = const DesiredStage(on: false);
        s4 = DesiredStage(
          on: false,
          speed: s4.speed ?? _snapshot.reportedState.stage4.speed,
        );
        s5 = const DesiredStage(on: false);
      default:
        return;
    }

    _desiredState = DesiredState(
      stage1: s1,
      stage3: s3,
      stage4: s4,
      stage5: s5,
      by: pairedDevice.pairId,
      atMs: nowMs,
      commandId: command.commandId,
    );
  }

  void addBytes(int delta) {
    _sessionBytes += delta;
    onBytesReceived?.call(delta);
  }

  @override
  void acknowledgeAppAlert(String alertType) {
    final existing = _appAlerts[alertType];
    if (existing != null) {
      _appAlerts[alertType] = existing.copyWith(acknowledged: true);
      _emit();
    }
  }

  @override
  void clearAcknowledgedAppAlerts() {
    _appAlerts.removeWhere((_, a) => a.acknowledged);
    _emit();
  }

  void _emit() {
    if (_controller.isClosed) return;
    final status = _liveness.evaluate(
      now: DateTime.now(),
      isLocalPath: true,
      telemetryIntervalMs: _snapshot.settings.telemetryIntervalMs,
      authFailed: _authFailed,
      reconnecting: _reconnecting,
      detail: _lastError ?? 'LAN ${pairedDevice.ip}',
    );
    if (status.state == LivenessState.deviceOffline &&
        !_appAlerts.containsKey('DEVICE_OFFLINE')) {
      _appAlerts['DEVICE_OFFLINE'] = AlertItem(
        type: 'DEVICE_OFFLINE',
        active: true,
        level: 'CRITICAL',
        message: 'No heartbeat update from local ESP32 (${pairedDevice.ip}).',
        sinceMs: DateTime.now().millisecondsSinceEpoch,
        isAppSide: true,
      );
    }

    final merged = <AlertItem>[..._appAlerts.values, ..._deviceAlerts.values]
      ..sort((a, b) => b.sinceMs.compareTo(a.sinceMs));

    _snapshot = _snapshot.copyWith(
      desiredState: _desiredState,
      history: List.unmodifiable(_history),
      activeAlerts: merged,
      acks: Map.unmodifiable(_acks),
      connectionStatus: status,
      downloadedBytes: _sessionBytes,
      lastError: _lastError,
      clearError: _lastError == null,
    );
    _controller.add(_snapshot);
  }

  @override
  void dispose() {
    unawaited(stop());
    _controller.close();
  }
}
