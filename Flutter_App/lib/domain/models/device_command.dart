/// Shared command envelope for cloud (`commands/{id}`) and local (`/api/command`).
/// Matches DATABASE_SCHEMA §2.5 & §4.3.
class DeviceCommand {
  final String commandId;
  final String deviceId;
  final String sender;
  final String senderRole;
  final String source; // 'cloud' | 'local'
  final String action;
  final Map<String, dynamic> params;
  final int ttlMs;
  final int priority; // 0 normal, 10 EMERGENCY_STOP
  final int createdAtEstimateMs;

  const DeviceCommand({
    required this.commandId,
    required this.deviceId,
    required this.sender,
    required this.senderRole,
    required this.source,
    required this.action,
    this.params = const {},
    this.ttlMs = 25000,
    this.priority = 0,
    required this.createdAtEstimateMs,
  });

  /// Cloud RTDB payload written via PUT to `/devices/{deviceId}/commands/{commandId}.json`.
  Map<String, dynamic> toCloudJson() {
    final clampedTtl = ttlMs.clamp(3000, 60000);
    return {
      'commandId': commandId,
      'deviceId': deviceId,
      'sender': sender,
      'senderRole': senderRole,
      'source': 'cloud',
      'action': action,
      'params': params,
      'createdAt': const {'.sv': 'timestamp'},
      'ttlMs': clampedTtl,
      'expiresAt': createdAtEstimateMs + clampedTtl,
      'priority': priority,
    };
  }

  /// Local HTTP API payload posted to `/api/command`.
  Map<String, dynamic> toLocalJson() {
    return {
      'commandId': commandId,
      'action': action,
      'params': params,
      'ttlMs': ttlMs.clamp(3000, 60000),
    };
  }
}

/// Tracks an in-flight command awaiting acknowledgement.
class PendingCommand {
  final String commandId;
  final String action;
  final int? stage;
  final String source;
  final DateTime sentAt;
  final int ttlMs;

  const PendingCommand({
    required this.commandId,
    required this.action,
    this.stage,
    required this.source,
    required this.sentAt,
    required this.ttlMs,
  });

  DateTime get expiresAt => sentAt.add(Duration(milliseconds: ttlMs));
}
