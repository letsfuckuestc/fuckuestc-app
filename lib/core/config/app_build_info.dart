import 'package:meta/meta.dart';

import '../models/json_helpers.dart';

/// Build/release date baked into the app binary at compile time via
/// `--dart-define=APP_RELEASE_DATE=YYYY-MM-DD`.
const String kAppReleaseDate = String.fromEnvironment(
  'APP_RELEASE_DATE',
  defaultValue: '2027-01-02',
);

final RegExp _isoDateRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final RegExp _semVerRe = RegExp(
  r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$',
);

/// Returns `true` iff [raw] is a strict calendar-valid `YYYY-MM-DD` date.
bool isValidIsoDate(String? raw) => extractIsoDate(raw) != null &&
    (raw ?? '').trim().length == 10;

/// Extracts a calendar-valid `YYYY-MM-DD` date prefix from a date string or
/// ISO-8601 timestamp (e.g. `2027-01-02T03:00:00Z` -> `2027-01-02`).
String? extractIsoDate(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.length < 10) return null;
  final prefix = trimmed.substring(0, 10);
  final match = _isoDateRe.firstMatch(prefix);
  if (match == null) return null;
  final year = int.tryParse(match.group(1)!);
  final month = int.tryParse(match.group(2)!);
  final day = int.tryParse(match.group(3)!);
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final dt = DateTime.utc(year, month, day);
  if (dt.year != year || dt.month != month || dt.day != day) {
    return null;
  }
  return '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';
}

/// Formats `YYYY-MM-DD` into Chinese display text (`YYYY年M月D日`), or empty string.
String formatIsoDateZh(String? raw) {
  final clean = extractIsoDate(raw);
  if (clean == null) return '';
  final parts = clean.split('-');
  final year = int.parse(parts[0]);
  final month = int.parse(parts[1]);
  final day = int.parse(parts[2]);
  return '$year年$month月$day日';
}

/// Compares two 3- or 4-part SemVer strings (e.g. `0.2.17`, `0.2.17.1`,
/// `v0.2.18-beta.1+5`).
///
/// Returns `-1` when `a < b`, `0` when equal, `1` when `a > b`, or `null` if
/// either string cannot be parsed as SemVer.
int? compareSemVer(String? a, String? b) {
  final parsedA = _parseSemVer(a);
  final parsedB = _parseSemVer(b);
  if (parsedA == null || parsedB == null) return null;

  for (var i = 0; i < 4; i++) {
    final cmp = parsedA.numbers[i].compareTo(parsedB.numbers[i]);
    if (cmp != 0) return cmp < 0 ? -1 : 1;
  }

  final preA = parsedA.preRelease;
  final preB = parsedB.preRelease;
  if (preA.isEmpty && preB.isEmpty) return 0;
  if (preA.isEmpty) return 1;
  if (preB.isEmpty) return -1;

  final len = preA.length < preB.length ? preA.length : preB.length;
  for (var i = 0; i < len; i++) {
    final partA = preA[i];
    final partB = preB[i];
    if (partA == partB) continue;
    final intA = int.tryParse(partA);
    final intB = int.tryParse(partB);
    if (intA != null && intB != null) {
      return intA < intB ? -1 : 1;
    }
    if (intA != null) return -1;
    if (intB != null) return 1;
    return partA.compareTo(partB) < 0 ? -1 : 1;
  }
  if (preA.length != preB.length) {
    return preA.length < preB.length ? -1 : 1;
  }
  return 0;
}

class _ParsedSemVer {
  const _ParsedSemVer(this.numbers, this.preRelease);

  final List<int> numbers;
  final List<String> preRelease;
}

_ParsedSemVer? _parseSemVer(String? raw) {
  if (raw == null) return null;
  final text = raw.trim();
  if (text.isEmpty) return null;
  final m = _semVerRe.firstMatch(text);
  if (m == null) return null;
  final n0 = int.tryParse(m.group(1)!);
  final n1 = int.tryParse(m.group(2)!);
  final n2 = int.tryParse(m.group(3)!);
  final n3 = m.group(4) != null ? int.tryParse(m.group(4)!) : 0;
  if (n0 == null || n1 == null || n2 == null || n3 == null) return null;
  final preRaw = (m.group(5) ?? '').trim();
  final pre = preRaw.isEmpty
      ? const <String>[]
      : preRaw.split('.').where((s) => s.isNotEmpty).toList(growable: false);
  return _ParsedSemVer(<int>[n0, n1, n2, n3], pre);
}

