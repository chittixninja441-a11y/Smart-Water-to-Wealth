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
  final Map<String, dynamic> _rawRoot = {};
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
      applyRtdbSseEvent(
        _rawRoot,
        isPut: true,
        path: '/meta',
        data: value,
      );
      _snapshot = _snapshot.copyWith(
        meta: DeviceMeta.fromJson(_readChildMap(_rawRoot, 'meta')),
      );
    }

    // Telemetry history seed (sorted by seq, capped to 300)
    if (results[1] case Ok(:final value) when value is Map) {
      applyRtdbSseEvent(
        _rawRoot,
        isPut: true,
        path: '/telemetry/history',
        data: value,
      );
      _rebuildHistoryFromRaw();
    }

    // Alert log seed
    if (results[2] case Ok(:final value) when value is Map) {
      applyRtdbSseEvent(
        _rawRoot,
        isPut: true,
        path: '/alerts/log',
        data: value,
      );
      _rebuildAlertLogFromRaw();
    }

    // Desired state informational seed
    if (results[3] case Ok(:final value) when value is Map) {
      applyRtdbSseEvent(
        _rawRoot,
        isPut: true,
        path: '/desiredState',
        data: value,
      );
      _snapshot = _snapshot.copyWith(
        desiredState: DesiredState.fromJson(
          _readChildMap(_rawRoot, 'desiredState'),
        ),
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

    final segments = _splitRtdbPath(path);
    final affectedKeys = _affectedTopLevelKeys(segments, ev.data, ev.isPatch);
    final touchesHistory =
        (segments.isEmpty && ev.isPut) ||
        (segments.length == 1 && segments.first == 'telemetry' && ev.isPut) ||
        (segments.length >= 2 &&
            segments[0] == 'telemetry' &&
            segments[1] == 'history') ||
        (segments.length == 1 &&
            segments.first == 'telemetry' &&
            ev.data is Map &&
            (ev.data as Map).containsKey('history'));
    final isLatestTelemetryEvent =
        _pathTouchesLatestTelemetry(segments, ev.data, ev.isPatch);
    final isHeartbeatEvent = affectedKeys.contains('heartbeat');

    applyRtdbSseEvent(
      _rawRoot,
      isPut: ev.isPut,
      path: path,
      data: ev.data,
    );

    final rebuildAll = segments.isEmpty && ev.isPut;
    if (rebuildAll || affectedKeys.contains('meta')) {
      final metaMap = _readChildMap(_rawRoot, 'meta');
      if (metaMap.isNotEmpty) {
        _snapshot = _snapshot.copyWith(meta: DeviceMeta.fromJson(metaMap));
      }
    }
    if (rebuildAll || affectedKeys.contains('telemetry') || touchesHistory) {
      if (touchesHistory) {
        _rebuildHistoryFromRaw();
      }
      if (isLatestTelemetryEvent) {
        final latestMap = _readNestedMap(_rawRoot, const ['telemetry', 'latest']);
        if (latestMap.isNotEmpty) {
          _recordTelemetry(Telemetry.fromJson(latestMap));
        }
      }
    }
    if (rebuildAll || isHeartbeatEvent) {
      final hbMap = _readChildMap(_rawRoot, 'heartbeat');
      if (hbMap.isNotEmpty) {
        _applyHeartbeatMap(hbMap);
      }
    }
    if (rebuildAll || affectedKeys.contains('reportedState')) {
      _snapshot = _snapshot.copyWith(
        reportedState: ReportedState.fromJson(
          _readChildMap(_rawRoot, 'reportedState'),
        ),
      );
    }
    if (rebuildAll || affectedKeys.contains('desiredState')) {
      _snapshot = _snapshot.copyWith(
        desiredState: DesiredState.fromJson(
          _readChildMap(_rawRoot, 'desiredState'),
        ),
      );
    }
    if (rebuildAll || affectedKeys.contains('settings')) {
      _snapshot = _snapshot.copyWith(
        settings: DeviceSettings.fromJson(_readChildMap(_rawRoot, 'settings')),
      );
    }
    if (rebuildAll || affectedKeys.contains('display')) {
      _snapshot = _snapshot.copyWith(
        display: DisplayState.fromJson(_readChildMap(_rawRoot, 'display')),
      );
    }
    if (rebuildAll || affectedKeys.contains('diag')) {
      final diagMap = _readChildMap(_rawRoot, 'diag');
      if (diagMap.isNotEmpty) {
        _snapshot = _snapshot.copyWith(diag: DiagReport.fromJson(diagMap));
      }
    }
    if (rebuildAll || affectedKeys.contains('emergency')) {
      _snapshot = _snapshot.copyWith(
        emergency: EmergencyState.fromJson(
          _readChildMap(_rawRoot, 'emergency'),
        ),
      );
    }
    if (rebuildAll || affectedKeys.contains('alerts')) {
      _rebuildActiveAlertsFromRaw();
      _rebuildAlertLogFromRaw();
    }
    if (rebuildAll || affectedKeys.contains('acknowledgements')) {
      _rebuildAcksFromRaw();
    }

    _emit();
  }

  void _rebuildHistoryFromRaw() {
    final histMap = _readNestedMap(_rawRoot, const ['telemetry', 'history']);
    final samples = <TelemetrySample>[];
    for (final entry in histMap.values) {
      if (entry is Map) {
        samples.add(
          TelemetrySample.fromTelemetry(Telemetry.fromJson(asStringMap(entry))),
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

  void _rebuildActiveAlertsFromRaw() {
    final activeMap = _readNestedMap(_rawRoot, const ['alerts', 'active']);
    _deviceAlerts.clear();
    for (final entry in activeMap.entries) {
      if (entry.value is Map) {
        _deviceAlerts[entry.key] = AlertItem.fromJson(
          asStringMap(entry.value),
          fallbackType: entry.key,
        );
      }
    }
  }

  void _rebuildAlertLogFromRaw() {
    final logMap = _readNestedMap(_rawRoot, const ['alerts', 'log']);
    final logs = <AlertItem>[];
    for (final entry in logMap.values) {
      if (entry is Map) {
        logs.add(AlertItem.fromJson(asStringMap(entry)));
      }
    }
    logs.sort((a, b) => b.sinceMs.compareTo(a.sinceMs));
    _snapshot = _snapshot.copyWith(
      alertLog: logs.length > 50 ? logs.sublist(0, 50) : logs,
    );
  }

  void _rebuildAcksFromRaw() {
    final acksMap = _readChildMap(_rawRoot, 'acknowledgements');
    // Keep local synthetic rejected acks only if they're not in RTDB; remove
    // any ack key removed from RTDB on PUT/null delete.
    final next = <String, CommandAck>{};
    for (final entry in acksMap.entries) {
      if (entry.value is Map) {
        final ack = CommandAck.fromJson(
          asStringMap(entry.value),
          fallbackCommandId: entry.key,
        );
        next[ack.commandId] = ack;
        _pendingTracker.resolve(ack);
      }
    }
    _acks
      ..clear()
      ..addAll(next);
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

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    final token = await _getToken();
    final session = authClient.currentSession;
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

    var activeToken = token;
    var putRes = await rtdbClient.putJson(
      config: config,
      path: '$_base/commands/$commandId',
      idToken: activeToken,
      body: command.toCloudJson(),
    );
    if (putRes case Err(:final failure) when failure.statusCode == 401) {
      final refreshed = await _getToken(forceRefresh: true);
      if (refreshed != null && refreshed.isNotEmpty) {
        activeToken = refreshed;
        putRes = await rtdbClient.putJson(
          config: config,
          path: '$_base/commands/$commandId',
          idToken: activeToken,
          body: command.toCloudJson(),
        );
      }
    }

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
    unawaited(_patchDesiredState(activeToken, session.uid, command));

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
            'on': command.params.containsKey('on')
                ? asBool(command.params['on'])
                : _snapshot.reportedState.isStageOn(stage),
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

/// Applies Firebase RTDB REST SSE `put` / `patch` semantics to [root].
///
/// - `PUT`: replaces the value at [path] completely (`null` deletes it).
/// - `PATCH`: merges each entry of [data] into [path] (supporting slash-delimited
///   nested paths and `null` deletion) while preserving omitted siblings.
void applyRtdbSseEvent(
  Map<String, dynamic> root, {
  required bool isPut,
  required String path,
  required dynamic data,
}) {
  final baseSegments = _splitRtdbPath(path);
  if (isPut) {
    if (baseSegments.isEmpty) {
      root.clear();
      if (data is Map) {
        final cloned = _cloneRtdbValue(data);
        if (cloned is Map<String, dynamic>) {
          root.addAll(cloned);
        }
      }
      return;
    }
    if (data == null) {
      _deleteAtPath(root, baseSegments);
    } else {
      _setAtPath(root, baseSegments, _cloneRtdbValue(data));
    }
    return;
  }

  // PATCH semantics
  if (data is! Map) return;
  for (final entry in data.entries) {
    final keyPath = _splitRtdbPath(entry.key.toString());
    if (keyPath.isEmpty) continue;
    final fullPath = [...baseSegments, ...keyPath];
    if (entry.value == null) {
      _deleteAtPath(root, fullPath);
    } else {
      _setAtPath(root, fullPath, _cloneRtdbValue(entry.value));
    }
  }
}

List<String> _splitRtdbPath(String path) {
  return path
      .split('/')
      .where((segment) => segment.isNotEmpty)
      .toList(growable: false);
}

dynamic _cloneRtdbValue(dynamic value) {
  if (value is Map) {
    final out = <String, dynamic>{};
    for (final entry in value.entries) {
      final clonedChild = _cloneRtdbValue(entry.value);
      if (clonedChild != null) {
        out[entry.key.toString()] = clonedChild;
      }
    }
    return out.isEmpty ? null : out;
  }
  if (value is List) {
    return value.map(_cloneRtdbValue).toList(growable: false);
  }
  return value;
}

void _setAtPath(Map<String, dynamic> root, List<String> segments, dynamic val) {
  if (segments.isEmpty) return;
  if (val == null) {
    _deleteAtPath(root, segments);
    return;
  }
  Map<String, dynamic> cursor = root;
  for (var i = 0; i < segments.length - 1; i++) {
    final key = segments[i];
    final existing = cursor[key];
    if (existing is Map<String, dynamic>) {
      cursor = existing;
    } else {
      final child = <String, dynamic>{};
      cursor[key] = child;
      cursor = child;
    }
  }
  cursor[segments.last] = val;
}

void _deleteAtPath(Map<String, dynamic> root, List<String> segments) {
  if (segments.isEmpty) return;
  final parents = <(Map<String, dynamic> map, String key)>[];
  Map<String, dynamic> cursor = root;
  for (var i = 0; i < segments.length - 1; i++) {
    final key = segments[i];
    final next = cursor[key];
    if (next is! Map<String, dynamic>) {
      return;
    }
    parents.add((cursor, key));
    cursor = next;
  }
  cursor.remove(segments.last);
  // Remove empty ancestor maps just like Firebase RTDB.
  for (var i = parents.length - 1; i >= 0; i--) {
    final (parent, key) = parents[i];
    final child = parent[key];
    if (child is Map && child.isEmpty) {
      parent.remove(key);
    } else {
      break;
    }
  }
}

Set<String> _affectedTopLevelKeys(
  List<String> segments,
  dynamic data,
  bool isPatch,
) {
  if (segments.isNotEmpty) {
    return {segments.first};
  }
  if (isPatch && data is Map) {
    final keys = <String>{};
    for (final k in data.keys) {
      final parts = _splitRtdbPath(k.toString());
      if (parts.isNotEmpty) keys.add(parts.first);
    }
    return keys;
  }
  return const {
    'meta',
    'telemetry',
    'heartbeat',
    'reportedState',
    'desiredState',
    'settings',
    'display',
    'emergency',
    'alerts',
    'acknowledgements',
  };
}

bool _pathTouchesLatestTelemetry(
  List<String> segments,
  dynamic data,
  bool isPatch,
) {
  if (segments.isEmpty) {
    if (data is! Map) return false;
    if (!isPatch) return data['telemetry'] is Map && (data['telemetry'] as Map)['latest'] is Map;
    for (final k in data.keys) {
      final parts = _splitRtdbPath(k.toString());
      if (parts.isNotEmpty && parts.first == 'telemetry') {
        if (parts.length == 1 && data[k] is Map && (data[k] as Map)['latest'] is Map) {
          return true;
        }
        if (parts.length >= 2 && parts[1] == 'latest') return true;
      }
    }
    return false;
  }
  if (segments.first != 'telemetry') return false;
  if (segments.length == 1) {
    if (data is! Map) return false;
    if (!isPatch) return data['latest'] is Map;
    for (final k in data.keys) {
      final parts = _splitRtdbPath(k.toString());
      if (parts.isNotEmpty && parts.first == 'latest') return true;
    }
    return false;
  }
  return segments[1] == 'latest';
}

Map<String, dynamic> _readChildMap(Map<String, dynamic> root, String key) {
  final v = root[key];
  return v is Map ? asStringMap(v) : const <String, dynamic>{};
}

Map<String, dynamic> _readNestedMap(
  Map<String, dynamic> root,
  List<String> segments,
) {
  dynamic cursor = root;
  for (final segment in segments) {
    if (cursor is! Map) return const <String, dynamic>{};
    cursor = cursor[segment];
  }
  return cursor is Map ? asStringMap(cursor) : const <String, dynamic>{};
}
