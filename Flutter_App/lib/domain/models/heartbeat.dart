import '../../core/utils/command_utils.dart';

class Heartbeat {
  final int seq;
  final int uptimeMs;
  final int ts;
  final int serverTs;
  final bool online;
  final String fw;
  final String mode;
  final int rssi;

  const Heartbeat({
    this.seq = 0,
    this.uptimeMs = 0,
    this.ts = 0,
    this.serverTs = 0,
    this.online = false,
    this.fw = '',
    this.mode = 'HYBRID',
    this.rssi = 0,
  });

  factory Heartbeat.fromJson(Map<String, dynamic> json) {
    return Heartbeat(
      seq: asInt(json['seq'], 0),
      uptimeMs: asInt(json['uptimeMs'], 0),
      ts: asInt(json['ts'], 0),
      serverTs: asInt(json['serverTs'], 0),
      online: asBool(json['online'], false),
      fw: (json['fw'] ?? '').toString(),
      mode: (json['mode'] ?? 'HYBRID').toString().toUpperCase(),
      rssi: asInt(json['rssi'], 0),
    );
  }
}

class DeviceMeta {
  final String deviceId;
  final String name;
  final String fwVersion;
  final String board;
  final String pinProfile;
  final int bootAtMs;
  final String resetReason;

  const DeviceMeta({
    this.deviceId = '',
    this.name = '',
    this.fwVersion = '',
    this.board = '',
    this.pinProfile = '',
    this.bootAtMs = 0,
    this.resetReason = '',
  });

  factory DeviceMeta.fromJson(Map<String, dynamic> json) {
    return DeviceMeta(
      deviceId: (json['deviceId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      fwVersion: (json['fwVersion'] ?? '').toString(),
      board: (json['board'] ?? '').toString(),
      pinProfile: (json['pinProfile'] ?? '').toString(),
      bootAtMs: asInt(json['bootAt'], 0),
      resetReason: (json['resetReason'] ?? '').toString(),
    );
  }
}
