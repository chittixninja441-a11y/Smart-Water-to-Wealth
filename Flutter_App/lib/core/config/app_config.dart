import '../utils/command_utils.dart';

/// Application-wide constants and compile-time defaults.
class AppConfig {
  AppConfig._();

  // Branding & exhibition metadata
  static const String appName = 'Smart Waste-to-Wealth';
  static const String appTagline = 'IoT Waste Valorization Console';
  static const String appVersionFallback = '1.3.1';
  static const String appBuildFallback = '11';
  static const String developerName = 'Code with Akki';
  static const String collegeName =
      'LCIT College of Commerce & Science, Bilaspur (C.G.)';
  static const String shortCollegeLabel = 'LCIT';
  static const String departmentName = 'Department of Chemistry';
  static const String courseSemester = 'M.Sc. Chemistry — 3rd Semester';
  static const String logoAssetPath = 'assets/images/lcit_logo.png';
  static const String emblemAssetPath = 'assets/images/app_emblem.png';
  static const String teamGroupPhotoPath = 'assets/images/team_group.jpg';

  static const List<String> defaultTeamMembers = [
    'Ankit Patel',
    'Sagar Lahre',
    'Ebenezer Kshitij Lakra',
    'Harsh Jaiswal',
    'MD. Kaif',
  ];

  // Exact legacy default list used solely to migrate phones that never
  // customized their team list (custom lists are never overwritten).
  static const List<String> legacyDefaultTeamMembers = [
    'Siddhika Tiwari',
    'Sagar Lahre',
    'MD. Kaif',
    'Ankit Patel',
    'Harsh Jaiswal',
    'Ebenezer Kshitij Lakra',
    'Jwala Sharma',
  ];

  static bool isLegacyDefaultTeamList(List<String> members) {
    if (members.length != legacyDefaultTeamMembers.length) return false;
    final actual = members.map((e) => e.trim()).toSet();
    final legacy = legacyDefaultTeamMembers.toSet();
    return actual.length == legacy.length && actual.containsAll(legacy);
  }

  static bool isDefaultTeamList(List<String> members) {
    if (members.length != defaultTeamMembers.length) return false;
    for (var i = 0; i < members.length; i++) {
      if (members[i].trim() != defaultTeamMembers[i]) return false;
    }
    return true;
  }

  static const String highlightedMember = 'Ankit Patel';

  // GitHub Releases update checker (unauthenticated public API)
  static const String githubRepoOwner = 'chittixninja441-a11y';
  static const String githubRepoName = 'Smart-Water-to-Wealth';
  static const String githubLatestReleaseUrl =
      'https://api.github.com/repos/$githubRepoOwner/$githubRepoName/releases/latest';
  static const String githubReleasesPageUrl =
      'https://github.com/$githubRepoOwner/$githubRepoName/releases';
  static const Duration updateCheckInterval = Duration(hours: 6);

  // Compile-time Firebase defaults (--dart-define overrides)
  static const String defaultFirebaseApiKey = String.fromEnvironment(
    'FIREBASE_API_KEY',
  );
  static const String defaultFirebaseDbUrl = String.fromEnvironment(
    'FIREBASE_DB_URL',
  );
  static const String defaultDeviceId = String.fromEnvironment(
    'W2W_DEVICE_ID',
    defaultValue: 'w2w-esp32-01',
  );
  static const String defaultFeedbackUrl = String.fromEnvironment(
    'W2W_FEEDBACK_URL',
    defaultValue: 'https://smart-waste-to-wealth.web.app/feedback/',
  );
  // Keep raw Firebase configuration fields hidden in public/exhibition builds.
  // Pass --dart-define=SHOW_FIREBASE_CONFIG=true for local admin setup builds.
  static const bool showFirebaseConfigUi = bool.fromEnvironment(
    'SHOW_FIREBASE_CONFIG',
    defaultValue: false,
  );

  // Local LAN defaults (DATABASE_SCHEMA §4)
  static const String defaultSoftApIp = '192.168.4.1';
  static const int defaultLocalPort = 80;
  static const int udpDiscoveryPort = 4210;
  static const String udpDiscoveryMessage = 'W2W_DISCOVER_V1';
  static const Duration localRequestTimeout = Duration(seconds: 5);
  static const Duration localPollInterval = Duration(seconds: 2);

  // Command & telemetry defaults (DATABASE_SCHEMA §2)
  static const int defaultCommandTtlMs = 25000;
  static const int emergencyCommandTtlMs = 30000;
  static const int maxHistoryPoints = 300;
  static const int oledMaxTextLength = 63;
  static const int oledMaxDurationS = 3600;
  static const int reconnectInitialBackoffS = 1;
  static const int reconnectMaxBackoffS = 30;
  static const int livenessTickIntervalS = 2;

  static FirebaseConfig get defaultFirebaseConfig => FirebaseConfig(
    apiKey: defaultFirebaseApiKey.trim(),
    databaseUrl: defaultFirebaseDbUrl.trim(),
    deviceId: defaultDeviceId.trim().isEmpty
        ? 'w2w-esp32-01'
        : defaultDeviceId.trim(),
  );
}

/// Immutable Firebase REST configuration (API key, RTDB URL, device ID).
class FirebaseConfig {
  final String apiKey;
  final String databaseUrl;
  final String deviceId;

  const FirebaseConfig({
    required this.apiKey,
    required this.databaseUrl,
    required this.deviceId,
  });

  bool get isConfigured =>
      apiKey.trim().isNotEmpty &&
      normalizedDatabaseUrl.isNotEmpty &&
      isValidDeviceId(deviceId.trim());

  String get normalizedDatabaseUrl {
    var url = databaseUrl.trim();
    if (url.isEmpty) return '';
    if (!url.startsWith('https://') && !url.startsWith('http://')) {
      url = 'https://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  /// Validates the config and returns a human-readable error, or null if valid.
  String? validate() {
    if (apiKey.trim().isEmpty) {
      return 'Firebase Web API Key is required.';
    }
    final url = normalizedDatabaseUrl;
    if (url.isEmpty) {
      return 'Firebase Realtime Database URL is required.';
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return 'Database URL must be a valid HTTPS URL.';
    }
    if (uri.scheme != 'https') {
      return 'Firebase Realtime Database URL must use HTTPS.';
    }
    if (!isValidDeviceId(deviceId.trim())) {
      return 'Device ID must be 3–32 chars (lowercase letters, digits, hyphens).';
    }
    return null;
  }

  FirebaseConfig copyWith({
    String? apiKey,
    String? databaseUrl,
    String? deviceId,
  }) {
    return FirebaseConfig(
      apiKey: apiKey ?? this.apiKey,
      databaseUrl: databaseUrl ?? this.databaseUrl,
      deviceId: deviceId ?? this.deviceId,
    );
  }
}
