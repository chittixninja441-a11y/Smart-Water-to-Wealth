import '../../core/constants/protocol_constants.dart';
import '../../core/utils/command_utils.dart';

/// Acknowledgement object matching DATABASE_SCHEMA §2.7.
class CommandAck {
  final String commandId;
  final String action;
  final String source;
  final String sender;
  final String status; // EXECUTED | REJECTED | EXPIRED | DUPLICATE | PARTIAL
  final String result;
  final String error;
  final int revision;
  final int receivedAt;
  final int executedAt;

  const CommandAck({
    required this.commandId,
    required this.action,
    required this.source,
    required this.sender,
    required this.status,
    this.result = '',
    this.error = 'NONE',
    this.revision = 0,
    this.receivedAt = 0,
    this.executedAt = 0,
  });

  bool get isExecuted => status.toUpperCase() == 'EXECUTED';
  bool get isPartial => status.toUpperCase() == 'PARTIAL';
  bool get isOkOrPartial => isExecuted || isPartial;
  bool get isConflictLease => error.toUpperCase() == 'CONFLICT_CONTROL_LEASE';

  String get displayMessage {
    if (isExecuted) {
      return result.isNotEmpty ? result : 'Executed';
    }
    if (isPartial) {
      return result.isNotEmpty
          ? 'Partial: $result'
          : friendlyAckErrorMessage(error);
    }
    if (error.isNotEmpty && error.toUpperCase() != 'NONE') {
      final base = friendlyAckErrorMessage(error);
      if (result.isNotEmpty &&
          result.toLowerCase() != base.toLowerCase() &&
          (error.toUpperCase() == 'UNAUTHORIZED' ||
              error.toUpperCase() == 'INVALID_COMMAND')) {
        return '$base ($result)';
      }
      return base;
    }
    return result.isNotEmpty ? result : status;
  }

  factory CommandAck.fromJson(
    Map<String, dynamic> json, {
    String? fallbackCommandId,
  }) {
    return CommandAck(
      commandId: (json['commandId'] ?? fallbackCommandId ?? '').toString(),
      action: (json['action'] ?? '').toString(),
      source: (json['source'] ?? '').toString(),
      sender: (json['sender'] ?? '').toString(),
      status: (json['status'] ?? 'UNKNOWN').toString().toUpperCase(),
      result: (json['result'] ?? '').toString(),
      error: (json['error'] ?? 'NONE').toString().toUpperCase(),
      revision: asInt(json['revision'], 0),
      receivedAt: asInt(json['receivedAt'], 0),
      executedAt: asInt(json['executedAt'], 0),
    );
  }
}
