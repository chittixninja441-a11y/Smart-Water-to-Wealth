import 'dart:math' as math;

enum LivenessState {
  cloudConnected('Cloud connected'),
  localConnected('Local connected'),
  reconnecting('Reconnecting'),
  deviceOffline('Device offline'),
  authFailed('Authentication failed'),
  staleTelemetry('Stale telemetry'),
  lastKnownCached('Last known (cached)'),
  unconfigured('Not configured');

  final String label;
  const LivenessState(this.label);

  bool get isLive =>
      this == LivenessState.cloudConnected ||
      this == LivenessState.localConnected;

  bool get isOfflineOrCached =>
      this == LivenessState.deviceOffline ||
      this == LivenessState.lastKnownCached ||
      this == LivenessState.authFailed ||
      this == LivenessState.unconfigured;
}

class ConnectionStatus {
  final LivenessState state;
  final String activePath; // 'cloud' | 'local' | 'none'
  final String? detail;
  final DateTime? lastHeartbeatChangeAt;
  final int? lastHeartbeatSeq;

  const ConnectionStatus({
    required this.state,
    this.activePath = 'none',
    this.detail,
    this.lastHeartbeatChangeAt,
    this.lastHeartbeatSeq,
  });

  bool get isLive => state.isLive;

  /// Plain-language single status headline for the Home screen.
  String primaryHeadline([DateTime? now]) {
    final ref = now ?? DateTime.now();
    final ageS = lastHeartbeatChangeAt == null
        ? null
        : math.max(0, ref.difference(lastHeartbeatChangeAt!).inSeconds);
    final syncedText = ageS == null
        ? null
        : (ageS == 0 ? 'just now' : '${ageS}s ago');

    switch (state) {
      case LivenessState.cloudConnected:
        return syncedText == null
            ? 'Online - synced'
            : 'Online - synced $syncedText';
      case LivenessState.localConnected:
        return syncedText == null
            ? 'Online (Wi-Fi) - synced'
            : 'Online (Wi-Fi) - synced $syncedText';
      case LivenessState.reconnecting:
        return 'Offline - reconnecting to ESP32';
      case LivenessState.staleTelemetry:
        return ageS == null
            ? 'Delayed - waiting for fresh update'
            : 'Delayed - last update ${ageS}s ago';
      case LivenessState.deviceOffline:
        return ageS == null
            ? 'Offline - no response from ESP32'
            : 'Offline - no update for ${ageS}s';
      case LivenessState.authFailed:
        return 'Offline - sign-in or pairing failed';
      case LivenessState.lastKnownCached:
        return 'Offline - waiting for first live update';
      case LivenessState.unconfigured:
        return 'Offline - not signed in or paired';
    }
  }

  static const ConnectionStatus initial = ConnectionStatus(
    state: LivenessState.lastKnownCached,
    activePath: 'none',
    detail: 'Waiting for first heartbeat change',
  );
}

/// Evaluates device liveness strictly per DATABASE_SCHEMA §2.10:
/// - Records local receive time ONLY when `heartbeat.seq` changes.
/// - First read / cached data stays `lastKnownCached` until a seq change occurs.
/// - Live = seq changed within max(10 s, 3 * telemetryIntervalMs).
/// - Stale telemetry = no change for liveThreshold..30 s.
/// - Device offline = no change for > max(30 s, liveThreshold).
class LivenessEvaluator {
  int? _lastSeq;
  DateTime? _lastSeqChangeAt;
  bool _hasReadAny = false;

  int? get lastSeq => _lastSeq;
  DateTime? get lastSeqChangeAt => _lastSeqChangeAt;

  void reset() {
    _lastSeq = null;
    _lastSeqChangeAt = null;
    _hasReadAny = false;
  }

