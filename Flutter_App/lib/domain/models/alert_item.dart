import '../../core/utils/command_utils.dart';

/// Device or app-side alert matching DATABASE_SCHEMA §2.12.
class AlertItem {
  final String type;
  final bool active;
  final String level; // INFO | WARNING | CRITICAL
  final String message;
  final double? value;
  final int sinceMs;
  final int clearedAtMs;
  final bool isAppSide;
  final bool acknowledged;

  const AlertItem({
    required this.type,
    required this.active,
    required this.level,
    required this.message,
    this.value,
    this.sinceMs = 0,
    this.clearedAtMs = 0,
    this.isAppSide = false,
    this.acknowledged = false,
  });

  bool get isCritical => level.toUpperCase() == 'CRITICAL';
  bool get isWarning => level.toUpperCase() == 'WARNING';

  AlertItem copyWith({bool? acknowledged, bool? active, int? clearedAtMs}) {
    return AlertItem(
      type: type,
      active: active ?? this.active,
      level: level,
      message: message,
      value: value,
      sinceMs: sinceMs,
      clearedAtMs: clearedAtMs ?? this.clearedAtMs,
      isAppSide: isAppSide,
      acknowledged: acknowledged ?? this.acknowledged,
    );
  }

  factory AlertItem.fromJson(
    Map<String, dynamic> json, {
    String? fallbackType,
    bool isAppSide = false,
  }) {
    return AlertItem(
      type: (json['type'] ?? fallbackType ?? 'UNKNOWN')
          .toString()
          .toUpperCase(),
      active: asBool(json['active'], false),
      level: (json['level'] ?? 'WARNING').toString().toUpperCase(),
      message: (json['message'] ?? '').toString(),
      value: asDouble(json['value']),
      sinceMs: asInt(json['since'], 0),
      clearedAtMs: asInt(json['clearedAt'], 0),
      isAppSide: isAppSide,
    );
  }
}
