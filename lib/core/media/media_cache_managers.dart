import 'dart:io' as io;

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:meta/meta.dart';

import '../auth/oauth_service.dart';
import '../config/app_config.dart';
import '../network/proxy_router.dart';
import 'avatar_negative_cache.dart';
import 'dio_media_file_service.dart';
import 'persistent_cache_storage.dart';

final RegExp _bbsAvatarPathRe = RegExp(r'^/avatar/(\d+)$');
final RegExp _accountAvatarPathRe = RegExp(r'^/account/avatar/(\d+)$');
final RegExp _hepanAvatarPathRe = RegExp(
  r'/uc_server/data/avatar/(\d{3})/(\d{2})/(\d{2})/(\d{2})_avatar_',
);
final RegExp _attPreviewPathRe = RegExp(r'^/attachment-preview/(\d+)$');
final RegExp _attOrigPathRe = RegExp(r'^/attachment/(\d+)$');
final RegExp _emojiPathRe = RegExp(r'^/emoji/([^/]+)$');

/// Computes a stable, signature-independent `cacheKey` for avatar URLs so R2 /
/// EWS 4-hour presigned query parameters never bust disk cache hits.
///
/// Key space:
/// - `av:default`
/// - `av:bbs:<uid>`
/// - `av:acct:<uid>:v<ver>`
/// - `av:uc:<uid>`
String avatarCacheKeyForUrl(
  String resolvedUrl,
  AppConfig config, {
  int? authorId,
}) {
  final uri = Uri.tryParse(resolvedUrl.trim());
  if (uri == null) return resolvedUrl;

  final bbsOrigin = Uri.parse(config.normalizedBbsOrigin);
  if (DioMediaFileService.isSameOrigin(uri, bbsOrigin)) {
    final path = uri.path;
    if (path == '/avatar/default') return 'av:default';
    final bbsMatch = _bbsAvatarPathRe.firstMatch(path);
    if (bbsMatch != null) {
      return 'av:bbs:${bbsMatch.group(1)}';
    }
    final acctMatch = _accountAvatarPathRe.firstMatch(path);
    if (acctMatch != null) {
      final ver = (uri.queryParameters['v'] ?? '0').trim();
      return 'av:acct:${acctMatch.group(1)}:v${ver.isEmpty ? '0' : ver}';
    }
  }

  final hepanOrigin = Uri.parse(config.normalizedHepanOrigin);
  if (DioMediaFileService.isSameOrigin(uri, hepanOrigin)) {
    final ucMatch = _hepanAvatarPathRe.firstMatch(uri.path);
    if (ucMatch != null) {
      final digits =
          '${ucMatch.group(1)}${ucMatch.group(2)}${ucMatch.group(3)}${ucMatch.group(4)}';
      final parsedUid = int.tryParse(digits);
      if (parsedUid != null && parsedUid > 0) {
        return 'av:uc:$parsedUid';
      }
    }
    if (authorId != null && authorId > 0) {
      return 'av:uc:$authorId';
    }
  }

  return resolvedUrl;
}

/// Computes a stable, signature-independent `cacheKey` for attachment & emoji
/// media URLs.
///
/// Key space:
/// - `att:prev:<id>`
/// - `att:orig:<id>`
/// - `emoji:<key>`
String mediaCacheKeyForUrl(String resolvedUrl, AppConfig config) {
  final uri = Uri.tryParse(resolvedUrl.trim());
  if (uri == null) return resolvedUrl;

  final bbsOrigin = Uri.parse(config.normalizedBbsOrigin);
  if (DioMediaFileService.isSameOrigin(uri, bbsOrigin)) {
    final path = uri.path;
    final prevMatch = _attPreviewPathRe.firstMatch(path);
    if (prevMatch != null) {
      return 'att:prev:${prevMatch.group(1)}';
    }
    final origMatch = _attOrigPathRe.firstMatch(path);
    if (origMatch != null) {
      return 'att:orig:${origMatch.group(1)}';
    }
    final emojiMatch = _emojiPathRe.firstMatch(path);
    if (emojiMatch != null) {
      return 'emoji:${emojiMatch.group(1)}';
    }
  }

  return avatarCacheKeyForUrl(resolvedUrl, config);
}