/// Server-controlled Force-Update policy parsed from `GET /api/app/update-policy`,
/// HTTP `426 APP_UPDATE_REQUIRED`, or `latest.json` (`update_policy`).
@immutable
class AppUpdatePolicy {
  const AppUpdatePolicy({
    this.enabled = false,
    this.minReleaseDate = '',
    this.minVersion = '',
    this.message = '',
    this.updatedAt = '',
    this.latestVersion = '',
    this.latestTag = '',
    this.latestPublishedAt = '',
    this.latestReleaseDate = '',
    this.downloadUrl = '',
    this.releaseUrl = '',
    this.releaseNotes = '',
    this.rawAssets = const <String, Map<String, dynamic>>{},
    this.serverRequiresUpdate,
  });

  static const AppUpdatePolicy disabled = AppUpdatePolicy();

  final bool enabled;
  final String minReleaseDate;
  final String minVersion;
  final String message;
  final String updatedAt;
  final String latestVersion;
  final String latestTag;
  final String latestPublishedAt;
  final String latestReleaseDate;
  final String downloadUrl;
  final String releaseUrl;
  final String releaseNotes;
  final Map<String, Map<String, dynamic>> rawAssets;
  final bool? serverRequiresUpdate;

  bool get hasCutoff => minReleaseDate.isNotEmpty || minVersion.isNotEmpty;

  String get formattedCutoffDateZh => formatIsoDateZh(minReleaseDate);

  String get effectiveReasonMessage {
    final clean = message.trim();
    if (clean.isNotEmpty) return clean;
    if (minReleaseDate.isNotEmpty) {
      final zh = formattedCutoffDateZh;
      if (zh.isNotEmpty) {
        return '服务端已启用版本门禁：不允许早于 $zh 发布的版本继续使用，请立即下载并更新。';
      }
    }
    if (minVersion.isNotEmpty) {
      return '当前版本低于最低运行要求（v$minVersion），请立即下载并更新。';
    }
    return '当前客户端版本已停止支持，请立即下载并更新至最新版本。';
  }

  /// Parses either a full API envelope (`{policy: {...}, latest_version, ...}`)
  /// or a flat policy object (`{enabled, min_release_date, min_version, message}`).
  factory AppUpdatePolicy.fromJson(
    Map<String, dynamic> json, {
    bool forceBlockedHint = false,
  }) {
    final nested = jsonMap(json['policy']);
    final policyMap = nested ?? json;

    final enabled = forceBlockedHint
        ? true
        : jsonBool(policyMap['enabled']);
    final rawMinDate = jsonStringOr(policyMap['min_release_date']).trim();
    final minReleaseDate = extractIsoDate(rawMinDate) ?? '';
    final minVersion = jsonStringOr(policyMap['min_version']).trim();
    final policyMsg = jsonStringOr(policyMap['message']).trim();
    final envelopeMsg = nested != null ? jsonStringOr(json['message']).trim() : '';
    final message = policyMsg.isNotEmpty ? policyMsg : envelopeMsg;
    final updatedAt = jsonStringOr(policyMap['updated_at']).trim();

    final latestVersion = jsonStringOr(json['latest_version']).trim();
    final rawTag = jsonStringOr(json['latest_tag']).trim();
    final latestTag = rawTag.isNotEmpty
        ? rawTag
        : (latestVersion.isNotEmpty ? 'v$latestVersion' : '');
    final latestPublishedAt = jsonStringOr(json['latest_published_at']).trim();
    final latestReleaseDate = extractIsoDate(jsonStringOr(json['latest_release_date'])) ??
        extractIsoDate(latestPublishedAt) ??
        '';
    final downloadUrl = jsonStringOr(json['download_url']).trim();
    final releaseUrl = jsonStringOr(json['release_url']).trim();
    final releaseNotes = jsonStringOr(json['release_notes']);

    final assetsOut = <String, Map<String, dynamic>>{};
    final rawAssetsMap = jsonMap(json['assets']);
    if (rawAssetsMap != null) {
      for (final entry in rawAssetsMap.entries) {
        final item = jsonMap(entry.value);
        if (item != null) {
          assetsOut[entry.key] = Map<String, dynamic>.unmodifiable(item);
        }
      }
    }

    bool? serverReq;
    if (forceBlockedHint) {
      serverReq = true;
    } else if (json.containsKey('update_required') &&
        json['update_required'] != null) {
      serverReq = jsonBool(json['update_required']);
    }

    return AppUpdatePolicy(
      enabled: enabled,
      minReleaseDate: minReleaseDate,
      minVersion: minVersion,
      message: message,
      updatedAt: updatedAt,
      latestVersion: latestVersion,
      latestTag: latestTag,
      latestPublishedAt: latestPublishedAt,
      latestReleaseDate: latestReleaseDate,
      downloadUrl: downloadUrl,
      releaseUrl: releaseUrl,
      releaseNotes: releaseNotes,
      rawAssets: Map<String, Map<String, dynamic>>.unmodifiable(assetsOut),
      serverRequiresUpdate: serverReq,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AppUpdatePolicy &&
            other.enabled == enabled &&
            other.minReleaseDate == minReleaseDate &&
            other.minVersion == minVersion &&
            other.message == message &&
            other.updatedAt == updatedAt &&
            other.latestVersion == latestVersion &&
            other.latestTag == latestTag &&
            other.latestPublishedAt == latestPublishedAt &&
            other.latestReleaseDate == latestReleaseDate &&
            other.downloadUrl == downloadUrl &&
            other.releaseUrl == releaseUrl &&
            other.releaseNotes == releaseNotes &&
            other.serverRequiresUpdate == serverRequiresUpdate &&
            other.rawAssets.length == rawAssets.length);
  }

