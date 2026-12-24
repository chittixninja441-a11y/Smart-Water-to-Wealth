import '../../core/utils/command_utils.dart';

/// Applied device settings matching DATABASE_SCHEMA §2.8.
class DeviceSettings {
  final int gasThresholdRaw;
  final int gasHysteresisRaw;
  final int gasWarmupS;
  final double tempThresholdC;
  final double tempHysteresisC;
  final int telemetryIntervalMs;
  final int commandPollMs;
  final int failsafeTimeoutS;
  final String failsafeAction; // ALL_OFF | MOTORS_OFF
  final int motorMaxRunS;
  final bool autoShutdownOnGas;
  final bool autoShutdownOnTemp;
  final String connectionMode; // CLOUD | LOCAL | HYBRID
  final int controlLeaseS;
  final bool allowSimultaneousMotors;

  const DeviceSettings({
    this.gasThresholdRaw = 1800,
    this.gasHysteresisRaw = 150,
    this.gasWarmupS = 60,
    this.tempThresholdC = 45.0,
    this.tempHysteresisC = 2.0,
    this.telemetryIntervalMs = 3000,
    this.commandPollMs = 1500,
    this.failsafeTimeoutS = 30,
    this.failsafeAction = 'ALL_OFF',
    this.motorMaxRunS = 600,
    this.autoShutdownOnGas = true,
    this.autoShutdownOnTemp = true,
    this.connectionMode = 'HYBRID',
    this.controlLeaseS = 10,
    this.allowSimultaneousMotors = false,
  });

  /// Validates editable settings against DATABASE_SCHEMA §2.8 ranges.
  /// Returns a list of validation error messages (empty when valid).
  List<String> validate({bool isAdmin = false}) {
    final errors = <String>[];
    if (gasThresholdRaw < 200 || gasThresholdRaw > 4000) {
      errors.add('Gas threshold must be 200–4000 raw ADC.');
    }
    if (gasHysteresisRaw < 20 || gasHysteresisRaw > 800) {
      errors.add('Gas hysteresis must be 20–800 raw ADC.');
    }
    if (gasWarmupS < 0 || gasWarmupS > 600) {
      errors.add('Gas warmup must be 0–600 seconds.');
    }
    if (tempThresholdC < 20.0 || tempThresholdC > 80.0) {
      errors.add('Temperature threshold must be 20–80 °C.');
    }
    if (tempHysteresisC < 0.5 || tempHysteresisC > 10.0) {
      errors.add('Temperature hysteresis must be 0.5–10 °C.');
    }
    if (telemetryIntervalMs < 2000 || telemetryIntervalMs > 30000) {
      errors.add('Telemetry interval must be 2000–30000 ms.');
    }
    if (commandPollMs < 1000 || commandPollMs > 10000) {
      errors.add('Command poll interval must be 1000–10000 ms.');
    }
    if (!(failsafeTimeoutS == 0 && isAdmin) &&
        (failsafeTimeoutS < 10 || failsafeTimeoutS > 600)) {
      errors.add(
        isAdmin
            ? 'Failsafe timeout must be 10–600 s (or 0 to disable).'
            : 'Failsafe timeout must be 10–600 s.',
      );
    }
    if (failsafeAction != 'ALL_OFF' && failsafeAction != 'MOTORS_OFF') {
      errors.add('Failsafe action must be ALL_OFF or MOTORS_OFF.');
    }
    if (motorMaxRunS < 10 || motorMaxRunS > 3600) {
      errors.add('Motor max run time must be 10–3600 s.');
    }
    if (connectionMode != 'CLOUD' &&
        connectionMode != 'LOCAL' &&
        connectionMode != 'HYBRID') {
      errors.add('Connection mode must be CLOUD, LOCAL, or HYBRID.');
    }
    if (controlLeaseS < 0 || controlLeaseS > 60) {
      errors.add('Control lease must be 0–60 s.');
    }
    return errors;
  }

