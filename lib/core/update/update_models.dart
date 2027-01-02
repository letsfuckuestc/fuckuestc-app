import 'package:meta/meta.dart';

import '../config/app_build_info.dart';
import '../models/json_helpers.dart';

/// Parsed Semantic Version (`major.minor.patch[-prerelease][+build]`).
@immutable
class AppSemVer implements Comparable<AppSemVer> {
  const AppSemVer({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = const <String>[],
  });

  final int major;
  final int minor;
  final int patch;
  final List<String> preRelease;

  bool get isPreRelease => preRelease.isNotEmpty;

  /// Parses strings like `0.2.0`, `v0.2.0`, `0.2.0-beta.1+5`.
  static AppSemVer? tryParse(String? raw) {
    if (raw == null) return null;
    var text = raw.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('v') || text.startsWith('V')) {
      text = text.substring(1).trim();
    }
    final plusIdx = text.indexOf('+');
    if (plusIdx >= 0) {
      text = text.substring(0, plusIdx);
    }
    List<String> pre = const <String>[];
    final dashIdx = text.indexOf('-');
    if (dashIdx >= 0) {
      final preRaw = text.substring(dashIdx + 1).trim();
      text = text.substring(0, dashIdx);
      if (preRaw.isNotEmpty) {
        pre = preRaw.split('.').where((s) => s.isNotEmpty).toList();
      }
    }
    final parts = text.split('.');
    if (parts.isEmpty || parts.length > 3) return null;
    final major = int.tryParse(parts[0]);
    final minor = parts.length >= 2 ? int.tryParse(parts[1]) : 0;
    final patch = parts.length >= 3 ? int.tryParse(parts[2]) : 0;
    if (major == null || minor == null || patch == null) return null;
    if (major < 0 || minor < 0 || patch < 0) return null;
    return AppSemVer(
      major: major,
      minor: minor,
      patch: patch,
      preRelease: pre,
    );
  }

  @override
  int compareTo(AppSemVer other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    // Stable release has higher precedence than a pre-release of same version.
    if (preRelease.isEmpty && other.preRelease.isEmpty) return 0;
    if (preRelease.isEmpty) return 1;
    if (other.preRelease.isEmpty) return -1;
    final len = preRelease.length < other.preRelease.length
        ? preRelease.length
        : other.preRelease.length;
    for (var i = 0; i < len; i++) {
      final a = preRelease[i];
      final b = other.preRelease[i];
      if (a == b) continue;
      final aInt = int.tryParse(a);
      final bInt = int.tryParse(b);
      if (aInt != null && bInt != null) {
        return aInt.compareTo(bInt);
      }
      if (aInt != null) return -1;
      if (bInt != null) return 1;
      return a.compareTo(b);
    }
    return preRelease.length.compareTo(other.preRelease.length);
  }

  bool operator >(AppSemVer other) => compareTo(other) > 0;
  bool operator <(AppSemVer other) => compareTo(other) < 0;
  bool operator >=(AppSemVer other) => compareTo(other) >= 0;
  bool operator <=(AppSemVer other) => compareTo(other) <= 0;

  String get canonical => preRelease.isEmpty
      ? '$major.$minor.$patch'
      : '$major.$minor.$patch-${preRelease.join('.')}';

  @override
  String toString() => canonical;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppSemVer && compareTo(other) == 0);

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, Object.hashAll(preRelease));
}

/// Platform installer target kind used to pick & execute the right update asset.
enum UpdateAssetKind {
  androidArm64('android_arm64', 'Android APK (arm64-v8a)'),
  androidUniversal('android_universal', 'Android 通用 APK'),
  windowsZip('windows_zip', 'Windows 便携更新包 (.zip)'),
  windowsMsix('windows_msix', 'Windows MSIX 安装包'),
  linuxAppImage('linux_appimage', 'Linux AppImage'),
  linuxDeb('linux_deb', 'Linux Debian 安装包 (.deb)'),
  linuxTarGz('linux_tar_gz', 'Linux 压缩包 (.tar.gz)');