  @override
  int get hashCode => Object.hash(
        enabled,
        minReleaseDate,
        minVersion,
        message,
        updatedAt,
        latestVersion,
        latestTag,
        latestPublishedAt,
        latestReleaseDate,
        downloadUrl,
        releaseUrl,
        releaseNotes,
        serverRequiresUpdate,
        rawAssets.length,
      );
}

/// Evaluates whether the running client ([currentVersion], [currentBuildDate])
/// must be blocked by [policy].
bool isClientBlockedByUpdatePolicy({
  required AppUpdatePolicy policy,
  required String currentVersion,
  String currentBuildDate = kAppReleaseDate,
}) {
  if (!policy.enabled) return false;
  final minDate = extractIsoDate(policy.minReleaseDate) ?? '';
  final minVer = policy.minVersion.trim();
  if (minDate.isEmpty && minVer.isEmpty) return false;

  final curVer = currentVersion.trim();
  if (minVer.isNotEmpty && curVer.isNotEmpty) {
    final verCmp = compareSemVer(curVer, minVer);
    if (verCmp != null && verCmp < 0) {
      return true;
    }
  }

  if (minDate.isNotEmpty) {
    final clientDate = extractIsoDate(currentBuildDate);
    if (clientDate != null) {
      if (clientDate.compareTo(minDate) < 0) {
        return true;
      }
      return false;
    }

    // Build date missing/unparseable: mirror backend legacy fallback logic.
    if (minVer.isNotEmpty && compareSemVer(curVer, minVer) != null) {
      return false;
    }
    final latestDate = extractIsoDate(policy.latestReleaseDate) ??
        extractIsoDate(policy.latestPublishedAt);
    final latestVer = policy.latestVersion.trim();
    if (latestDate != null &&
        latestDate.compareTo(minDate) >= 0 &&
        latestVer.isNotEmpty &&
        curVer.isNotEmpty) {
      final latestCmp = compareSemVer(curVer, latestVer);
      if (latestCmp != null && latestCmp < 0) {
        return true;
      }
    }
  }

  return false;
}

/// Alias matching design specification naming.
bool isBlockedByForceUpdatePolicy({
  required AppUpdatePolicy policy,
  required String currentVersion,
  String currentBuildDate = kAppReleaseDate,
}) =>
    isClientBlockedByUpdatePolicy(
      policy: policy,
      currentVersion: currentVersion,
      currentBuildDate: currentBuildDate,
    );
