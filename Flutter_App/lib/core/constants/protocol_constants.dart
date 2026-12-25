import 'package:material_ui/material_ui.dart';

/// Connection mode matching DATABASE_SCHEMA §2.8 (`connectionMode`).
enum ConnectionMode {
  cloud('CLOUD', 'Cloud (Firebase)'),
  local('LOCAL', 'Local Wi-Fi'),
  hybrid('HYBRID', 'Hybrid (Auto)');

  final String wireValue;
  final String label;
  const ConnectionMode(this.wireValue, this.label);

  String get shortLabel => switch (this) {
    ConnectionMode.cloud => 'Firebase',
    ConnectionMode.local => 'Local Wi-Fi',
    ConnectionMode.hybrid => 'Hybrid',
  };

  static ConnectionMode fromWire(String? raw) {
    switch (raw?.toUpperCase()) {
      case 'CLOUD':
        return ConnectionMode.cloud;
      case 'LOCAL':
        return ConnectionMode.local;
      case 'HYBRID':
      default:
        return ConnectionMode.hybrid;
    }
  }
}

/// Role from `/roles/{uid}` (DATABASE_SCHEMA §1).
enum UserRole {
  admin('admin', 'Admin'),
  operator('operator', 'Operator'),
  viewer('viewer', 'Viewer'),
  localPaired('local', 'Local Paired'),
  unknown('unknown', 'Guest');

  final String wireValue;
  final String label;
  const UserRole(this.wireValue, this.label);

  bool get canControl =>
      this == UserRole.admin ||
      this == UserRole.operator ||
      this == UserRole.localPaired;

  bool get canAdmin => this == UserRole.admin || this == UserRole.localPaired;

  bool get isReadOnly => !canControl;

  static UserRole fromWire(String? raw) {
    switch (raw?.toLowerCase()) {
      case 'admin':
        return UserRole.admin;
      case 'operator':
        return UserRole.operator;
      case 'viewer':
        return UserRole.viewer;
      case 'local':
        return UserRole.localPaired;
      default:
        return UserRole.unknown;
    }
  }
}

/// Shared action names for cloud & local command channels (DATABASE_SCHEMA §2.6).
class ProtocolActions {
  ProtocolActions._();

  static const String stageSet = 'STAGE_SET';
  static const String setSpeed = 'SET_SPEED';
  static const String allOn = 'ALL_ON';
  static const String allOff = 'ALL_OFF';
  static const String emergencyStop = 'EMERGENCY_STOP';
  static const String emergencyReset = 'EMERGENCY_RESET';
  static const String setSettings = 'SET_SETTINGS';
  static const String setDisplay = 'SET_DISPLAY';
  static const String setOledImage = 'SET_OLED_IMAGE';
  static const String silenceBuzzer = 'SILENCE_BUZZER';
  static const String testBuzzer = 'TEST_BUZZER';
  static const String ping = 'PING';
}

/// Static metadata describing each of the five exhibition stages.
class StageDescriptor {
  final int stageNumber;
  final String title;
  final String shortTitle;
  final String actuatorLabel;
  final String description;
  final IconData icon;
  final bool switchable;
  final bool supportsSpeed;
  final bool isSimulatedSensor;

  const StageDescriptor({
    required this.stageNumber,
    required this.title,
    required this.shortTitle,
    required this.actuatorLabel,
    required this.description,
    required this.icon,
    required this.switchable,
    required this.supportsSpeed,
    this.isSimulatedSensor = false,
  });
}

const List<StageDescriptor> kStageDescriptors = [
  StageDescriptor(
    stageNumber: 1,
    title: 'Waste Collection & Mixing',
    shortTitle: 'Mixing',
    actuatorLabel: 'Motor A (PWM)',
    description: 'Agitates organic feedstock slurry prior to anaerobic digestion and downstream recovery.',
    icon: Icons.blender_rounded,
    switchable: true,
    supportsSpeed: true,
  ),
  StageDescriptor(
    stageNumber: 2,
    title: 'Biogas Monitoring',
    shortTitle: 'Biogas',
    actuatorLabel: 'MQ-2 Sensor (Always On)',
    description: 'Continuous combustible gas / smoke ADC trend monitoring. Cannot be switched off remotely.',
    icon: Icons.air_rounded,
    switchable: false,
    supportsSpeed: false,
  ),
  StageDescriptor(
    stageNumber: 3,
    title: 'Water Purification',
    shortTitle: 'Purification',
    actuatorLabel: 'Water Pump',
    description: 'Circulates liquid effluent through filtration media. Turbidity readout is simulated.',
    icon: Icons.water_drop_rounded,
    switchable: true,
    supportsSpeed: false,
    isSimulatedSensor: true,
  ),
  StageDescriptor(
    stageNumber: 4,
    title: 'Bioplastic Synthesis',
    shortTitle: 'Bioplastic',
    actuatorLabel: 'Motor B (PWM)',
    description: 'Stirs starch/biopolymer blend. Skipped during ALL ON if power budget is unverified.',
    icon: Icons.science_rounded,
    switchable: true,
    supportsSpeed: true,
  ),
  StageDescriptor(
    stageNumber: 5,
    title: 'Oven / Heat Simulation',
    shortTitle: 'Heat Sim',
    actuatorLabel: 'Heater LED + DHT11',
    description: 'Simulates controlled curing/drying stage monitored by DHT11 temperature & humidity.',
    icon: Icons.thermostat_rounded,
    switchable: true,
    supportsSpeed: false,
  ),
];

