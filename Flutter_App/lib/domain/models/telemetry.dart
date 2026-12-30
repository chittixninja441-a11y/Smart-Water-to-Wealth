import '../../core/utils/command_utils.dart';

class GasReading {
  final int? raw;
  final double? voltage;
  final double? sensorVoltage;
  final double? pct;
  final String state; // WARMUP | NORMAL | ALARM | FAULT
  final int threshold;
  final int warmupLeftS;

  const GasReading({
    this.raw,
    this.voltage,
    this.sensorVoltage,
    this.pct,
    this.state = 'UNKNOWN',
    this.threshold = 1800,
    this.warmupLeftS = 0,
  });

  bool get isFault => state.toUpperCase() == 'FAULT' || raw == null;
  bool get isWarmup => state.toUpperCase() == 'WARMUP' && warmupLeftS > 0;
  bool get isAlarm => state.toUpperCase() == 'ALARM';

  factory GasReading.fromJson(Map<String, dynamic> json) {
    return GasReading(
      raw: json['raw'] == null ? null : asInt(json['raw']),
      voltage: asDouble(json['voltage']),
      sensorVoltage: asDouble(json['sensorVoltage']),
      pct: asDouble(json['pct']),
      state: (json['state'] ?? 'UNKNOWN').toString().toUpperCase(),
      threshold: asInt(json['threshold'], 1800),
      warmupLeftS: asInt(json['warmupLeftS'], 0),
    );
  }
}

class DhtReading {
  final double? tempC;
  final double? humidity;
  final bool ok;
  final String state; // NORMAL | ALARM | FAULT
  final double tempThresholdC;
  final int ageMs;

  const DhtReading({
    this.tempC,
    this.humidity,
    this.ok = false,
    this.state = 'UNKNOWN',
    this.tempThresholdC = 45.0,
    this.ageMs = 0,
  });

  bool get isFault => !ok || state.toUpperCase() == 'FAULT';
  bool get isAlarm => state.toUpperCase() == 'ALARM';

  factory DhtReading.fromJson(Map<String, dynamic> json) {
    return DhtReading(
      tempC: asDouble(json['tempC']),
      humidity: asDouble(json['humidity']),
      ok: asBool(json['ok'], false),
      state: (json['state'] ?? 'UNKNOWN').toString().toUpperCase(),
      tempThresholdC: asDouble(json['tempThresholdC']) ?? 45.0,
      ageMs: asInt(json['ageMs'], 0),
    );
  }
}

/// Derives simulated post-filtration water pH (5.8 raw -> 7.2 filtered) from
/// NTU when no physical pH probe is installed. Always label as SIMULATED.
double simulatedPhFromNtu(double ntu) =>
    (7.2 - ((ntu - 5.0) / 75.0) * 1.4).clamp(5.5, 7.6);

class TurbidityReading {
  final double? ntu;
  final bool simulated;
  final String source; // SIMULATION | SENSOR

  const TurbidityReading({
    this.ntu,
    this.simulated = true,
    this.source = 'SIMULATION',
  });

  bool get isSimulated => simulated || source.toUpperCase() != 'SENSOR';

  factory TurbidityReading.fromJson(Map<String, dynamic> json) {
    final source = (json['source'] ?? 'SIMULATION').toString().toUpperCase();
    return TurbidityReading(
      ntu: asDouble(json['ntu']),
      simulated: asBool(json['simulated'], source != 'SENSOR'),
      source: source,
    );
  }
}

class WaterLevelReading {
  final bool enabled;
  final int lowerPct;
  final int upperPct;
  final int lowerRaw;
  final int upperRaw;
  final int lowerOffRaw;
  final int upperOffRaw;
  final String state; // IDLE_WAIT | PUMPING | DRAIN_WAIT | LOCK_LOW_WATER | LOCK_OVERFLOW
  final bool lockLow;
  final bool lockOverflow;
  final bool lowerFault;
  final bool upperFault;

  const WaterLevelReading({
    this.enabled = false,
    this.lowerPct = 0,
    this.upperPct = 0,
    this.lowerRaw = 0,
    this.upperRaw = 0,
    this.lowerOffRaw = 0,
    this.upperOffRaw = 0,
    this.state = 'IDLE_WAIT',
    this.lockLow = false,
    this.lockOverflow = false,
    this.lowerFault = false,
    this.upperFault = false,
  });

  bool get hasFault => lowerFault || upperFault;
  bool get isLocked => lockLow || lockOverflow;

  String get stateLabel {
    if (hasFault) return 'SENSOR FAULT';
    switch (state.toUpperCase()) {
      case 'PUMPING':
        return 'PUMPING';
      case 'DRAIN_WAIT':
        return 'COOLDOWN';
      case 'LOCK_LOW_WATER':
        return 'DRY-RUN LOCK';
      case 'LOCK_OVERFLOW':
        return 'OVERFLOW LOCK';
      default:
        return 'READY';
    }
  }

