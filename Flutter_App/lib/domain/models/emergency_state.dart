import '../../core/utils/command_utils.dart';

/// Emergency latch state matching DATABASE_SCHEMA §2.11.
class EmergencyState {
  final bool latched;
  final String cause; // REMOTE | LOCAL | GAS | TEMP | FAILSAFE | BOOT_SAFE_MODE
  final String reason;
  final String by;
  final int sinceMs;
  final String resetBy;
  final int resetAtMs;

  const EmergencyState({
    this.latched = false,
    this.cause = '',
    this.reason = '',
    this.by = '',
    this.sinceMs = 0,
    this.resetBy = '',
    this.resetAtMs = 0,
  });

  factory EmergencyState.fromJson(Map<String, dynamic> json) {
    return EmergencyState(
      latched: asBool(json['latched'], false),
      cause: (json['cause'] ?? '').toString().toUpperCase(),
      reason: (json['reason'] ?? '').toString(),
      by: (json['by'] ?? '').toString(),
      sinceMs: asInt(json['since'], 0),
      resetBy: (json['resetBy'] ?? '').toString(),
      resetAtMs: asInt(json['resetAt'], 0),
    );
  }
}