  const UpdateAssetKind(this.manifestKey, this.label);

  final String manifestKey;
  final String label;

  static UpdateAssetKind? fromKey(String raw) {
    for (final kind in UpdateAssetKind.values) {
      if (kind.manifestKey == raw) return kind;
    }
    return null;
  }
}

/// A single downloadable release artifact with mandatory integrity metadata.
@immutable
class ReleaseAsset {
  const ReleaseAsset({
    required this.kind,
    required this.filename,
    required this.url,
    this.fallbackUrl,
    this.mirrorCached = false,
    this.sha256,
    this.sizeBytes = 0,
  });

  final UpdateAssetKind kind;
  final String filename;
  final String url;
  final String? fallbackUrl;
  final bool mirrorCached;
  final String? sha256;
  final int sizeBytes;

  bool get hasSha256 => sha256 != null && sha256!.length == 64;

  factory ReleaseAsset.fromJson(
    UpdateAssetKind kind,
    Map<String, dynamic> json,
  ) {
    final rawSha = jsonString(json['sha256'])?.trim().toLowerCase();
    final rawFallback = jsonString(json['fallback_url'])?.trim();
    return ReleaseAsset(
      kind: kind,
      filename: jsonStringOr(json['filename']),
      url: jsonStringOr(json['url']),
      fallbackUrl:
          (rawFallback != null && rawFallback.isNotEmpty) ? rawFallback : null,
      mirrorCached: jsonBool(json['mirror_cached']),
      sha256: (rawSha != null && rawSha.isNotEmpty) ? rawSha : null,
      sizeBytes: jsonIntOr(json['size'], 0),
    );
  }
}

/// Parsed release manifest from `latest.json` or GitHub Releases API fallback.
@immutable
class UpdateManifest {
  const UpdateManifest({
    required this.version,
    required this.tag,
    required this.releaseUrl,
    this.minSupportedVersion,
    this.publishedAt,
    this.notes = '',
    this.assets = const <UpdateAssetKind, ReleaseAsset>{},
    this.updatePolicy,
  });

  final String version;
  final String tag;
  final String releaseUrl;
  final String? minSupportedVersion;
  final DateTime? publishedAt;
  final String notes;
  final Map<UpdateAssetKind, ReleaseAsset> assets;
  final AppUpdatePolicy? updatePolicy;

  AppSemVer? get semVer => AppSemVer.tryParse(version) ?? AppSemVer.tryParse(tag);

  AppSemVer? get minSupportedSemVer => AppSemVer.tryParse(minSupportedVersion);

  /// Parses our canonical `latest.json` format generated by `release.yml`.
  factory UpdateManifest.fromManifestJson(Map<String, dynamic> json) {
    final tag = jsonStringOr(json['tag']);
    final rawVersion = jsonStringOr(json['version']);
    final version = rawVersion.isNotEmpty
        ? rawVersion
        : (tag.startsWith('v') ? tag.substring(1) : tag);

    final assetsMap = <UpdateAssetKind, ReleaseAsset>{};
    final rawAssets = jsonMap(json['assets']);
    if (rawAssets != null) {
      for (final entry in rawAssets.entries) {
        final kind = UpdateAssetKind.fromKey(entry.key);
        final itemMap = jsonMap(entry.value);
        if (kind == null || itemMap == null) continue;
        final asset = ReleaseAsset.fromJson(kind, itemMap);
        if (asset.url.isNotEmpty) {
          assetsMap[kind] = asset;
        }
      }
    }

    final rawPolicy = jsonMap(json['update_policy']);
    return UpdateManifest(
      version: version,
      tag: tag.isNotEmpty ? tag : 'v$version',
      releaseUrl: jsonStringOr(json['release_url']),
      minSupportedVersion: jsonString(json['min_supported_version']),
      publishedAt: jsonDateTime(json['published_at']),
      notes: jsonStringOr(json['notes']),
      assets: Map<UpdateAssetKind, ReleaseAsset>.unmodifiable(assetsMap),
      updatePolicy:
          rawPolicy != null ? AppUpdatePolicy.fromJson(rawPolicy) : null,
    );
  }

