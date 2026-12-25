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
import '../../domain/models/display_state.dart';
import '../../domain/models/emergency_state.dart';
import '../../domain/models/heartbeat.dart';
import '../../domain/models/reported_state.dart';
import '../../domain/models/telemetry.dart';
import '../firebase/firebase_auth_client.dart';
import '../firebase/rtdb_client.dart';
import '../firebase/sse_parser.dart';
import 'device_repository.dart';
import 'pending_command_tracker.dart';

/// Firebase RTDB REST + SSE implementation of [DeviceRepository].
class CloudDeviceRepository implements DeviceRepository {
  final FirebaseConfig config;
  final FirebaseAuthClient authClient;
  final RtdbClient rtdbClient;
  final void Function(int bytes)? onBytesReceived;

  final _controller = StreamController<DeviceSnapshot>.broadcast();
  final _liveness = LivenessEvaluator();
  final List<SseSubscription> _subs = [];
  final Map<String, AlertItem> _deviceAlerts = {};
  final Map<String, AlertItem> _appAlerts = {};
  final Map<String, CommandAck> _acks = {};
  final List<TelemetrySample> _history = [];

  late final PendingCommandTracker _pendingTracker;
  Timer? _livenessTimer;
  DeviceSnapshot _snapshot = const DeviceSnapshot();
  bool _started = false;
  bool _reconnecting = false;
  bool _authFailed = false;
  String? _streamError;
  final Map<String, bool> _streamReconnecting = {};
  final Map<String, String?> _streamErrors = {};
  int _sessionBytes = 0;
  int _lastOfflineAlertKey = 0;

  CloudDeviceRepository({
    required this.config,
    required this.authClient,
    required this.rtdbClient,
    this.onBytesReceived,
  }) {
    _pendingTracker = PendingCommandTracker(
      onTimeout: (alert) {
        _appAlerts[alert.type] = alert;
        _emit();
      },
      onChanged: _emit,
    );
  }

  String get _base => 'devices/${config.deviceId.trim()}';

  @override
  Stream<DeviceSnapshot> get snapshots => _controller.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snapshot;

  @override
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _liveness.reset();
    _reconnecting = true;
    _authFailed = false;
    _emit();

    _startStreams();