  /// Records a heartbeat reading received at [now].
  /// Returns `true` if `heartbeat.seq` changed from a previously observed seq.
  bool recordHeartbeat(int seq, DateTime now) {
    if (!_hasReadAny) {
      _hasReadAny = true;
      _lastSeq = seq;
      // Do NOT mark as live on first read — wait until seq actually changes
      // so stale/cached DB snapshots are never presented as live.
      return false;
    }
    if (_lastSeq != seq) {
      _lastSeq = seq;
      _lastSeqChangeAt = now;
      return true;
    }
    return false;
  }

  ConnectionStatus evaluate({
    required DateTime now,
    required bool isLocalPath,
    required int telemetryIntervalMs,
    bool authFailed = false,
    bool reconnecting = false,
    bool unconfigured = false,
    String? detail,
  }) {
    if (unconfigured) {
      return ConnectionStatus(
        state: LivenessState.unconfigured,
        activePath: 'none',
        detail: detail ?? 'Firebase not configured and no local device paired.',
        lastHeartbeatChangeAt: _lastSeqChangeAt,
        lastHeartbeatSeq: _lastSeq,
      );
    }
    if (authFailed) {
      return ConnectionStatus(
        state: LivenessState.authFailed,
        activePath: isLocalPath ? 'local' : 'cloud',
        detail:
            detail ?? 'Authentication failed. Check credentials or pairing.',
        lastHeartbeatChangeAt: _lastSeqChangeAt,
        lastHeartbeatSeq: _lastSeq,
      );
    }
    if (reconnecting && _lastSeqChangeAt == null) {
      return ConnectionStatus(
        state: LivenessState.reconnecting,
        activePath: isLocalPath ? 'local' : 'cloud',
        detail: detail ?? 'Connecting...',
        lastHeartbeatChangeAt: _lastSeqChangeAt,
        lastHeartbeatSeq: _lastSeq,
      );
    }
    if (_lastSeqChangeAt == null) {
      return ConnectionStatus(
        state: LivenessState.lastKnownCached,
        activePath: isLocalPath ? 'local' : 'cloud',
        detail: detail ?? 'Waiting for heartbeat sequence change...',
        lastHeartbeatChangeAt: null,
        lastHeartbeatSeq: _lastSeq,
      );
    }

    final liveLimitMs = math.max(10000, 3 * telemetryIntervalMs);
    final offlineLimitMs = math.max(30000, liveLimitMs);
    final ageMs = now.difference(_lastSeqChangeAt!).inMilliseconds;

    if (ageMs <= liveLimitMs) {
      return ConnectionStatus(
        state: isLocalPath
            ? LivenessState.localConnected
            : LivenessState.cloudConnected,
        activePath: isLocalPath ? 'local' : 'cloud',
        detail: detail,
        lastHeartbeatChangeAt: _lastSeqChangeAt,
        lastHeartbeatSeq: _lastSeq,
      );
    }
    if (reconnecting && ageMs <= offlineLimitMs) {
      return ConnectionStatus(
        state: LivenessState.reconnecting,
        activePath: isLocalPath ? 'local' : 'cloud',
        detail: detail ?? 'Connection interrupted — reconnecting...',
        lastHeartbeatChangeAt: _lastSeqChangeAt,
        lastHeartbeatSeq: _lastSeq,
      );
    }
    if (ageMs <= offlineLimitMs) {
      return ConnectionStatus(
        state: LivenessState.staleTelemetry,
        activePath: isLocalPath ? 'local' : 'cloud',
        detail:
            detail ?? 'No heartbeat update for ${(ageMs / 1000).round()} s.',
        lastHeartbeatChangeAt: _lastSeqChangeAt,
        lastHeartbeatSeq: _lastSeq,
      );
    }
    return ConnectionStatus(
      state: LivenessState.deviceOffline,
      activePath: isLocalPath ? 'local' : 'cloud',
      detail: detail ?? 'No heartbeat update for ${(ageMs / 1000).round()} s.',
      lastHeartbeatChangeAt: _lastSeqChangeAt,
      lastHeartbeatSeq: _lastSeq,
    );
  }
}
