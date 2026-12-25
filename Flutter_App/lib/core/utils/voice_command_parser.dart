import '../../core/constants/protocol_constants.dart';

enum VoiceIntentKind {
  stageOn,
  stageOff,
  allOff,
  emergencyStop,
  stage2NotSwitchable,
  resetRefused,
  ignored,
}

class ParsedVoiceCommand {
  final VoiceIntentKind kind;
  final int? stage;
  final String rawTranscript;
  final String summary;

  const ParsedVoiceCommand({
    required this.kind,
    required this.rawTranscript,
    required this.summary,
    this.stage,
  });

  bool get shouldExecuteImmediately =>
      kind == VoiceIntentKind.stageOff ||
      kind == VoiceIntentKind.allOff ||
      kind == VoiceIntentKind.emergencyStop;

  bool get requiresConfirmation => kind == VoiceIntentKind.stageOn;

  String? get action => switch (kind) {
    VoiceIntentKind.stageOn ||
    VoiceIntentKind.stageOff => ProtocolActions.stageSet,
    VoiceIntentKind.allOff => ProtocolActions.allOff,
    VoiceIntentKind.emergencyStop => ProtocolActions.emergencyStop,
    _ => null,
  };

  Map<String, dynamic> get params => switch (kind) {
    VoiceIntentKind.stageOn => {'stage': stage, 'on': true},
    VoiceIntentKind.stageOff => {'stage': stage, 'on': false},
    VoiceIntentKind.emergencyStop => const {'reason': 'Voice emergency stop'},
    _ => const {},
  };

  int get priority => kind == VoiceIntentKind.emergencyStop ? 10 : 0;
}

/// Parses short Hindi (Devanagari / Hinglish) and English voice commands for
/// Smart Waste-to-Wealth.
///
/// Safety rules:
/// - Emergency reset / rearm is NEVER allowed by voice.
/// - Negations ("don't", "not", "mat", "nahi", "मत", "नहीं", etc.) are ignored.
/// - Stage 2 (always-on MQ-2 sensor) cannot be switched.
/// - Ambiguous utterances (both ON and OFF, multiple stages, unclear words)
///   are safely ignored.
class VoiceCommandParser {
  VoiceCommandParser._();

  static final RegExp _latinNegationRe = RegExp(
    r"\b(don't|dont|do not|never|not|no|cancel|wait|mat|nahi|nahin|na|nope|ruko)\b",
  );
  static const List<String> _hindiNegations = [
    'मत',
    'नहीं',
    'नही',
    'ना ',
    'कैंसल',
    'रद्द',
    'रुको',
  ];

  static final RegExp _resetRe = RegExp(
    r'\b(reset|rearm|re-arm|unlock|unlatch|clear emergency|hatao|hatado|kholo)\b',
  );
  static const List<String> _hindiReset = [
    'रीसेट',
    'रिसेट',
    'अनलॉक',
    'हटाओ',
    'इमरजेंसी हटाओ',
    'इमरजेंसी रीसेट',
  ];

  static final RegExp _emergencyRe = RegExp(
    r'\b(emergency\s*stop|emergency|e\s*stop|estop|aapatkalin|turant\s+band)\b',
  );
  static const List<String> _hindiEmergency = [
    'इमरजेंसी स्टॉप',
    'इमरजेंसी बंद',
    'इमरजेंसी',
    'ई स्टॉप',
    'आपातकालीन',
    'तुरंत बंद',
  ];

  static final RegExp _allOffRe = RegExp(
    r'\b(all\s+off|turn\s+off\s+all|switch\s+off\s+all|stop\s+all|everything\s+off|all\s+stop|sab\s+band|sabhi\s+band|sara\s+band|sab\s+off|sabhi\s+off)\b',
  );
  static const List<String> _hindiAllOff = [
    'सब बंद',
    'सभी बंद',
    'सारा बंद',
    'सब ऑफ',
    'सभी ऑफ',
    'ऑल ऑफ',
  ];

  static final RegExp _onRe = RegExp(
    r'\b(turn\s+on|switch\s+on|on|start|enable|activate|chalu|shuru|chalao)\b',
  );
  static const List<String> _hindiOn = [
    'चालू',
    'ऑन',
    'शुरू',
    'चलाओ',
    'स्टार्ट',
  ];

  static final RegExp _offRe = RegExp(
    r'\b(turn\s+off|switch\s+off|off|stop|disable|deactivate|shut\s+down|shutdown|band|bandh|rok|roko)\b',
  );
  static const List<String> _hindiOff = [
    'बंद',
    'ऑफ',
    'रोको',
    'रोक',
    'स्टॉप',
  ];