    _livenessTimer?.cancel();
    _livenessTimer = Timer.periodic(
      const Duration(seconds: AppConfig.livenessTickIntervalS),
      (_) => _emit(),
    );
  }

  @override
  Future<void> stop() async {
    _started = false;
    _livenessTimer?.cancel();
    _livenessTimer = null;
    for (final sub in _subs) {
      sub.cancel();
    }
    _subs.clear();
    _pendingTracker.cancelAll();
  }

  @override
  Future<void> refresh() async {
    if (!_started) {
      await start();
      return;
    }
    await _fetchOneShotSeed();
  }

  Future<String?> _getToken({bool forceRefresh = false}) async {
    final res = await authClient.ensureValidSession(
      config,
      forceRefresh: forceRefresh,
    );
    switch (res) {
      case Ok():
        _authFailed = false;
        return res.value.idToken;
      case Err(:final failure):
        _authFailed =
            failure.code == 'SIGNED_OUT' ||
            failure.statusCode == 400 ||
            failure.statusCode == 401 ||
            failure.statusCode == 403 ||
            failure.code.contains('TOKEN');
        _streamError = failure.message;
        _emit();
        return null;
    }
  }

  Future<void> _fetchOneShotSeed() async {
    final token = await _getToken();
    if (token == null) return;

    final results = await Future.wait([
      rtdbClient.getJson(config: config, path: '$_base/meta', idToken: token),
      rtdbClient.getJson(
        config: config,
        path: '$_base/telemetry/history',
        idToken: token,
      ),
      rtdbClient.getJson(
        config: config,
        path: '$_base/alerts/log',
        idToken: token,
      ),
      rtdbClient.getJson(
        config: config,
        path: '$_base/desiredState',
        idToken: token,
      ),
    ]);

    if (!_started) return;

    // Meta
    if (results[0] case Ok(:final value) when value is Map) {
      _snapshot = _snapshot.copyWith(
        meta: DeviceMeta.fromJson(asStringMap(value)),
      );
    }

    // Telemetry history seed (sorted by seq, capped to 300)
    if (results[1] case Ok(:final value) when value is Map) {
      final samples = <TelemetrySample>[];
      for (final entry in value.values) {
        if (entry is Map) {
          final t = Telemetry.fromJson(asStringMap(entry));
          samples.add(TelemetrySample.fromTelemetry(t));
        }
      }
      samples.sort((a, b) => a.seq.compareTo(b.seq));
      _history
        ..clear()
        ..addAll(
          samples.length > AppConfig.maxHistoryPoints
              ? samples.sublist(samples.length - AppConfig.maxHistoryPoints)
              : samples,
        );
    }

    // Alert log seed
    if (results[2] case Ok(:final value) when value is Map) {
      final logs = <AlertItem>[];
      for (final entry in value.values) {
        if (entry is Map) {
          logs.add(AlertItem.fromJson(asStringMap(entry)));
        }
      }
      logs.sort((a, b) => b.sinceMs.compareTo(a.sinceMs));
      _snapshot = _snapshot.copyWith(alertLog: logs);
    }

    // Desired state informational seed
    if (results[3] case Ok(:final value) when value is Map) {
      _snapshot = _snapshot.copyWith(
        desiredState: DesiredState.fromJson(asStringMap(value)),
      );
    }

    _emit();
  }

  void _startStreams() {
    for (final sub in _subs) {
      sub.cancel();
    }
    _subs.clear();
    _streamReconnecting.clear();
    _streamErrors.clear();

    // Single SSE stream on /devices/{deviceId} cuts Firebase Spark concurrent
    // connections from 8 per app down to 1 and seeds every node in the initial
    // root `put` (no separate startup GETs needed).
    _subs.add(
      rtdbClient.subscribe(
        config: config,
        path: _base,
        getToken: _getToken,
        onEvent: _onDeviceRootEvent,
        onConnectionState: (reconnecting, error) {
          _streamReconnecting['root'] = reconnecting;
          if (error == null) {
            _streamErrors.remove('root');
          } else {
            _streamErrors['root'] = error;
          }
          _reconnecting = _streamReconnecting.values.any((v) => v);
          _streamError = _streamErrors['root'];
          _emit();
        },
      ),
    );
  }

  void _onDeviceRootEvent(SseEvent ev) {
    if (!ev.isPut && !ev.isPatch) return;
    final path = ev.path;
    if (path == null || path.isEmpty) return;

    if (path == '/') {
      if (ev.data is Map) {
        final root = asStringMap(ev.data);
        if (ev.isPut) {
          _applyRootMap(root, clearMissing: true);
        } else {
          _applyRootMap(root, clearMissing: false);
        }
        _emit();
      } else if (ev.isPut && ev.data == null) {
        _deviceAlerts.clear();
        _emit();
      }
      return;
    }

    if (path == '/meta' && ev.data is Map) {
      _snapshot = _snapshot.copyWith(
        meta: DeviceMeta.fromJson(asStringMap(ev.data)),
      );
      _emit();
    } else if (path == '/telemetry' && ev.data is Map) {
      _applyTelemetryMap(asStringMap(ev.data), replaceHistory: ev.isPut);
      _emit();
    } else if (path == '/telemetry/latest' && ev.data is Map) {
      _recordTelemetry(Telemetry.fromJson(asStringMap(ev.data)));
      _emit();
    } else if (path == '/heartbeat' && ev.data is Map) {
      _applyHeartbeatMap(asStringMap(ev.data));
      _emit();
    } else if (path == '/reportedState' && ev.data is Map) {
      _snapshot = _snapshot.copyWith(
        reportedState: ReportedState.fromJson(asStringMap(ev.data)),
      );
      _emit();
    } else if (path == '/desiredState' && ev.data is Map) {
      _snapshot = _snapshot.copyWith(
        desiredState: DesiredState.fromJson(asStringMap(ev.data)),
      );
      _emit();
    } else if (path == '/settings' && ev.data is Map) {
      _snapshot = _snapshot.copyWith(
        settings: DeviceSettings.fromJson(asStringMap(ev.data)),
      );
      _emit();
    } else if (path == '/display' && ev.data is Map) {
      _snapshot = _snapshot.copyWith(
        display: DisplayState.fromJson(asStringMap(ev.data)),
      );
      _emit();
    } else if (path == '/emergency' && ev.data is Map) {
      _snapshot = _snapshot.copyWith(
        emergency: EmergencyState.fromJson(asStringMap(ev.data)),
      );
      _emit();
    } else if (path == '/alerts' && ev.data is Map) {
      final alerts = asStringMap(ev.data);
      if (alerts['active'] is Map) {
        _applyActiveAlertsMap(asStringMap(alerts['active']), clearFirst: true);
      } else if (ev.isPut) {
        _deviceAlerts.clear();
      }
      if (alerts['log'] is Map) {
        _applyAlertLogMap(asStringMap(alerts['log']));
      }
      _emit();
    } else if (path == '/alerts/active') {
      _onAlertsEvent(
        SseEvent(
          event: ev.event,
          rawData: ev.rawData,
          path: '/',
          data: ev.data,
        ),
      );
    } else if (path.startsWith('/alerts/active/')) {
      final subPath = path.substring('/alerts/active'.length);
      _onAlertsEvent(
        SseEvent(
          event: ev.event,
          rawData: ev.rawData,
          path: subPath,
          data: ev.data,
        ),
      );
    } else if (path == '/alerts/log' && ev.data is Map) {
      _applyAlertLogMap(asStringMap(ev.data));
      _emit();
    } else if (path.startsWith('/alerts/log/') && ev.data is Map) {
      final merged = <AlertItem>[
        AlertItem.fromJson(asStringMap(ev.data)),
        ..._snapshot.alertLog,
      ]..sort((a, b) => b.sinceMs.compareTo(a.sinceMs));
      _snapshot = _snapshot.copyWith(
        alertLog: merged.length > 50 ? merged.sublist(0, 50) : merged,
      );
      _emit();
    } else if (path == '/acknowledgements') {
      _onAckEvent(
        SseEvent(
          event: ev.event,
          rawData: ev.rawData,
          path: '/',
          data: ev.data,
        ),
      );
    } else if (path.startsWith('/acknowledgements/')) {
      final subPath = path.substring('/acknowledgements'.length);
      _onAckEvent(
        SseEvent(
          event: ev.event,
          rawData: ev.rawData,
          path: subPath,
          data: ev.data,
        ),
      );
    }
    // Note: /telemetry/history/* incremental writes are ignored because
    // /telemetry/latest already appends every new sample to _history.
  }

  void _applyRootMap(Map<String, dynamic> root, {required bool clearMissing}) {
    if (clearMissing) {
      _deviceAlerts.clear();
    }
    if (root['meta'] is Map) {
      _snapshot = _snapshot.copyWith(
        meta: DeviceMeta.fromJson(asStringMap(root['meta'])),
      );
    }
    if (root['telemetry'] is Map) {
      _applyTelemetryMap(
        asStringMap(root['telemetry']),
        replaceHistory: clearMissing,
      );
    }
    if (root['heartbeat'] is Map) {
      _applyHeartbeatMap(asStringMap(root['heartbeat']));
    }
    if (root['reportedState'] is Map) {
      _snapshot = _snapshot.copyWith(
        reportedState: ReportedState.fromJson(
          asStringMap(root['reportedState']),
        ),
      );
    }
    if (root['desiredState'] is Map) {
      _snapshot = _snapshot.copyWith(
        desiredState: DesiredState.fromJson(asStringMap(root['desiredState'])),
      );
    }
    if (root['settings'] is Map) {
      _snapshot = _snapshot.copyWith(
        settings: DeviceSettings.fromJson(asStringMap(root['settings'])),
      );
    }
    if (root['display'] is Map) {
      _snapshot = _snapshot.copyWith(
        display: DisplayState.fromJson(asStringMap(root['display'])),
      );
    }
    if (root['emergency'] is Map) {
      _snapshot = _snapshot.copyWith(
        emergency: EmergencyState.fromJson(asStringMap(root['emergency'])),
      );
    }
    if (root['alerts'] is Map) {
      final alerts = asStringMap(root['alerts']);
      if (alerts['active'] is Map) {
        _applyActiveAlertsMap(
          asStringMap(alerts['active']),
          clearFirst: clearMissing,
        );
      }
      if (alerts['log'] is Map) {
        _applyAlertLogMap(asStringMap(alerts['log']));
      }
    }
    if (root['acknowledgements'] is Map) {
      _applyAcksMap(asStringMap(root['acknowledgements']));
    }
  }

  void _applyTelemetryMap(
    Map<String, dynamic> telMap, {
    required bool replaceHistory,
  }) {
    if (replaceHistory && telMap['history'] is Map) {
      final samples = <TelemetrySample>[];
      for (final entry in (telMap['history'] as Map).values) {
        if (entry is Map) {
          samples.add(
            TelemetrySample.fromTelemetry(
              Telemetry.fromJson(asStringMap(entry)),
            ),
          );
        }
      }
      samples.sort((a, b) => a.seq.compareTo(b.seq));
      _history
        ..clear()
        ..addAll(
          samples.length > AppConfig.maxHistoryPoints
              ? samples.sublist(samples.length - AppConfig.maxHistoryPoints)
              : samples,
        );
    }
    if (telMap['latest'] is Map) {
      _recordTelemetry(Telemetry.fromJson(asStringMap(telMap['latest'])));
    }
  }

  void _applyHeartbeatMap(Map<String, dynamic> map) {
    final hb = Heartbeat.fromJson(map);
    _snapshot = _snapshot.copyWith(heartbeat: hb);
    final changed = _liveness.recordHeartbeat(hb.seq, DateTime.now());
    if (changed) {
      _appAlerts.remove('DEVICE_OFFLINE');
      _lastOfflineAlertKey = 0;
    }
  }

  void _applyActiveAlertsMap(
    Map<String, dynamic> map, {
    required bool clearFirst,
  }) {
    if (clearFirst) _deviceAlerts.clear();
    for (final entry in map.entries) {
      if (entry.value is Map) {
        _deviceAlerts[entry.key] = AlertItem.fromJson(
          asStringMap(entry.value),
          fallbackType: entry.key,
        );
      }
    }
  }

  void _applyAlertLogMap(Map<String, dynamic> map) {
    final logs = <AlertItem>[];
    for (final entry in map.values) {
      if (entry is Map) {
        logs.add(AlertItem.fromJson(asStringMap(entry)));
      }
    }
    logs.sort((a, b) => b.sinceMs.compareTo(a.sinceMs));
    _snapshot = _snapshot.copyWith(
      alertLog: logs.length > 50 ? logs.sublist(0, 50) : logs,
    );
  }

  void _applyAcksMap(Map<String, dynamic> map) {
    for (final entry in map.entries) {
      if (entry.value is Map) {
        final ack = CommandAck.fromJson(
          asStringMap(entry.value),
          fallbackCommandId: entry.key,
        );
        _acks[ack.commandId] = ack;
        _pendingTracker.resolve(ack);
      }
    }
  }

  void _recordTelemetry(Telemetry t) {
    _snapshot = _snapshot.copyWith(telemetry: t);
    final sample = TelemetrySample.fromTelemetry(t);
    if (_history.isEmpty || _history.last.seq != sample.seq) {
      _history.add(sample);
      if (_history.length > AppConfig.maxHistoryPoints) {
        _history.removeRange(0, _history.length - AppConfig.maxHistoryPoints);
      }
    }
  }

  void _onAlertsEvent(SseEvent ev) {
    if (!ev.isPut && !ev.isPatch) return;
    if (ev.path == '/') {
      _deviceAlerts.clear();
      if (ev.data is Map) {
        _applyActiveAlertsMap(asStringMap(ev.data), clearFirst: false);
      }
    } else if (ev.path != null) {
      final key = ev.path!.replaceFirst('/', '').split('/').first;
      if (key.isNotEmpty) {
        if (ev.data == null) {
          _deviceAlerts.remove(key);
        } else if (ev.data is Map) {
          _deviceAlerts[key] = AlertItem.fromJson(
            asStringMap(ev.data),
            fallbackType: key,
          );
        }
      }
    }
    _emit();
  }

  void _onAckEvent(SseEvent ev) {
    if (!ev.isPut && !ev.isPatch) return;
    if (ev.path == '/') {
      if (ev.data is Map) {
        _applyAcksMap(asStringMap(ev.data));
      }
    } else if (ev.path != null && ev.data is Map) {
      final key = ev.path!.replaceFirst('/', '').split('/').first;
      final ack = CommandAck.fromJson(
        asStringMap(ev.data),
        fallbackCommandId: key,
      );
      _acks[ack.commandId] = ack;
      _pendingTracker.resolve(ack);
    }
    _emit();
  }

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    final session = authClient.currentSession;
    final token = await _getToken();
    if (token == null || session == null) {
      return CommandAck(
        commandId: generateCommandId(),
        action: action,
        source: 'cloud',
        sender: '',
        status: 'REJECTED',
        error: 'UNAUTHORIZED',
      );
    }

    final commandId = generateCommandId();
    final effectivePriority = action == ProtocolActions.emergencyStop
        ? 10
        : priority;
    final effectiveTtl = action == ProtocolActions.emergencyStop
        ? AppConfig.emergencyCommandTtlMs
        : ttlMs;

    final command = DeviceCommand(
      commandId: commandId,
      deviceId: config.deviceId.trim(),
      sender: session.uid,
      senderRole: session.role.wireValue,
      source: 'cloud',
      action: action,
      params: params,
      ttlMs: effectiveTtl,
      priority: effectivePriority,
      createdAtEstimateMs: DateTime.now().toUtc().millisecondsSinceEpoch,
    );

    final stage = params['stage'] is int ? params['stage'] as int : null;
    final ackFuture = _pendingTracker.track(
      PendingCommand(
        commandId: commandId,
        action: action,
        stage: stage,
        source: 'cloud',
        sentAt: DateTime.now(),
        ttlMs: effectiveTtl,
      ),
    );

    final putRes = await rtdbClient.putJson(
      config: config,
      path: '$_base/commands/$commandId',
      idToken: token,
      body: command.toCloudJson(),
    );

    if (putRes case Err(:final failure)) {
      final rej = CommandAck(
        commandId: commandId,
        action: action,
        source: 'cloud',
        sender: session.uid,
        status: 'REJECTED',
        error: failure.statusCode == 401 || failure.statusCode == 403
            ? 'UNAUTHORIZED'
            : 'INVALID_COMMAND',
        result: failure.message,
      );
      _acks[commandId] = rej;
      _pendingTracker.resolve(rej);
      _emit();
      return rej;
    }

    // Informational desiredState PATCH (device NEVER reconciles to it).
    unawaited(_patchDesiredState(token, session.uid, command));

    return ackFuture;
  }

  Future<void> _patchDesiredState(
    String token,
    String uid,
    DeviceCommand command,
  ) async {
    final patch = <String, dynamic>{
      'by': uid,
      'at': const {'.sv': 'timestamp'},
      'commandId': command.commandId,
    };

    switch (command.action) {
      case ProtocolActions.stageSet:
        final stage = asInt(command.params['stage']);
        if (stage == 1 || stage == 3 || stage == 4 || stage == 5) {
          final isMotor = stage == 1 || stage == 4;
          final currentSpeed = stage == 1
              ? _snapshot.reportedState.stage1.speed
              : _snapshot.reportedState.stage4.speed;
          patch['stage$stage'] = {
            if (command.params.containsKey('on'))
              'on': asBool(command.params['on']),
            if (isMotor)
              'speed': command.params.containsKey('speed')
                  ? asInt(command.params['speed'])
                  : currentSpeed,
          };
        }
      case ProtocolActions.setSpeed:
        final stage = asInt(command.params['stage']);
        if (stage == 1 || stage == 4) {
          patch['stage$stage'] = {
            'on': _snapshot.reportedState.isStageOn(stage),
            'speed': asInt(command.params['speed']),
          };
        }
      case ProtocolActions.allOn:
        patch['stage1'] = {
          'on': true,
          'speed': _snapshot.reportedState.stage1.speed,
        };
        patch['stage3'] = {'on': true};
        patch['stage4'] = {
          'on': true,
          'speed': _snapshot.reportedState.stage4.speed,
        };
        patch['stage5'] = {'on': true};
      case ProtocolActions.allOff:
      case ProtocolActions.emergencyStop:
        patch['stage1'] = {
          'on': false,
          'speed': _snapshot.reportedState.stage1.speed,
        };
        patch['stage3'] = {'on': false};
        patch['stage4'] = {
          'on': false,
          'speed': _snapshot.reportedState.stage4.speed,
        };
        patch['stage5'] = {'on': false};
      default:
        return;
    }

    await rtdbClient.patchJson(
      config: config,
      path: '$_base/desiredState',
      idToken: token,
      body: patch,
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
      isLocalPath: false,
      telemetryIntervalMs: _snapshot.settings.telemetryIntervalMs,
      authFailed: _authFailed,
      reconnecting: _reconnecting,
      detail: _streamError,
    );

    if (status.state == LivenessState.deviceOffline &&
        _lastOfflineAlertKey != (_liveness.lastSeq ?? -1)) {
      _lastOfflineAlertKey = _liveness.lastSeq ?? -1;
      _appAlerts['DEVICE_OFFLINE'] = AlertItem(
        type: 'DEVICE_OFFLINE',
        active: true,
        level: 'CRITICAL',
        message: 'No heartbeat update received from ${config.deviceId}.',
        sinceMs: DateTime.now().millisecondsSinceEpoch,
        isAppSide: true,
      );
    }

    final mergedAlerts = <AlertItem>[
      ..._appAlerts.values,
      ..._deviceAlerts.values,
    ]..sort((a, b) => b.sinceMs.compareTo(a.sinceMs));

    _snapshot = _snapshot.copyWith(
      history: List.unmodifiable(_history),
      activeAlerts: mergedAlerts,
      acks: Map.unmodifiable(_acks),
      pendingCommands: _pendingTracker.pending,
      connectionStatus: status,
      downloadedBytes: _sessionBytes,
      lastError: _streamError,
      clearError: _streamError == null,
    );
    _controller.add(_snapshot);
  }

  @override
  void dispose() {
    unawaited(stop());
    _controller.close();
  }
}
