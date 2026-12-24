import 'dart:math';

final RegExp _commandIdPattern = RegExp(r'^c[0-9]{10,14}-[0-9a-f]{8}$');
final RegExp _deviceIdPattern = RegExp(r'^[a-z0-9-]{3,32}$');
final RegExp _pinPattern = RegExp(r'^[0-9]{6,8}$');

/// Generates a command ID matching DATABASE_SCHEMA §2.5:
/// `c<epochMs>-<8 lowercase hex>` using `Random.secure()` by default.
String generateCommandId({DateTime? now, Random? random}) {
  final ts = (now ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
  final rng = random ?? Random.secure();
  final buf = StringBuffer('c$ts-');
  for (var i = 0; i < 4; i++) {
    buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buf.toString();
}

bool isValidCommandId(String id) => _commandIdPattern.hasMatch(id);

bool isValidDeviceId(String id) => _deviceIdPattern.hasMatch(id);

bool isValidPin(String pin) => _pinPattern.hasMatch(pin.trim());

/// Validates OLED custom text: <= 63 printable ASCII chars (0x20..0x7E).
bool isValidOledText(String text, {int maxLength = 63}) {
  if (text.length > maxLength) return false;
  for (final code in text.codeUnits) {
    if (code < 0x20 || code > 0x7E) return false;
  }
  return true;
}

/// Strips non-printable ASCII characters and caps length to [maxLength].
String sanitizeOledText(String text, {int maxLength = 63}) {
  final filtered = text.codeUnits
      .where((c) => c >= 0x20 && c <= 0x7E)
      .take(maxLength)
      .toList();
  return String.fromCharCodes(filtered);
}

/// Formats DateTime as HH:mm:ss (local time by default).
String formatClock(DateTime dt) {
  final h = dt.hour.toString().padLeft(2, '0');
  final m = dt.minute.toString().padLeft(2, '0');
  final s = dt.second.toString().padLeft(2, '0');
  return '$h:$m:$s';
}

/// Formats DateTime as YYYY-MM-DD HH:mm:ss.
String formatDateTime(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final mo = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$mo-$d ${formatClock(dt)}';
}

/// Formats epoch milliseconds as relative or clock text.
String formatEpochMs(int epochMs) {
  if (epochMs <= 0) return 'Not synced';
  return formatDateTime(DateTime.fromMillisecondsSinceEpoch(epochMs).toLocal());
}

/// Formats uptime milliseconds into compact human-readable form.
String formatUptime(int uptimeMs) {
  if (uptimeMs <= 0) return '0s';
  final totalSeconds = uptimeMs ~/ 1000;
  final days = totalSeconds ~/ 86400;
  final hours = (totalSeconds % 86400) ~/ 3600;
  final mins = (totalSeconds % 3600) ~/ 60;
  final secs = totalSeconds % 60;
  if (days > 0) return '${days}d ${hours}h ${mins}m';
  if (hours > 0) return '${hours}h ${mins}m ${secs}s';
  if (mins > 0) return '${mins}m ${secs}s';
  return '${secs}s';
}

/// Formats duration into MM:SS or H:MM:SS.
String formatDuration(Duration d) {
  final total = d.inSeconds.clamp(0, 864000);
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Formats byte count cleanly (B, KB, MB, GB).
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

/// Parses numeric JSON fields safely.
double? asDouble(dynamic value) {
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  if (value is String) {
    final d = double.tryParse(value);
    return (d != null && d.isFinite) ? d : null;
  }
  return null;
}

int asInt(dynamic value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.round();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

bool asBool(dynamic value, [bool fallback = false]) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    if (value.toLowerCase() == 'true' || value == '1') return true;
    if (value.toLowerCase() == 'false' || value == '0') return false;
  }
  return fallback;
}

Map<String, dynamic> asStringMap(dynamic value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  return const {};
}