  static final Map<int, List<RegExp>> _stagePatterns = {
    1: [
      RegExp(r'\b(stage|step|motor)\s*(1|one|won|first|ek|a)\b'),
      RegExp(r'\b(1|one|first|ek)\s*(stage|number|no)\b'),
      RegExp(r'\bmixer\b'),
      RegExp(r'(स्टेज|चरण)\s*(1|१|एक)'),
      RegExp(r'मोटर\s*(ए|a|1|१|एक)'),
    ],
    2: [
      RegExp(r'\b(stage|step)\s*(2|two|to|too|second|do)\b'),
      RegExp(r'\b(2|two|second)\s*(stage|number|no)\b'),
      RegExp(r'\b(biogas|gas\s*sensor|mq\s*2)\b'),
      RegExp(r'(स्टेज|चरण)\s*(2|२|दो)'),
      RegExp(r'(बायोगैस|गैस\s*सेंसर)'),
    ],
    3: [
      RegExp(r'\b(stage|step)\s*(3|three|third|teen|tin)\b'),
      RegExp(r'\b(3|three|third|teen|tin)\s*(stage|number|no)\b'),
      RegExp(r'\b(water\s*pump|pump|purification)\b'),
      RegExp(r'(स्टेज|चरण)\s*(3|३|तीन)'),
      RegExp(r'(पंप|पानी\s*पंप)'),
    ],
    4: [
      RegExp(r'\b(stage|step|motor)\s*(4|four|for|fourth|char|chaar|b)\b'),
      RegExp(r'\b(4|four|fourth|char|chaar)\s*(stage|number|no)\b'),
      RegExp(r'\bbioplastic\b'),
      RegExp(r'(स्टेज|चरण)\s*(4|४|चार)'),
      RegExp(r'मोटर\s*(बी|b|4|४|चार)'),
    ],
    5: [
      RegExp(r'\b(stage|step)\s*(5|five|fifth|panch|paanch)\b'),
      RegExp(r'\b(5|five|fifth|panch|paanch)\s*(stage|number|no)\b'),
      RegExp(r'\b(heater|heat|oven|heat\s*sim)\b'),
      RegExp(r'(स्टेज|चरण)\s*(5|५|पांच|पाँच)'),
      RegExp(r'(हीटर|ओवन)'),
    ],
  };

  static String normalize(String raw) {
    return raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[\u0964\u0965.,!?;:"`~()\[\]{}\-_]+'), ' ')
        .replaceAll('’', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static bool _containsAny(String text, List<String> terms) {
    for (final t in terms) {
      if (text.contains(t)) return true;
    }
    return false;
  }

  static ParsedVoiceCommand parse(String raw) {
    final norm = normalize(raw);
    if (norm.isEmpty) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.ignored,
        rawTranscript: raw,
        summary: 'No speech recognized.',
      );
    }

    // 1. Ignore negations first (even "don't stop" or "stage 1 mat chalao").
    if (_latinNegationRe.hasMatch(norm) ||
        _containsAny('$norm ', _hindiNegations) ||
        norm == 'ना') {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.ignored,
        rawTranscript: raw,
        summary: 'Ignored negated command: "$raw"',
      );
    }

    // 2. Never allow emergency reset by voice.
    if (_resetRe.hasMatch(norm) || _containsAny(norm, _hindiReset)) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.resetRefused,
        rawTranscript: raw,
        summary:
            'Emergency reset is disabled for voice control. Use the Reset button on the Emergency tab.',
      );
    }

    // 3. Emergency stop (highest priority, immediate).
    if (_emergencyRe.hasMatch(norm) || _containsAny(norm, _hindiEmergency)) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.emergencyStop,
        rawTranscript: raw,
        summary: 'Emergency Stop',
      );
    }

    // 4. All off (immediate).
    if (_allOffRe.hasMatch(norm) || _containsAny(norm, _hindiAllOff)) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.allOff,
        rawTranscript: raw,
        summary: 'All stages OFF',
      );
    }

    // 5. Match stage number 1..5.
    final matchedStages = <int>[];
    for (final entry in _stagePatterns.entries) {
      if (entry.value.any((re) => re.hasMatch(norm))) {
        matchedStages.add(entry.key);
      }
    }

    if (matchedStages.length != 1) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.ignored,
        rawTranscript: raw,
        summary: 'Command not recognized: "$raw"',
      );
    }

    final stage = matchedStages.single;

    // 6. Stage 2 is an always-on sensor: always reply clearly, never toggle.
    if (stage == 2) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.stage2NotSwitchable,
        stage: 2,
        rawTranscript: raw,
        summary:
            'Stage 2 (Biogas MQ-2 sensor) is always on and cannot be switched.',
      );
    }

    final hasOn = _onRe.hasMatch(norm) || _containsAny(norm, _hindiOn);
    final hasOff = _offRe.hasMatch(norm) || _containsAny(norm, _hindiOff);

    if (hasOn == hasOff) {
      return ParsedVoiceCommand(
        kind: VoiceIntentKind.ignored,
        rawTranscript: raw,
        summary: 'Unclear ON/OFF command: "$raw"',
      );
    }

    return ParsedVoiceCommand(
      kind: hasOn ? VoiceIntentKind.stageOn : VoiceIntentKind.stageOff,
      stage: stage,
      rawTranscript: raw,
      summary: 'Stage $stage ${hasOn ? 'ON' : 'OFF'}',
    );
  }
}

/// Deduplicates repeated final recognition callbacks for the same utterance.
class VoiceDuplicateGuard {
  final Duration window;
  String? _lastNormalized;
  DateTime? _lastAt;

  VoiceDuplicateGuard({this.window = const Duration(seconds: 3)});

  bool accept(String rawTranscript, {DateTime? now}) {
    final norm = VoiceCommandParser.normalize(rawTranscript);
    if (norm.isEmpty) return false;
    final ts = now ?? DateTime.now();
    if (_lastNormalized == norm &&
        _lastAt != null &&
        ts.difference(_lastAt!) < window) {
      return false;
    }
    _lastNormalized = norm;
    _lastAt = ts;
    return true;
  }

  void reset() {
    _lastNormalized = null;
    _lastAt = null;
  }
}