  factory WaterLevelReading.fromJson(Map<String, dynamic> json) {
    return WaterLevelReading(
      enabled: asBool(json['enabled'], false),
      lowerPct: asInt(json['lowerPct'], 0).clamp(0, 100),
      upperPct: asInt(json['upperPct'], 0).clamp(0, 100),
      lowerRaw: asInt(json['lowerRaw'], 0),
      upperRaw: asInt(json['upperRaw'], 0),
      lowerOffRaw: asInt(json['lowerOffRaw'], 0),
      upperOffRaw: asInt(json['upperOffRaw'], 0),
      state: (json['state'] ?? 'IDLE_WAIT').toString().toUpperCase(),
      lockLow: asBool(json['lockLow'], false),
      lockOverflow: asBool(json['lockOverflow'], false),
      lowerFault: asBool(json['lowerFault'], false),
      upperFault: asBool(json['upperFault'], false),
    );
  }
}

class NetReading {
  final int rssi;
  final String mode;
  final String ip;
  final bool cloud;
  final bool wifi;

  const NetReading({
    this.rssi = 0,
    this.mode = 'HYBRID',
    this.ip = '',
    this.cloud = false,
    this.wifi = false,
  });

  factory NetReading.fromJson(Map<String, dynamic> json) {
    return NetReading(
      rssi: asInt(json['rssi'], 0),
      mode: (json['mode'] ?? 'HYBRID').toString().toUpperCase(),
      ip: (json['ip'] ?? '').toString(),
      cloud: asBool(json['cloud'], false),
      wifi: asBool(json['wifi'], false),
    );
  }
}

class Telemetry {
  final int seq;
  final int ts;
  final int uptimeMs;
  final GasReading gas;
  final DhtReading dht;
  final TurbidityReading turbidity;
  final WaterLevelReading waterLevel;
  final NetReading net;
  final int heap;
  final DateTime receivedAt;

  const Telemetry({
    this.seq = 0,
    this.ts = 0,
    this.uptimeMs = 0,
    this.gas = const GasReading(),
    this.dht = const DhtReading(),
    this.turbidity = const TurbidityReading(),
    this.waterLevel = const WaterLevelReading(),
    this.net = const NetReading(),
    this.heap = 0,
    required this.receivedAt,
  });

  /// Effective timestamp for charts: device NTP if valid, else local receive time.
  DateTime get chartTime =>
      ts >
          1577836800000 // 2020-01-01
      ? DateTime.fromMillisecondsSinceEpoch(ts).toLocal()
      : receivedAt;

  factory Telemetry.fromJson(
    Map<String, dynamic> json, {
    DateTime? receivedAt,
  }) {
    return Telemetry(
      seq: asInt(json['seq'], 0),
      ts: asInt(json['ts'], 0),
      uptimeMs: asInt(json['uptimeMs'], 0),
      gas: GasReading.fromJson(asStringMap(json['gas'])),
      dht: DhtReading.fromJson(asStringMap(json['dht'])),
      turbidity: TurbidityReading.fromJson(asStringMap(json['turbidity'])),
      waterLevel: WaterLevelReading.fromJson(asStringMap(json['waterLevel'])),
      net: NetReading.fromJson(asStringMap(json['net'])),
      heap: asInt(json['heap'], 0),
      receivedAt: receivedAt ?? DateTime.now(),
    );
  }
}

/// Compact sample stored in the rolling chart ring buffer (<= 300 points).
class TelemetrySample {
  final int seq;
  final DateTime timestamp;
  final double? gasRaw;
  final double? tempC;
  final double? humidity;
  final double? turbidityNtu;
  final double? lowerWaterPct;
  final double? upperWaterPct;
  final bool gasFault;
  final bool dhtFault;
  final bool turbiditySimulated;

  const TelemetrySample({
    required this.seq,
    required this.timestamp,
    this.gasRaw,
    this.tempC,
    this.humidity,
    this.turbidityNtu,
    this.lowerWaterPct,
    this.upperWaterPct,
    this.gasFault = false,
    this.dhtFault = false,
    this.turbiditySimulated = true,
  });

  factory TelemetrySample.fromTelemetry(Telemetry t) {
    return TelemetrySample(
      seq: t.seq,
      timestamp: t.chartTime,
      gasRaw: t.gas.isFault ? null : t.gas.raw?.toDouble(),
      tempC: t.dht.isFault ? null : t.dht.tempC,
      humidity: t.dht.isFault ? null : t.dht.humidity,
      turbidityNtu: t.turbidity.ntu,
      lowerWaterPct: t.waterLevel.enabled
          ? t.waterLevel.lowerPct.toDouble()
          : null,
      upperWaterPct: t.waterLevel.enabled
          ? t.waterLevel.upperPct.toDouble()
          : null,
      gasFault: t.gas.isFault,
      dhtFault: t.dht.isFault,
      turbiditySimulated: t.turbidity.isSimulated,
    );
  }
}