  Map<String, dynamic> toJson() => {
    'gasThresholdRaw': gasThresholdRaw,
    'gasHysteresisRaw': gasHysteresisRaw,
    'gasWarmupS': gasWarmupS,
    'tempThresholdC': tempThresholdC,
    'tempHysteresisC': tempHysteresisC,
    'telemetryIntervalMs': telemetryIntervalMs,
    'commandPollMs': commandPollMs,
    'failsafeTimeoutS': failsafeTimeoutS,
    'failsafeAction': failsafeAction,
    'motorMaxRunS': motorMaxRunS,
    'autoShutdownOnGas': autoShutdownOnGas,
    'autoShutdownOnTemp': autoShutdownOnTemp,
    'connectionMode': connectionMode,
    'controlLeaseS': controlLeaseS,
    'allowSimultaneousMotors': allowSimultaneousMotors,
  };

  DeviceSettings copyWith({
    int? gasThresholdRaw,
    int? gasHysteresisRaw,
    int? gasWarmupS,
    double? tempThresholdC,
    double? tempHysteresisC,
    int? telemetryIntervalMs,
    int? commandPollMs,
    int? failsafeTimeoutS,
    String? failsafeAction,
    int? motorMaxRunS,
    bool? autoShutdownOnGas,
    bool? autoShutdownOnTemp,
    String? connectionMode,
    int? controlLeaseS,
    bool? allowSimultaneousMotors,
  }) {
    return DeviceSettings(
      gasThresholdRaw: gasThresholdRaw ?? this.gasThresholdRaw,
      gasHysteresisRaw: gasHysteresisRaw ?? this.gasHysteresisRaw,
      gasWarmupS: gasWarmupS ?? this.gasWarmupS,
      tempThresholdC: tempThresholdC ?? this.tempThresholdC,
      tempHysteresisC: tempHysteresisC ?? this.tempHysteresisC,
      telemetryIntervalMs: telemetryIntervalMs ?? this.telemetryIntervalMs,
      commandPollMs: commandPollMs ?? this.commandPollMs,
      failsafeTimeoutS: failsafeTimeoutS ?? this.failsafeTimeoutS,
      failsafeAction: failsafeAction ?? this.failsafeAction,
      motorMaxRunS: motorMaxRunS ?? this.motorMaxRunS,
      autoShutdownOnGas: autoShutdownOnGas ?? this.autoShutdownOnGas,
      autoShutdownOnTemp: autoShutdownOnTemp ?? this.autoShutdownOnTemp,
      connectionMode: connectionMode ?? this.connectionMode,
      controlLeaseS: controlLeaseS ?? this.controlLeaseS,
      allowSimultaneousMotors:
          allowSimultaneousMotors ?? this.allowSimultaneousMotors,
    );
  }

  factory DeviceSettings.fromJson(Map<String, dynamic> json) {
    return DeviceSettings(
      gasThresholdRaw: asInt(json['gasThresholdRaw'], 1800),
      gasHysteresisRaw: asInt(json['gasHysteresisRaw'], 150),
      gasWarmupS: asInt(json['gasWarmupS'], 60),
      tempThresholdC: asDouble(json['tempThresholdC']) ?? 45.0,
      tempHysteresisC: asDouble(json['tempHysteresisC']) ?? 2.0,
      telemetryIntervalMs: asInt(json['telemetryIntervalMs'], 3000),
      commandPollMs: asInt(json['commandPollMs'], 1500),
      failsafeTimeoutS: asInt(json['failsafeTimeoutS'], 30),
      failsafeAction: (json['failsafeAction'] ?? 'ALL_OFF')
          .toString()
          .toUpperCase(),
      motorMaxRunS: asInt(json['motorMaxRunS'], 600),
      autoShutdownOnGas: asBool(json['autoShutdownOnGas'], true),
      autoShutdownOnTemp: asBool(json['autoShutdownOnTemp'], true),
      connectionMode: (json['connectionMode'] ?? 'HYBRID')
          .toString()
          .toUpperCase(),
      controlLeaseS: asInt(json['controlLeaseS'], 10),
      allowSimultaneousMotors: asBool(json['allowSimultaneousMotors'], false),
    );
  }
}
