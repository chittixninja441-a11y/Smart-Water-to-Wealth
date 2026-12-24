import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/utils/command_utils.dart';
import '../../core/utils/semver.dart';
import '../../domain/models/update_info.dart';
import '../storage/preferences_store.dart';

class UpdateCheckResult {
  final String currentVersion;
  final UpdateInfo? latestRelease;
  final bool hasUpdate;
  final bool fromCache;
  final bool rateLimited;
  final String? errorMessage;
  final DateTime checkedAt;

  const UpdateCheckResult({
    required this.currentVersion,
    this.latestRelease,
    this.hasUpdate = false,
    this.fromCache = false,
    this.rateLimited = false,
    this.errorMessage,
    required this.checkedAt,
  });
}

/// Checks GitHub Releases API (unauthenticated) with ETag caching and
/// rate-limit backoff for Smart Waste-to-Wealth app updates.
class UpdateService {
  final http.Client _client;
  final PreferencesStore? _prefsStore;
  final String _endpointUrl;
  final bool _isAndroid;
  final bool _isWindows;

  DateTime? _rateLimitedUntil;

  UpdateService({
    required this._client,
    this._prefsStore,
    this._endpointUrl = AppConfig.githubLatestReleaseUrl,
    bool? isAndroid,
    bool? isWindows,
  }) : _isAndroid = isAndroid ?? Platform.isAndroid,
       _isWindows = isWindows ?? Platform.isWindows;

  Future<UpdateCheckResult> checkForUpdates({
    required String currentVersion,
    bool force = false,
  }) async {
    final now = DateTime.now();
    final currentSemver =
        SemanticVersion.tryParse(currentVersion) ??
        SemanticVersion.tryParse(AppConfig.appVersionFallback)!;

    if (!force &&
        _rateLimitedUntil != null &&
        now.isBefore(_rateLimitedUntil!)) {
      return UpdateCheckResult(
        currentVersion: currentSemver.display,
        latestRelease: _loadCachedRelease(),
        hasUpdate: isNewerAvailable(currentSemver, _loadCachedRelease()),
        fromCache: true,
        rateLimited: true,
        errorMessage: 'GitHub API rate limit reached. Try again later.',
        checkedAt: now,
      );
    }

    final headers = <String, String>{
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'SmartWasteToWealth-App/${currentSemver.display}',
    };
    final etag = _prefsStore?.getUpdateEtag();
    final cachedForEtag = _loadCachedRelease();
    if (etag != null && etag.isNotEmpty && cachedForEtag != null) {
      headers['If-None-Match'] = etag;
    }

    try {
      final res = await _client
          .get(Uri.parse(_endpointUrl), headers: headers)
          .timeout(const Duration(seconds: 10));

      if (res.statusCode == 304) {
        final cached = _loadCachedRelease();
        return UpdateCheckResult(
          currentVersion: currentSemver.display,
          latestRelease: cached,
          hasUpdate: isNewerAvailable(currentSemver, cached),
          fromCache: true,
          checkedAt: now,
        );
      }

      if (res.statusCode == 403 || res.statusCode == 429) {
        final resetHeader = res.headers['x-ratelimit-reset'];
        final resetEpochS = int.tryParse(resetHeader ?? '');
        _rateLimitedUntil = resetEpochS != null
            ? DateTime.fromMillisecondsSinceEpoch(resetEpochS * 1000)
            : now.add(const Duration(minutes: 30));
        final cached = _loadCachedRelease();
        return UpdateCheckResult(
          currentVersion: currentSemver.display,
          latestRelease: cached,
          hasUpdate: isNewerAvailable(currentSemver, cached),
          fromCache: cached != null,
          rateLimited: true,
          errorMessage:
              'Update check rate-limited by GitHub. Will retry later.',
          checkedAt: now,
        );
      }

      if (res.statusCode == 404) {
        return UpdateCheckResult(
          currentVersion: currentSemver.display,
          errorMessage: 'No published release found yet on GitHub.',
          checkedAt: now,
        );
      }

      if (res.statusCode < 200 || res.statusCode >= 300) {
        return UpdateCheckResult(
          currentVersion: currentSemver.display,
          errorMessage: 'Update check failed (HTTP ${res.statusCode}).',
          checkedAt: now,
        );
      }

      final map = asStringMap(jsonDecode(res.body));
      final info = UpdateInfo.fromGitHubJson(
        map,
        isAndroid: _isAndroid,
        isWindows: _isWindows,
      );
      if (info == null) {
        return UpdateCheckResult(
          currentVersion: currentSemver.display,
          errorMessage: 'Latest release tag could not be parsed.',
          checkedAt: now,
        );
      }

      final newEtag = res.headers['etag'];
      await _prefsStore?.saveUpdateCache(etag: newEtag, rawJson: res.body);

      return UpdateCheckResult(
        currentVersion: currentSemver.display,
        latestRelease: info,
        hasUpdate: isNewerAvailable(currentSemver, info),
        checkedAt: now,
      );
    } catch (_) {
      final cached = _loadCachedRelease();
      return UpdateCheckResult(
        currentVersion: currentSemver.display,
        latestRelease: cached,
        hasUpdate: isNewerAvailable(currentSemver, cached),
        fromCache: cached != null,
        errorMessage: 'Could not reach GitHub Releases (offline?).',
        checkedAt: now,
      );
    }
  }

  /// Compares semantic versions and returns true iff [release] is strictly newer.
  static bool isNewerAvailable(SemanticVersion current, UpdateInfo? release) {
    if (release == null) return false;
    return release.version.isNewerThan(current);
  }

  UpdateInfo? _loadCachedRelease() {
    final raw = _prefsStore?.getCachedUpdateJson();
    if (raw == null || raw.isEmpty) return null;
    try {
      return UpdateInfo.fromGitHubJson(
        asStringMap(jsonDecode(raw)),
        isAndroid: _isAndroid,
        isWindows: _isWindows,
      );
    } catch (_) {
      return null;
    }
  }
}
