import '../../core/utils/command_utils.dart';

class DesiredStage {
  final bool? on;
  final int? speed;

  const DesiredStage({this.on, this.speed});

  factory DesiredStage.fromJson(Map<String, dynamic> json) {
    return DesiredStage(
      on: json.containsKey('on') ? asBool(json['on']) : null,
      speed: json.containsKey('speed')
          ? asInt(json['speed']).clamp(0, 100)
          : null,
    );
  }
}

/// Informational operator-written desired state (DATABASE_SCHEMA §2.4).
/// The ESP32 NEVER reconciles itself to this node.
class DesiredState {
  final DesiredStage stage1;
  final DesiredStage stage3;
  final DesiredStage stage4;
  final DesiredStage stage5;
  final String by;
  final int atMs;
  final String commandId;

  const DesiredState({
    this.stage1 = const DesiredStage(),
    this.stage3 = const DesiredStage(),
    this.stage4 = const DesiredStage(),
    this.stage5 = const DesiredStage(),
    this.by = '',
    this.atMs = 0,
    this.commandId = '',
  });

  DesiredStage? forStage(int stage) {
    switch (stage) {
      case 1:
        return stage1;
      case 3:
        return stage3;
      case 4:
        return stage4;
      case 5:
        return stage5;
      default:
        return null;
    }
  }

  factory DesiredState.fromJson(Map<String, dynamic> json) {
    return DesiredState(
      stage1: DesiredStage.fromJson(asStringMap(json['stage1'])),
      stage3: DesiredStage.fromJson(asStringMap(json['stage3'])),
      stage4: DesiredStage.fromJson(asStringMap(json['stage4'])),
      stage5: DesiredStage.fromJson(asStringMap(json['stage5'])),
      by: (json['by'] ?? '').toString(),
      atMs: asInt(json['at'], 0),
      commandId: (json['commandId'] ?? '').toString(),
    );
  }
}
