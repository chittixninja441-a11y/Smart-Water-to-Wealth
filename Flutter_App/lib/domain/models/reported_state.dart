import '../../core/utils/command_utils.dart';

class StageMotorState {
  final bool on;
  final int speed;
  final int rampPct;
  final bool outputVerified;

  const StageMotorState({
    this.on = false,
    this.speed = 0,
    this.rampPct = 0,
    this.outputVerified = false,
  });

  factory StageMotorState.fromJson(Map<String, dynamic> json) {
    return StageMotorState(
      on: asBool(json['on'], false),
      speed: asInt(json['speed'], 0).clamp(0, 100),
      rampPct: asInt(json['rampPct'], 0).clamp(0, 100),
      // Hardware revision has no feedback sensor; always preserve false unless true.
      outputVerified: asBool(json['outputVerified'], false),
    );
  }
}

class StageSwitchState {
  final bool on;

  const StageSwitchState({this.on = false});

  factory StageSwitchState.fromJson(Map<String, dynamic> json) {
    return StageSwitchState(on: asBool(json['on'], false));
  }
}

class Stage2State {
  final bool monitoring;

  const Stage2State({this.monitoring = true});

  factory Stage2State.fromJson(Map<String, dynamic> json) {
    return Stage2State(monitoring: asBool(json['monitoring'], true));
  }
}

class ControlLease {
  final String source; // cloud | local | none
  final String holder;
  final int untilMs;

  const ControlLease({
    this.source = 'none',
    this.holder = '',
    this.untilMs = 0,
  });

  bool get isActive => source != 'none' && holder.isNotEmpty;

  factory ControlLease.fromJson(Map<String, dynamic> json) {
    return ControlLease(
      source: (json['source'] ?? 'none').toString().toLowerCase(),
      holder: (json['holder'] ?? '').toString(),
      untilMs: asInt(json['untilMs'], 0),
    );
  }
}

class BuzzerState {
  final bool silenced;
  final int silenceLeftS;
  final String testPattern; // NONE | GAS | TEMP | EMERGENCY

  const BuzzerState({
    this.silenced = false,
    this.silenceLeftS = 0,
    this.testPattern = 'NONE',
  });

  bool get isTesting => testPattern != 'NONE' && testPattern.isNotEmpty;

  factory BuzzerState.fromJson(Map<String, dynamic> json) {
    final pat = (json['testPattern'] ?? 'NONE').toString().toUpperCase();
    return BuzzerState(
      silenced: asBool(json['silenced'], false),
      silenceLeftS: asInt(json['silenceLeftS'], 0).clamp(0, 300),
      testPattern: (pat == 'GAS' || pat == 'TEMP' || pat == 'EMERGENCY')
          ? pat
          : 'NONE',
    );
  }
}

class ReportedState {
  final int revision;
  final int ts;
  final StageMotorState stage1;
  final Stage2State stage2;
  final StageSwitchState stage3;
  final StageMotorState stage4;
  final StageSwitchState stage5;
  final bool emergency;
  final String safetyLock; // NONE | EMERGENCY | GAS | TEMP | SAFE_MODE
  final bool powerBudgetVerified;
  final BuzzerState buzzer;
  final ControlLease controlLease;

  const ReportedState({
    this.revision = 0,
    this.ts = 0,
    this.stage1 = const StageMotorState(),
    this.stage2 = const Stage2State(),
    this.stage3 = const StageSwitchState(),
    this.stage4 = const StageMotorState(),
    this.stage5 = const StageSwitchState(),
    this.emergency = false,
    this.safetyLock = 'NONE',
    this.powerBudgetVerified = false,
    this.buzzer = const BuzzerState(),
    this.controlLease = const ControlLease(),
  });

  bool get hasSafetyLock => emergency || safetyLock.toUpperCase() != 'NONE';

  bool isStageOn(int stage) {
    switch (stage) {
      case 1:
        return stage1.on;
      case 2:
        return stage2.monitoring;
      case 3:
        return stage3.on;
      case 4:
        return stage4.on;
      case 5:
        return stage5.on;
      default:
        return false;
    }
  }

  int stageSpeed(int stage) {
    if (stage == 1) return stage1.speed;
    if (stage == 4) return stage4.speed;
    return 0;
  }

  int stageRampPct(int stage) {
    if (stage == 1) return stage1.rampPct;
    if (stage == 4) return stage4.rampPct;
    return 0;
  }

  bool get anyOutputOn => stage1.on || stage3.on || stage4.on || stage5.on;

  int get activeOutputCount =>
      [stage1.on, stage3.on, stage4.on, stage5.on].where((on) => on).length;

  factory ReportedState.fromJson(Map<String, dynamic> json) {
    return ReportedState(
      revision: asInt(json['revision'], 0),
      ts: asInt(json['ts'], 0),
      stage1: StageMotorState.fromJson(asStringMap(json['stage1'])),
      stage2: Stage2State.fromJson(asStringMap(json['stage2'])),
      stage3: StageSwitchState.fromJson(asStringMap(json['stage3'])),
      stage4: StageMotorState.fromJson(asStringMap(json['stage4'])),
      stage5: StageSwitchState.fromJson(asStringMap(json['stage5'])),
      emergency: asBool(json['emergency'], false),
      safetyLock: (json['safetyLock'] ?? 'NONE').toString().toUpperCase(),
      powerBudgetVerified: asBool(json['powerBudgetVerified'], false),
      buzzer: BuzzerState.fromJson(asStringMap(json['buzzer'])),
      controlLease: ControlLease.fromJson(asStringMap(json['controlLease'])),
    );
  }
}
