import '../../core/utils/command_utils.dart';

/// Exhibition visitor feedback entry stored under `/feedback/{entryId}`.
class FeedbackEntry {
  final String id;
  final String name;
  final String role; // JUDGE | FACULTY | STUDENT | VISITOR
  final int rating; // 1..5
  final String message;
  final int createdAtMs;
  final String project;

  const FeedbackEntry({
    required this.id,
    required this.name,
    required this.role,
    required this.rating,
    required this.message,
    required this.createdAtMs,
    this.project = 'smart-waste-to-wealth',
  });

  String get roleLabel => switch (role) {
    'JUDGE' => 'Judge',
    'FACULTY' => 'Faculty',
    'STUDENT' => 'Student',
    _ => 'Visitor',
  };

  factory FeedbackEntry.fromJson(String id, Map<String, dynamic> json) {
    final rawRole = (json['role'] ?? 'VISITOR').toString().toUpperCase().trim();
    final safeRole = const {'JUDGE', 'FACULTY', 'STUDENT', 'VISITOR'}
            .contains(rawRole)
        ? rawRole
        : 'VISITOR';
    return FeedbackEntry(
      id: id,
      name: (json['name'] ?? '').toString().trim(),
      role: safeRole,
      rating: asInt(json['rating'], 5).clamp(1, 5),
      message: (json['message'] ?? '').toString().trim(),
      createdAtMs: asInt(json['createdAt'], 0),
      project: (json['project'] ?? 'smart-waste-to-wealth').toString(),
    );
  }

  static List<FeedbackEntry> listFromRtdb(dynamic raw) {
    if (raw is! Map) return const [];
    final out = <FeedbackEntry>[];
    raw.forEach((key, value) {
      if (key is String && value is Map) {
        final map = value.map((k, v) => MapEntry(k.toString(), v));
        final entry = FeedbackEntry.fromJson(key, map);
        if (entry.name.isNotEmpty || entry.message.isNotEmpty) {
          out.add(entry);
        }
      }
    });
    out.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    return List.unmodifiable(out);
  }

  /// Neutralizes spreadsheet formula injection before quoting CSV fields.
  static String _csvCell(String input) {
    var safe = input.replaceAll('\r', ' ').replaceAll('\n', ' ');
    if (safe.isNotEmpty) {
      final first = safe[0];
      if (first == '=' || first == '+' || first == '-' || first == '@' || first == '\t') {
        safe = "'$safe";
      }
    }
    return '"${safe.replaceAll('"', '""')}"';
  }

  static String toCsv(List<FeedbackEntry> entries) {
    final buf = StringBuffer('Name,Role,Rating,Message,TimestampUTC\n');
    for (final e in entries) {
      final ts = e.createdAtMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(e.createdAtMs, isUtc: true)
              .toIso8601String()
          : '';
      buf
        ..write(_csvCell(e.name))
        ..write(',')
        ..write(_csvCell(e.roleLabel))
        ..write(',')
        ..write(e.rating)
        ..write(',')
        ..write(_csvCell(e.message))
        ..write(',')
        ..write(_csvCell(ts))
        ..write('\n');
    }
    return buf.toString();
  }
}

class FeedbackSummary {
  final int total;
  final double averageRating;
  final int judges;
  final int faculty;
  final int students;
  final int visitors;

  const FeedbackSummary({
    required this.total,
    required this.averageRating,
    required this.judges,
    required this.faculty,
    required this.students,
    required this.visitors,
  });

  factory FeedbackSummary.fromEntries(List<FeedbackEntry> entries) {
    if (entries.isEmpty) {
      return const FeedbackSummary(
        total: 0,
        averageRating: 0,
        judges: 0,
        faculty: 0,
        students: 0,
        visitors: 0,
      );
    }
    var sum = 0;
    var j = 0;
    var f = 0;
    var s = 0;
    var v = 0;
    for (final e in entries) {
      sum += e.rating;
      switch (e.role) {
        case 'JUDGE':
          j++;
        case 'FACULTY':
          f++;
        case 'STUDENT':
          s++;
        default:
          v++;
      }
    }
    return FeedbackSummary(
      total: entries.length,
      averageRating: sum / entries.length,
      judges: j,
      faculty: f,
      students: s,
      visitors: v,
    );
  }
}
