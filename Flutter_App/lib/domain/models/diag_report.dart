import '../../core/utils/command_utils.dart';

/// One check row inside the ESP32 Self-Run Diagnostics report (`DATABASE_SCHEMA §2.13`).
class DiagCheckItem {
  final String status; // PASS | WARN | FAIL
  final String detail;

  const DiagCheckItem({
    this.status = 'WARN',
    this.detail = 'Not run yet',
  });

  bool get isPass => status.toUpperCase() == 'PASS';
  bool get isFail => status.toUpperCase() == 'FAIL';
  bool get isWarn => !isPass && !isFail;

  factory DiagCheckItem.fromJson(Map<String, dynamic> json) {
    final rawStatus = (json['status'] ?? 'WARN').toString().toUpperCase();
    final status = (rawStatus == 'PASS' || rawStatus == 'FAIL') ? rawStatus : 'WARN';
    return DiagCheckItem(
      status: status,
      detail: (json['detail'] ?? '').toString(),
    );
  }
}

/// Complete non-moving ESP32 Self-Run Diagnostics report (`/devices/{id}/diag`).
class DiagReport {
  final int seq;
  final int tsMs;
  final int uptimeMs;
  final String overall; // PASS | WARN | FAIL
  final String source; // BOOT | COMMAND | SERIAL
  final int freeHeap;
  final String resetReason;
  final int abnormalResets;
  final bool buzzerChirped;
  final DiagCheckItem oled;
  final DiagCheckItem dht11;
  final DiagCheckItem mq2;
  final DiagCheckItem nvs;
  final DiagCheckItem network;
  final DiagCheckItem memory;
  final DiagCheckItem buzzer;
  final DiagCheckItem waterLower;
  final DiagCheckItem waterUpper;
  final DiagCheckItem l298n;
  final DiagCheckItem relays;

  const DiagReport({
    this.seq = 0,
    this.tsMs = 0,
    this.uptimeMs = 0,
    this.overall = 'WARN',
    this.source = 'BOOT',
    this.freeHeap = 0,
    this.resetReason = 'UNKNOWN',
    this.abnormalResets = 0,
    this.buzzerChirped = false,
    this.oled = const DiagCheckItem(),
    this.dht11 = const DiagCheckItem(),
    this.mq2 = const DiagCheckItem(),
    this.nvs = const DiagCheckItem(),
    this.network = const DiagCheckItem(),
    this.memory = const DiagCheckItem(),
    this.buzzer = const DiagCheckItem(),
    this.waterLower = const DiagCheckItem(),
    this.waterUpper = const DiagCheckItem(),
    this.l298n = const DiagCheckItem(),
    this.relays = const DiagCheckItem(),
  });

  bool get isPass => overall.toUpperCase() == 'PASS';
  bool get isFail => overall.toUpperCase() == 'FAIL';

  String get sourceLabel => switch (source.toUpperCase()) {
    'BOOT' => 'Boot Check',
    'COMMAND' => 'App Check',
    'SERIAL' => 'Serial CLI',
    _ => source,
  };

  int get passCount => _allChecks.where((c) => c.isPass).length;
  int get warnCount => _allChecks.where((c) => c.isWarn).length;
  int get failCount => _allChecks.where((c) => c.isFail).length;

  List<DiagCheckItem> get _allChecks => [
    oled,
    dht11,
    mq2,
    nvs,
    network,
    memory,
    buzzer,
    waterLower,
    waterUpper,
    l298n,
    relays,
  ];

  factory DiagReport.fromJson(Map<String, dynamic> json) {
    final checks = asStringMap(json['checks']);
    final rawOverall = (json['overall'] ?? 'WARN').toString().toUpperCase();
    final overall =
        (rawOverall == 'PASS' || rawOverall == 'FAIL') ? rawOverall : 'WARN';
    DiagCheckItem parseCheck(String key) {
      final raw = checks[key];
      if (raw is Map) return DiagCheckItem.fromJson(asStringMap(raw));
      return const DiagCheckItem();
    }

    return DiagReport(
      seq: asInt(json['seq'], 0),
      tsMs: asInt(json['ts'], 0),
      uptimeMs: asInt(json['uptimeMs'], 0),
      overall: overall,
      source: (json['source'] ?? 'BOOT').toString().toUpperCase(),
      freeHeap: asInt(json['freeHeap'], 0),
      resetReason: (json['resetReason'] ?? 'UNKNOWN').toString(),
      abnormalResets: asInt(json['abnormalResets'], 0),
      buzzerChirped: asBool(json['buzzerChirped'], false),
      oled: parseCheck('oled'),
      dht11: parseCheck('dht11'),
      mq2: parseCheck('mq2'),
      nvs: parseCheck('nvs'),
      network: parseCheck('network'),
      memory: parseCheck('memory'),
      buzzer: parseCheck('buzzer'),
      waterLower: parseCheck('waterLower'),
      waterUpper: parseCheck('waterUpper'),
      l298n: parseCheck('l298n'),
      relays: parseCheck('relays'),
    );
  }
}
