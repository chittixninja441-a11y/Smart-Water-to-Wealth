import '../../core/utils/command_utils.dart';
import '../../core/utils/semver.dart';

class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.sizeBytes = 0,
  });

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    return ReleaseAsset(
      name: (json['name'] ?? '').toString(),
      downloadUrl: (json['browser_download_url'] ?? '').toString(),
      sizeBytes: asInt(json['size'], 0),
    );
  }
}

class UpdateInfo {
  final String tagName;
  final SemanticVersion version;
  final String releaseNotes;
  final String htmlUrl;
  final DateTime? publishedAt;
  final List<ReleaseAsset> assets;
  final ReleaseAsset? recommendedAsset;

  const UpdateInfo({
    required this.tagName,
    required this.version,
    required this.releaseNotes,
    required this.htmlUrl,
    this.publishedAt,
    this.assets = const [],
    this.recommendedAsset,
  });

  String get downloadUrl => recommendedAsset?.downloadUrl ?? htmlUrl;

  /// Picks the matching platform release asset:
  /// - Android: ends with `.apk`
  /// - Windows: ends with `-windows-x64.zip`
  static ReleaseAsset? selectPlatformAsset(
    List<ReleaseAsset> assets, {
    required bool isAndroid,
    required bool isWindows,
  }) {
    if (isAndroid) {
      for (final asset in assets) {
        if (asset.name.toLowerCase().endsWith('.apk')) return asset;
      }
    }
    if (isWindows) {
      for (final asset in assets) {
        if (asset.name.toLowerCase().endsWith('-windows-x64.zip')) {
          return asset;
        }
      }
    }
    return null;
  }

  static UpdateInfo? fromGitHubJson(
    Map<String, dynamic> json, {
    required bool isAndroid,
    required bool isWindows,
  }) {
    final tag = (json['tag_name'] ?? '').toString().trim();
    final parsed = SemanticVersion.tryParse(tag);
    if (parsed == null) return null;

    final rawAssets = json['assets'];
    final assets = <ReleaseAsset>[];
    if (rawAssets is List) {
      for (final item in rawAssets) {
        if (item is Map) {
          final asset = ReleaseAsset.fromJson(asStringMap(item));
          if (asset.name.isNotEmpty && asset.downloadUrl.isNotEmpty) {
            assets.add(asset);
          }
        }
      }
    }

    final pubStr = (json['published_at'] ?? '').toString();
    final publishedAt = pubStr.isEmpty ? null : DateTime.tryParse(pubStr);

    return UpdateInfo(
      tagName: tag,
      version: parsed,
      releaseNotes: (json['body'] ?? '').toString(),
      htmlUrl: (json['html_url'] ?? '').toString(),
      publishedAt: publishedAt,
      assets: assets,
      recommendedAsset: selectPlatformAsset(
        assets,
        isAndroid: isAndroid,
        isWindows: isWindows,
      ),
    );
  }
}