  /// Builds an [UpdateManifest] from the release metadata embedded in an
  /// [AppUpdatePolicy] payload (from `GET /api/app/update-policy` or HTTP `426`).
  static UpdateManifest? fromUpdatePolicy(AppUpdatePolicy policy) {
    if (policy.latestVersion.isEmpty &&
        policy.latestTag.isEmpty &&
        policy.rawAssets.isEmpty) {
      return null;
    }
    final assetsMap = <UpdateAssetKind, ReleaseAsset>{};
    for (final entry in policy.rawAssets.entries) {
      final kind = UpdateAssetKind.fromKey(entry.key);
      if (kind == null) continue;
      final asset = ReleaseAsset.fromJson(kind, entry.value);
      if (asset.url.isNotEmpty) {
        assetsMap[kind] = asset;
      }
    }
    final ver = policy.latestVersion.isNotEmpty
        ? policy.latestVersion
        : (policy.latestTag.startsWith('v')
            ? policy.latestTag.substring(1)
            : policy.latestTag);
    final tag = policy.latestTag.isNotEmpty
        ? policy.latestTag
        : (ver.isNotEmpty ? 'v$ver' : '');
    return UpdateManifest(
      version: ver,
      tag: tag,
      releaseUrl: policy.releaseUrl.isNotEmpty
          ? policy.releaseUrl
          : policy.downloadUrl,
      minSupportedVersion:
          policy.minVersion.isNotEmpty ? policy.minVersion : null,
      publishedAt: jsonDateTime(policy.latestPublishedAt) ??
          (policy.latestReleaseDate.isNotEmpty
              ? DateTime.tryParse('${policy.latestReleaseDate}T00:00:00Z')
              : null),
      notes: policy.releaseNotes,
      assets: Map<UpdateAssetKind, ReleaseAsset>.unmodifiable(assetsMap),
      updatePolicy: policy,
    );
  }

  /// Parses a standard GitHub `GET /repos/{owner}/{repo}/releases/latest` payload
  /// and optionally attaches hashes parsed from `SHA256SUMS.txt`.
  factory UpdateManifest.fromGithubReleaseJson(
    Map<String, dynamic> json, {
    Map<String, String> sha256ByFilename = const <String, String>{},
  }) {
    final tag = jsonStringOr(json['tag_name']);
    final version = tag.startsWith('v') || tag.startsWith('V')
        ? tag.substring(1)
        : tag;
    final assetsMap = <UpdateAssetKind, ReleaseAsset>{};

    for (final rawItem in jsonList(json['assets'])) {
      final item = jsonMap(rawItem);
      if (item == null) continue;
      final name = jsonStringOr(item['name']);
      final url = jsonStringOr(item['browser_download_url']);
      final size = jsonIntOr(item['size'], 0);
      if (name.isEmpty || url.isEmpty) continue;
      final kind = classifyAssetFilename(name);
      if (kind == null) continue;
      assetsMap[kind] = ReleaseAsset(
        kind: kind,
        filename: name,
        url: url,
        sha256: sha256ByFilename[name],
        sizeBytes: size,
      );
    }

    return UpdateManifest(
      version: version,
      tag: tag.isNotEmpty ? tag : 'v$version',
      releaseUrl: jsonStringOr(json['html_url']),
      publishedAt: jsonDateTime(json['published_at']),
      notes: jsonStringOr(json['body']),
      assets: Map<UpdateAssetKind, ReleaseAsset>.unmodifiable(assetsMap),
    );
  }

