import 'alert_item.dart';
import 'command_ack.dart';
import 'connection_status.dart';
import 'desired_state.dart';
import 'device_command.dart';
import 'device_settings.dart';
import 'diag_report.dart';
import 'display_state.dart';
import 'emergency_state.dart';
import 'heartbeat.dart';
import 'reported_state.dart';
import 'telemetry.dart';

/// Unified immutable view of device state exposed by every [DeviceRepository].
class DeviceSnapshot {
  final DeviceMeta? meta;
  final Telemetry? telemetry;
  final List<TelemetrySample> history;
  final ReportedState reportedState;
  final DesiredState desiredState;
  final DeviceSettings settings;
  final DisplayState display;
  final DiagReport? diag;
  final Heartbeat? heartbeat;
  final EmergencyState emergency;
  final List<AlertItem> activeAlerts;
  final List<AlertItem> alertLog;
  final Map<String, CommandAck> acks;
  final Map<String, PendingCommand> pendingCommands;
  final ConnectionStatus connectionStatus;
  final int downloadedBytes;
  final String? lastError;

  const DeviceSnapshot({
    this.meta,
    this.telemetry,
    this.history = const [],
    this.reportedState = const ReportedState(),
    this.desiredState = const DesiredState(),
    this.settings = const DeviceSettings(),
    this.display = const DisplayState(),
    this.diag,
    this.heartbeat,
    this.emergency = const EmergencyState(),
    this.activeAlerts = const [],
    this.alertLog = const [],
    this.acks = const {},
    this.pendingCommands = const {},
    this.connectionStatus = ConnectionStatus.initial,
    this.downloadedBytes = 0,
    this.lastError,
  });

  bool get isLive => connectionStatus.isLive;
  bool get isEmergencyLatched => emergency.latched || reportedState.emergency;

  /// Latest ack received for a given stage or action.
  CommandAck? latestAckForStage(int stage) {
    CommandAck? best;
    for (final ack in acks.values) {
      if ((ack.action == 'STAGE_SET' || ack.action == 'SET_SPEED') &&
          ack.result.toLowerCase().contains('stage$stage')) {
        if (best == null || ack.executedAt >= best.executedAt) {
          best = ack;
        }
      }
    }
    return best;
  }

  CommandAck? latestAckForAction(String action) {
    CommandAck? best;
    for (final ack in acks.values) {
      if (ack.action == action) {
        if (best == null || ack.executedAt >= best.executedAt) {
          best = ack;
        }
      }
    }
    return best;
  }

  bool isStagePending(int stage) =>
      pendingCommands.values.any((c) => c.stage == stage);

  bool isActionPending(String action) =>
      pendingCommands.values.any((c) => c.action == action);

  List<AlertItem> get unacknowledgedActiveAlerts =>
      activeAlerts.where((a) => a.active && !a.acknowledged).toList();

  DeviceSnapshot copyWith({
    DeviceMeta? meta,
    Telemetry? telemetry,
    List<TelemetrySample>? history,
    ReportedState? reportedState,
    DesiredState? desiredState,
    DeviceSettings? settings,
    DisplayState? display,
    DiagReport? diag,
    Heartbeat? heartbeat,
    EmergencyState? emergency,
    List<AlertItem>? activeAlerts,
    List<AlertItem>? alertLog,
    Map<String, CommandAck>? acks,
    Map<String, PendingCommand>? pendingCommands,
    ConnectionStatus? connectionStatus,
    int? downloadedBytes,
    String? lastError,
    bool clearError = false,
  }) {
    return DeviceSnapshot(
      meta: meta ?? this.meta,
      telemetry: telemetry ?? this.telemetry,
      history: history ?? this.history,
      reportedState: reportedState ?? this.reportedState,
      desiredState: desiredState ?? this.desiredState,
      settings: settings ?? this.settings,
      display: display ?? this.display,
      diag: diag ?? this.diag,
      heartbeat: heartbeat ?? this.heartbeat,
      emergency: emergency ?? this.emergency,
      activeAlerts: activeAlerts ?? this.activeAlerts,
      alertLog: alertLog ?? this.alertLog,
      acks: acks ?? this.acks,
      pendingCommands: pendingCommands ?? this.pendingCommands,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}
