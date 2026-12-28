import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../domain/models/display_state.dart';

/// Non-secret local application preferences persisted in SharedPreferences.
class AppPreferences {
  final ThemeMode themeMode;
  final ConnectionMode connectionMode;
  final FirebaseConfig firebaseConfig;
  final List<String> teamMembers;
  final bool updateCheckEnabled;
  final String lastManualIp;
  final int bandwidthTotalBytes;
  final Set<String> disabledOledModes;

  const AppPreferences({
    this.themeMode = ThemeMode.dark,
    this.connectionMode = ConnectionMode.hybrid,
    required this.firebaseConfig,
    this.teamMembers = AppConfig.defaultTeamMembers,
    this.updateCheckEnabled = true,
    this.lastManualIp = AppConfig.defaultSoftApIp,
    this.bandwidthTotalBytes = 0,
    this.disabledOledModes = const {},
  });

  bool isOledModeEnabled(DisplayMode mode) =>
      !disabledOledModes.contains(mode.wireValue);

  AppPreferences copyWith({
    ThemeMode? themeMode,
    ConnectionMode? connectionMode,
    FirebaseConfig? firebaseConfig,
    List<String>? teamMembers,
    bool? updateCheckEnabled,
    String? lastManualIp,
    int? bandwidthTotalBytes,
    Set<String>? disabledOledModes,
  }) {
    return AppPreferences(
      themeMode: themeMode ?? this.themeMode,
      connectionMode: connectionMode ?? this.connectionMode,
      firebaseConfig: firebaseConfig ?? this.firebaseConfig,
      teamMembers: teamMembers ?? this.teamMembers,
      updateCheckEnabled: updateCheckEnabled ?? this.updateCheckEnabled,
      lastManualIp: lastManualIp ?? this.lastManualIp,
      bandwidthTotalBytes: bandwidthTotalBytes ?? this.bandwidthTotalBytes,
      disabledOledModes: disabledOledModes ?? this.disabledOledModes,
    );
  }
}

class PreferencesStore {
  static const _kTheme = 'w2w_theme_mode';
  static const _kMode = 'w2w_connection_mode';
  static const _kApiKey = 'w2w_fb_api_key';
  static const _kDbUrl = 'w2w_fb_db_url';
  static const _kDeviceId = 'w2w_device_id';
  static const _kTeamMembers = 'w2w_team_members';
  static const _kUpdateEnabled = 'w2w_update_check_enabled';
  static const _kUpdateEtag = 'w2w_update_etag';
  static const _kUpdateJson = 'w2w_update_cached_json';
  static const _kLastIp = 'w2w_last_manual_ip';
  static const _kBandwidthBytes = 'w2w_bandwidth_bytes';
  static const _kDisabledOledModes = 'w2w_disabled_oled_modes';

  final SharedPreferences _prefs;

  const PreferencesStore(this._prefs);

  static Future<PreferencesStore> open() async {
    final prefs = await SharedPreferences.getInstance();
    final store = PreferencesStore(prefs);
    await store._migrateLegacyTeamIfNeeded();
    return store;
  }

  Future<void> _migrateLegacyTeamIfNeeded() async {
    final raw = _prefs.getString(_kTeamMembers);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final parsed = decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (AppConfig.isLegacyDefaultTeamList(parsed)) {
          await saveTeamMembers(AppConfig.defaultTeamMembers);
        }
      }
    } catch (_) {}
  }

  AppPreferences load() {
    final defaults = AppConfig.defaultFirebaseConfig;
    final storedKey = _prefs.getString(_kApiKey);
    final storedDb = _prefs.getString(_kDbUrl);
    final storedDev = _prefs.getString(_kDeviceId);

    final themeRaw = _prefs.getString(_kTheme) ?? 'dark';
    final themeMode = switch (themeRaw) {
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.dark,
    };

    final teamJson = _prefs.getString(_kTeamMembers);
    List<String> team = AppConfig.defaultTeamMembers;
    if (teamJson != null && teamJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(teamJson);
        if (decoded is List) {
          final parsed = decoded
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
          if (parsed.isNotEmpty) {
            team = AppConfig.isLegacyDefaultTeamList(parsed)
                ? AppConfig.defaultTeamMembers
                : parsed;
          }
        }
      } catch (_) {}
    }

    final disabledJson = _prefs.getString(_kDisabledOledModes);
    final disabledOled = <String>{};
    if (disabledJson != null && disabledJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(disabledJson);
        if (decoded is List) {
          for (final item in decoded) {
            final s = item.toString().trim().toUpperCase();
            if (s.isNotEmpty) disabledOled.add(s);
          }
        }
      } catch (_) {}
    }

    return AppPreferences(
      themeMode: themeMode,
      connectionMode: ConnectionMode.fromWire(_prefs.getString(_kMode)),
      firebaseConfig: FirebaseConfig(
        apiKey: (storedKey != null && storedKey.trim().isNotEmpty)
            ? storedKey.trim()
            : defaults.apiKey,
        databaseUrl: (storedDb != null && storedDb.trim().isNotEmpty)
            ? storedDb.trim()
            : defaults.databaseUrl,
        deviceId: (storedDev != null && storedDev.trim().isNotEmpty)
            ? storedDev.trim()
            : defaults.deviceId,
      ),
      teamMembers: team,
      updateCheckEnabled: _prefs.getBool(_kUpdateEnabled) ?? true,
      lastManualIp: _prefs.getString(_kLastIp) ?? AppConfig.defaultSoftApIp,
      bandwidthTotalBytes: _prefs.getInt(_kBandwidthBytes) ?? 0,
      disabledOledModes: Set.unmodifiable(disabledOled),
    );
  }

  Future<void> saveThemeMode(ThemeMode mode) async {
    final raw = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
      ThemeMode.dark => 'dark',
    };
    await _prefs.setString(_kTheme, raw);
  }

  Future<void> saveConnectionMode(ConnectionMode mode) =>
      _prefs.setString(_kMode, mode.wireValue);

  Future<void> saveFirebaseConfig(FirebaseConfig config) async {
    await _prefs.setString(_kApiKey, config.apiKey.trim());
    await _prefs.setString(_kDbUrl, config.databaseUrl.trim());
    await _prefs.setString(_kDeviceId, config.deviceId.trim());
  }

  Future<void> saveTeamMembers(List<String> members) =>
      _prefs.setString(_kTeamMembers, jsonEncode(members));

  Future<void> saveUpdateCheckEnabled(bool enabled) =>
      _prefs.setBool(_kUpdateEnabled, enabled);

  Future<void> saveLastManualIp(String ip) =>
      _prefs.setString(_kLastIp, ip.trim());

  Future<void> addBandwidthBytes(int delta) async {
    if (delta <= 0) return;
    final current = _prefs.getInt(_kBandwidthBytes) ?? 0;
    await _prefs.setInt(_kBandwidthBytes, current + delta);
  }

  Future<void> saveDisabledOledModes(Set<String> modes) =>
      _prefs.setString(_kDisabledOledModes, jsonEncode(modes.toList()..sort()));

  String? getUpdateEtag() => _prefs.getString(_kUpdateEtag);
  String? getCachedUpdateJson() => _prefs.getString(_kUpdateJson);

  Future<void> saveUpdateCache({String? etag, String? rawJson}) async {
    if (etag != null) await _prefs.setString(_kUpdateEtag, etag);
    if (rawJson != null) await _prefs.setString(_kUpdateJson, rawJson);
  }
}