/// Snapshot of real on-disk media cache footprint shown in Settings.
@immutable
class MediaCacheStats {
  const MediaCacheStats({
    required this.avatarBytes,
    required this.mediaBytes,
    this.avatarFileCount = 0,
    this.mediaFileCount = 0,
    this.negativeCacheEntries = 0,
  });

  static const MediaCacheStats zero = MediaCacheStats(
    avatarBytes: 0,
    mediaBytes: 0,
  );

  final int avatarBytes;
  final int mediaBytes;
  final int avatarFileCount;
  final int mediaFileCount;
  final int negativeCacheEntries;

  int get totalBytes => avatarBytes + mediaBytes;
  int get totalFileCount => avatarFileCount + mediaFileCount;

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0.0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb >= 0.1) {
      return '${mb.toStringAsFixed(1)} MB';
    }
    final kb = bytes / 1024;
    return '${kb.toStringAsFixed(0)} KB';
  }

  String get formattedTotal => formatBytes(totalBytes);
  String get formattedAvatars => formatBytes(avatarBytes);
  String get formattedMedia => formatBytes(mediaBytes);

  String get summaryText =>
      '已占用 $formattedTotal（头像 $formattedAvatars · 图片 $formattedMedia）';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MediaCacheStats &&
          other.avatarBytes == avatarBytes &&
          other.mediaBytes == mediaBytes &&
          other.avatarFileCount == avatarFileCount &&
          other.mediaFileCount == mediaFileCount &&
          other.negativeCacheEntries == negativeCacheEntries);

  @override
  int get hashCode => Object.hash(
        avatarBytes,
        mediaBytes,
        avatarFileCount,
        mediaFileCount,
        negativeCacheEntries,
      );
}

/// Shared base for [AvatarCacheManager] and [MediaCacheManager] adding real
/// disk byte accounting, leak-free full purge, orphan GC, and proxy hot-swap.
class ManagedMediaCacheManager extends CacheManager with ImageCacheManager {
  ManagedMediaCacheManager._({
    required Config config,
    required this.persistentFileSystem,
    required this.repository,
    required this.mediaFileService,
  }) : super(config);

  final PersistentCacheFileSystem persistentFileSystem;
  final CacheInfoRepository repository;
  final DioMediaFileService mediaFileService;

  void updateProxyConfig(DualProxyConfig next) {
    mediaFileService.updateProxyConfig(next);
  }

  /// True on-disk byte size of all cached files in this manager's directory.
  Future<int> computeDiskBytes() => persistentFileSystem.computeDiskBytes();

  /// True on-disk count of regular files in this manager's directory.
  Future<int> countDiskFiles() => persistentFileSystem.countDiskFiles();

  /// Clears index metadata AND physically purges all files in [rootDir],
  /// eliminating the `flutter_cache_manager 3.4.1` `cache_store.dart:177` leak.
  Future<void> clearAllAndPurgeFiles() async {
    await emptyCache();
    store.emptyMemoryCache();
    if (repository is AtomicJsonCacheInfoRepository) {
      await (repository as AtomicJsonCacheInfoRepository).flush();
    }
    await persistentFileSystem.purgeAllFiles();
  }

  /// Deletes disk files orphaned by `flutter_cache_manager`'s LRU/eviction bug.
  Future<int> runOrphanGc({
    Duration graceWindow = const Duration(seconds: 30),
  }) {
    return persistentFileSystem.runOrphanGc(
      repository,
      graceWindow: graceWindow,
    );
  }

  /// Flushes desktop JSON repository immediately (useful in tests / shutdown).
  Future<void> flushRepository() async {
    if (repository is AtomicJsonCacheInfoRepository) {
      await (repository as AtomicJsonCacheInfoRepository).flush();
    }
  }
}