  /// Classifies a release artifact filename into its [UpdateAssetKind].
  static UpdateAssetKind? classifyAssetFilename(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.apk')) {
      if (lower.contains('arm64')) return UpdateAssetKind.androidArm64;
      if (lower.contains('universal') || lower.endsWith('release.apk')) {
        return UpdateAssetKind.androidUniversal;
      }
    }
    if (lower.endsWith('.appimage')) return UpdateAssetKind.linuxAppImage;
    if (lower.endsWith('.deb')) return UpdateAssetKind.linuxDeb;
    if (lower.contains('linux') && lower.endsWith('.tar.gz')) {
      return UpdateAssetKind.linuxTarGz;
    }
    if (lower.contains('windows') && lower.endsWith('.zip')) {
      return UpdateAssetKind.windowsZip;
    }
    if (lower.contains('windows') && lower.endsWith('.msix')) {
      return UpdateAssetKind.windowsMsix;
    }
    return null;
  }

  /// Parses `SHA256SUMS.txt` lines (`<64-hex>  <filename>`) into a map.
  static Map<String, String> parseSha256Sums(String rawText) {
    final out = <String, String>{};
    final lineReg = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$');
    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final match = lineReg.firstMatch(line);
      if (match == null) continue;
      final hash = match.group(1)!.toLowerCase();
      final name = match.group(2)!.trim();
      if (name.isNotEmpty) {
        out[name] = hash;
      }
    }
    return out;
  }
}

/// Result of checking the current client version against [UpdateManifest].
@immutable
class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.manifest,
    required this.hasUpdate,
    required this.isMandatory,
    this.recommendedAsset,
  });

  final String currentVersion;
  final UpdateManifest manifest;
  final bool hasUpdate;
  final bool isMandatory;
  final ReleaseAsset? recommendedAsset;
}

/// Status lifecycle of the in-app updater.
enum AppUpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  installing,
  manualActionRequired,
  error,
}

/// Immutable UI state exposed by `appUpdateProvider`.
@immutable
class AppUpdateState {
  const AppUpdateState({
    this.status = AppUpdateStatus.idle,
    this.result,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0,
    this.downloadSourceLabel,
    this.downloadedFilePath,
    this.manualInstruction,
    this.manualCommand,
    this.errorMessage,
    this.checkedAt,
  });

  final AppUpdateStatus status;
  final UpdateCheckResult? result;
  final int receivedBytes;
  final int totalBytes;
  final int bytesPerSecond;
  final String? downloadSourceLabel;
  final String? downloadedFilePath;
  final String? manualInstruction;
  final String? manualCommand;
  final String? errorMessage;
  final DateTime? checkedAt;

  bool get hasUpdate => result?.hasUpdate ?? false;
  bool get isMandatory => result?.isMandatory ?? false;

  double? get downloadProgress {
    if (totalBytes <= 0) return null;
    final ratio = receivedBytes / totalBytes;
    if (ratio < 0) return 0;
    if (ratio > 1) return 1;
    return ratio;
  }

  AppUpdateState copyWith({
    AppUpdateStatus? status,
    UpdateCheckResult? result,
    int? receivedBytes,
    int? totalBytes,
    int? bytesPerSecond,
    String? downloadSourceLabel,
    bool clearDownloadSourceLabel = false,
    String? downloadedFilePath,
    bool clearDownloadedFilePath = false,
    String? manualInstruction,
    bool clearManualInstruction = false,
    String? manualCommand,
    bool clearManualCommand = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    DateTime? checkedAt,
  }) {
    return AppUpdateState(
      status: status ?? this.status,
      result: result ?? this.result,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      downloadSourceLabel: clearDownloadSourceLabel
          ? null
          : (downloadSourceLabel ?? this.downloadSourceLabel),
      downloadedFilePath: clearDownloadedFilePath
          ? null
          : (downloadedFilePath ?? this.downloadedFilePath),
      manualInstruction: clearManualInstruction
          ? null
          : (manualInstruction ?? this.manualInstruction),
      manualCommand:
          clearManualCommand ? null : (manualCommand ?? this.manualCommand),
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      checkedAt: checkedAt ?? this.checkedAt,
    );
  }
}
