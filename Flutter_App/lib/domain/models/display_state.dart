import '../../core/utils/command_utils.dart';

/// OLED modes matching DATABASE_SCHEMA §2.9.
enum DisplayMode {
  auto('AUTO', 'Auto Cycle'),
  logo('LOGO', 'LCIT Logo'),
  developer('DEVELOPER', 'Developer'),
  telemetry('TELEMETRY', 'Telemetry'),
  custom('CUSTOM', 'Custom Text'),
  alerts('ALERTS', 'Alerts'),
  team('TEAM', 'Team'),
  image('IMAGE', 'Custom Image');

  final String wireValue;
  final String label;
  const DisplayMode(this.wireValue, this.label);

  static DisplayMode fromWire(String? raw) {
    switch (raw?.toUpperCase()) {
      case 'LOGO':
        return DisplayMode.logo;
      case 'DEVELOPER':
        return DisplayMode.developer;
      case 'TELEMETRY':
        return DisplayMode.telemetry;
      case 'CUSTOM':
        return DisplayMode.custom;
      case 'ALERTS':
        return DisplayMode.alerts;
      case 'TEAM':
        return DisplayMode.team;
      case 'IMAGE':
        return DisplayMode.image;
      case 'AUTO':
      default:
        return DisplayMode.auto;
    }
  }
}

/// Applied OLED display state matching DATABASE_SCHEMA §2.9.
class DisplayState {
  final DisplayMode mode;
  final String text;
  final int durationS;
  final String driver; // SH1106 | SSD1306
  final String i2cAddress; // e.g. 0x3C
  final bool detected;
  final bool hasImage;
  final String imageHash;
  final int appliedAtMs;
  final int revision;

  const DisplayState({
    this.mode = DisplayMode.auto,
    this.text = '',
    this.durationS = 0,
    this.driver = 'UNKNOWN',
    this.i2cAddress = '0x3C',
    this.detected = false,
    this.hasImage = false,
    this.imageHash = '',
    this.appliedAtMs = 0,
    this.revision = 0,
  });

  factory DisplayState.fromJson(Map<String, dynamic> json) {
    return DisplayState(
      mode: DisplayMode.fromWire(json['mode']?.toString()),
      text: (json['text'] ?? '').toString(),
      durationS: asInt(json['durationS'], 0).clamp(0, 3600),
      driver: (json['driver'] ?? 'UNKNOWN').toString().toUpperCase(),
      i2cAddress: (json['i2cAddress'] ?? '0x3C').toString(),
      detected: asBool(json['detected'], false),
      hasImage: asBool(json['hasImage'], false),
      imageHash: (json['imageHash'] ?? '').toString(),
      appliedAtMs: asInt(json['appliedAt'], 0),
      revision: asInt(json['revision'], 0),
    );
  }
}