/// Maps DATABASE_SCHEMA §2.7 ack error codes to friendly explanations.
String friendlyAckErrorMessage(String code) {
  switch (code.toUpperCase()) {
    case 'NONE':
    case '':
      return 'OK';
    case 'EMERGENCY_LOCKED':
      return 'Blocked: Emergency stop is latched. Rearm the system first.';
    case 'SAFETY_LOCK_GAS':
      return 'Blocked: Gas alarm safety lock is active.';
    case 'SAFETY_LOCK_TEMP':
      return 'Blocked: High-temperature safety lock is active.';
    case 'POWER_BUDGET_UNVERIFIED':
      return 'Skipped: Simultaneous Motor A + B blocked until power budget is verified.';
    case 'STAGE_NOT_ENABLED':
      return 'This stage cannot be toggled directly.';
    case 'INVALID_COMMAND':
      return 'The ESP32 rejected the command format.';
    case 'INVALID_PARAMS':
      return 'Invalid parameter values were rejected by the ESP32.';
    case 'EXPIRED':
      return 'Command expired before the ESP32 processed it.';
    case 'DUPLICATE':
      return 'Duplicate command ID ignored by device.';
    case 'CONFLICT_CONTROL_LEASE':
      return 'Another controller (Cloud or Local) currently holds the control lease. Wait a few seconds and retry.';
    case 'SENSOR_FAULT':
      return 'Blocked: Required sensor is in fault state.';
    case 'BAD_CONFIRMATION':
      return 'Reset confirmation phrase did not match.';
    case 'UNAUTHORIZED':
      return 'Permission denied by device or database rules.';
    case 'SAFE_MODE':
      return 'ESP32 is in safe mode. Inspect alarms before starting outputs.';
    case 'BUSY':
      return 'Device command queue is busy. Retry shortly.';
    case 'REPLAY':
      return 'Local request counter was out of sync. Re-syncing automatically.';
    default:
      return 'Device error: $code';
  }
}

/// Maps Firebase Identity Toolkit REST error codes to friendly user messages.
String friendlyAuthErrorMessage(String rawCode) {
  final code = rawCode.split(':').first.trim().toUpperCase();
  switch (code) {
    case 'EMAIL_NOT_FOUND':
      return 'No account found for that email address.';
    case 'INVALID_PASSWORD':
      return 'Incorrect password. Please try again.';
    case 'INVALID_LOGIN_CREDENTIALS':
      return 'Invalid email or password.';
    case 'INVALID_EMAIL':
      return 'Please enter a valid email address.';
    case 'USER_DISABLED':
      return 'This user account has been disabled by an administrator.';
    case 'TOO_MANY_ATTEMPTS_TRY_LATER':
      return 'Too many failed attempts. Please wait a moment and try again.';
    case 'MISSING_PASSWORD':
      return 'Please enter your password.';
    case 'MISSING_EMAIL':
      return 'Please enter your email address.';
    case 'OPERATION_NOT_ALLOWED':
      return 'Email/password sign-in is not enabled in Firebase Auth.';
    case 'API_KEY_INVALID':
      return 'Invalid Firebase Web API Key. Check Settings → Firebase Configuration.';
    case 'NETWORK_ERROR':
      return 'Network unavailable. Check internet connection or use Local Wi-Fi Mode.';
    case 'TOKEN_EXPIRED':
    case 'INVALID_REFRESH_TOKEN':
    case 'USER_TOKEN_EXPIRED':
      return 'Your session expired. Please sign in again.';
    case 'RESET_PASSWORD_EXCEED_LIMIT':
      return 'Password reset limit reached. Try again later.';
    default:
      return rawCode.isEmpty
          ? 'Authentication failed. Please try again.'
          : 'Sign-in failed ($rawCode).';
  }
}

/// Human labels for alert types (DATABASE_SCHEMA §2.12 + app-side alerts).
String alertTypeTitle(String type) {
  switch (type.toUpperCase()) {
    case 'GAS_HIGH':
      return 'High Gas Level (MQ-2)';
    case 'TEMP_HIGH':
      return 'High Temperature (DHT11)';
    case 'GAS_SENSOR_FAULT':
      return 'MQ-2 Sensor Fault';
    case 'DHT_FAULT':
      return 'DHT11 Sensor Fault';
    case 'EMERGENCY_STOP':
      return 'Emergency Stop Active';
    case 'FAILSAFE':
      return 'Communication Failsafe Triggered';
    case 'MOTOR_TIMEOUT':
      return 'Motor Max-Run Timeout';
    case 'SAFE_MODE':
      return 'Device Safe Mode';
    case 'DEVICE_OFFLINE':
      return 'Device Offline';
    case 'COMMAND_TIMEOUT':
      return 'Command Acknowledgement Timeout';
    default:
      return type;
  }
}

String safetyLockLabel(String lock) {
  switch (lock.toUpperCase()) {
    case 'EMERGENCY':
      return 'Emergency Stop Latched';
    case 'GAS':
      return 'Gas Alarm Lock';
    case 'TEMP':
      return 'Temperature Alarm Lock';
    case 'SAFE_MODE':
      return 'Safe Mode Lock';
    case 'NONE':
    default:
      return 'None';
  }
}