/// Dedicated persistent avatar cache:
/// - Directory: `<appCacheDir>/fuckuestc_avatars_v1`
/// - `stalePeriod`: 14 days, `maxNrOfCacheObjects`: 4000
/// - `minCacheTtl`: 7 days, `concurrentFetches`: 12
class AvatarCacheManager extends ManagedMediaCacheManager {
  factory AvatarCacheManager({
    required AppConfig config,
    required OAuthService oauthService,
    required DualProxyConfig Function() readProxyConfig,
    Duration stalePeriod = defaultStalePeriod,
    int maxNrOfCacheObjects = defaultMaxObjects,
    Duration minCacheTtl = defaultMinCacheTtl,
    int concurrentFetches = defaultConcurrentFetches,
    io.Directory? cacheBaseDirOverride,
    io.Directory? repoBaseDirOverride,
    Dio? client1Dio,
    Dio? client2Dio,
    DateTime Function()? clock,
    AvatarNegativeCache? negativeCache,
  }) {
    final fs = PersistentCacheFileSystem(
      cacheKeyName,
      baseDirOverride: cacheBaseDirOverride,
    );
    final repo = createPlatformCacheRepository(
      databaseName: cacheKeyName,
      baseDirOverride: repoBaseDirOverride ?? cacheBaseDirOverride,
    );
    final service = DioMediaFileService(
      config: config,
      oauthService: oauthService,
      readProxyConfig: readProxyConfig,
      minCacheTtl: minCacheTtl,
      concurrentFetches: concurrentFetches,
      client1Dio: client1Dio,
      client2Dio: client2Dio,
      clock: clock,
      negativeCache: negativeCache,
    );
    return AvatarCacheManager._(
      config: Config(
        cacheKeyName,
        stalePeriod: stalePeriod,
        maxNrOfCacheObjects: maxNrOfCacheObjects,
        repo: repo,
        fileSystem: fs,
        fileService: service,
      ),
      persistentFileSystem: fs,
      repository: repo,
      mediaFileService: service,
    );
  }

  AvatarCacheManager._({
    required super.config,
    required super.persistentFileSystem,
    required super.repository,
    required super.mediaFileService,
  }) : super._();

  static const String cacheKeyName = 'fuckuestc_avatars_v1';
  static const Duration defaultStalePeriod = Duration(days: 14);
  static const int defaultMaxObjects = 4000;
  static const Duration defaultMinCacheTtl = Duration(days: 7);
  static const int defaultConcurrentFetches = 12;
}

/// Dedicated persistent attachment / inline media / emoji cache:
/// - Directory: `<appCacheDir>/fuckuestc_media_v1`
/// - `stalePeriod`: 30 days, `maxNrOfCacheObjects`: 800
/// - `minCacheTtl`: 7 days, `concurrentFetches`: 6
class MediaCacheManager extends ManagedMediaCacheManager {
  factory MediaCacheManager({
    required AppConfig config,
    required OAuthService oauthService,
    required DualProxyConfig Function() readProxyConfig,
    Duration stalePeriod = defaultStalePeriod,
    int maxNrOfCacheObjects = defaultMaxObjects,
    Duration minCacheTtl = defaultMinCacheTtl,
    int concurrentFetches = defaultConcurrentFetches,
    io.Directory? cacheBaseDirOverride,
    io.Directory? repoBaseDirOverride,
    Dio? client1Dio,
    Dio? client2Dio,
    DateTime Function()? clock,
    AvatarNegativeCache? negativeCache,
  }) {
    final fs = PersistentCacheFileSystem(
      cacheKeyName,
      baseDirOverride: cacheBaseDirOverride,
    );
    final repo = createPlatformCacheRepository(
      databaseName: cacheKeyName,
      baseDirOverride: repoBaseDirOverride ?? cacheBaseDirOverride,
    );
    final service = DioMediaFileService(
      config: config,
      oauthService: oauthService,
      readProxyConfig: readProxyConfig,
      minCacheTtl: minCacheTtl,
      concurrentFetches: concurrentFetches,
      client1Dio: client1Dio,
      client2Dio: client2Dio,
      clock: clock,
      negativeCache: negativeCache,
    );
    return MediaCacheManager._(
      config: Config(
        cacheKeyName,
        stalePeriod: stalePeriod,
        maxNrOfCacheObjects: maxNrOfCacheObjects,
        repo: repo,
        fileSystem: fs,
        fileService: service,
      ),
      persistentFileSystem: fs,
      repository: repo,
      mediaFileService: service,
    );
  }

  MediaCacheManager._({
    required super.config,
    required super.persistentFileSystem,
    required super.repository,
    required super.mediaFileService,
  }) : super._();

  static const String cacheKeyName = 'fuckuestc_media_v1';
  static const Duration defaultStalePeriod = Duration(days: 30);
  static const int defaultMaxObjects = 800;
  static const Duration defaultMinCacheTtl = Duration(days: 7);
  static const int defaultConcurrentFetches = 6;
}
