import '../../core/utils/command_utils.dart';

/// Persisted pairing credential for the Local LAN API (stored in secure storage).
class PairedDevice {
  final String pairId;
  final String deviceId;
  final String name;
  final String ip;
  final String fwVersion;
  final String sessionKey;
  final int counter;
  final int pairedAtMs;

  const PairedDevice({
    required this.pairId,
    required this.deviceId,
    required this.name,
    required this.ip,
    this.fwVersion = '',
    required this.sessionKey,
    this.counter = 0,
    required this.pairedAtMs,
  });

  PairedDevice copyWith({
    String? ip,
    String? name,
    String? fwVersion,
    int? counter,
  }) {
    return PairedDevice(
      pairId: pairId,
      deviceId: deviceId,
      name: name ?? this.name,
      ip: ip ?? this.ip,
      fwVersion: fwVersion ?? this.fwVersion,
      sessionKey: sessionKey,
      counter: counter ?? this.counter,
      pairedAtMs: pairedAtMs,
    );
  }

  /// Note: never include `sessionKey` in logs or UI display.
  Map<String, dynamic> toJson() => {
    'pairId': pairId,
    'deviceId': deviceId,
    'name': name,
    'ip': ip,
    'fwVersion': fwVersion,
    'sessionKey': sessionKey,
    'counter': counter,
    'pairedAtMs': pairedAtMs,
  };

  factory PairedDevice.fromJson(Map<String, dynamic> json) {
    return PairedDevice(
      pairId: (json['pairId'] ?? '').toString(),
      deviceId: (json['deviceId'] ?? '').toString(),
      name: (json['name'] ?? 'W2W ESP32').toString(),
      ip: (json['ip'] ?? '').toString(),
      fwVersion: (json['fwVersion'] ?? '').toString(),
      sessionKey: (json['sessionKey'] ?? '').toString(),
      counter: asInt(json['counter'], 0),
      pairedAtMs: asInt(json['pairedAtMs'], 0),
    );
  }
}

/// Device discovered via UDP port 4210 or manual `/api/info` probe.
class DiscoveredDevice {
  final String deviceId;
  final String ip;
  final String fwVersion;
  final String name;
  final bool paired;

  const DiscoveredDevice({
    required this.deviceId,
    required this.ip,
    this.fwVersion = '',
    this.name = 'Smart Waste-to-Wealth',
    this.paired = false,
  });

  factory DiscoveredDevice.fromJson(
    Map<String, dynamic> json, {
    String? fallbackIp,
  }) {
    return DiscoveredDevice(
      deviceId: (json['deviceId'] ?? '').toString(),
      ip: (json['ip'] ?? fallbackIp ?? '').toString(),
      fwVersion: (json['fw'] ?? json['fwVersion'] ?? '').toString(),
      name: (json['name'] ?? 'Smart Waste-to-Wealth').toString(),
      paired: asBool(json['paired'], false),
    );
  }
}
