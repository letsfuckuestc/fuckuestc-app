import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth/hepan_auth_service.dart';
import 'auth/oauth_service.dart';
import 'auth/secure_vault.dart';
import 'config/app_build_info.dart';
import 'config/app_config.dart';
import 'media/media.dart';
import 'network/fuckuestc_client.dart';
import 'network/hepan_direct_client.dart';
import 'network/proxy_router.dart';
import 'share/native_share_service.dart';
import 'storage/local_store.dart';
import 'storage/reaction_sync_worker.dart';
import 'theme/x_colors.dart';
import 'update/update_installer.dart';
import 'update/update_models.dart';
import 'update/update_service.dart';

/// Application runtime configuration (origins & public OAuth client ID).
final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment();
});

/// Isolated OS-native secure storage vault (`oauth_tokens` + `hepan_direct_session`).
final secureVaultProvider = Provider<SecureVault>((ref) {
  return SecureVault();
});

/// Local non-secret cache, preferences, and durable `pending_reaction_syncs` store.
///
/// Override in `ProviderScope(overrides: [localStoreProvider.overrideWithValue(store)])`
/// at startup (after calling `FileLocalStore.openDefault()`) or in widget tests.
final localStoreProvider = Provider<LocalStore>((ref) {
  return MemoryLocalStore();
});

/// OAuth 2.0 PKCE + Device Code + singleflight refresh service (Client 1 proxy).
final oauthServiceProvider = Provider<OAuthService>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).fuckuestc;
  final service = OAuthService(
    config: ref.watch(appConfigProvider),
    vault: ref.watch(secureVaultProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.fuckuestc),
    (_, next) => service.updateProxyConfig(next),
  );
  return service;
});

/// Direct Qingshuihepan login (WebView cookie handoff + form login) & mismatch
/// guard (Client 2 direct proxy).
final hepanAuthServiceProvider = Provider<HepanAuthService>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).hepanDirect;
  final service = HepanAuthService(
    config: ref.watch(appConfigProvider),
    vault: ref.watch(secureVaultProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.hepanDirect),
    (_, next) => service.updateProxyConfig(next),
  );
  return service;
});

/// Independent dual-channel proxy configuration state.
final dualProxyConfigProvider =
    StateNotifierProvider<DualProxyConfigNotifier, DualProxyConfig>((ref) {
  return DualProxyConfigNotifier(ref.watch(localStoreProvider));
});

class DualProxyConfigNotifier extends StateNotifier<DualProxyConfig> {
  DualProxyConfigNotifier(this._store) : super(const DualProxyConfig()) {
    unawaited(_hydrate());
  }

  final LocalStore _store;
  bool _hasLocalUpdate = false;

  Future<void> _hydrate() async {
    final saved = await _store.readProxyConfig();
    if (mounted && !_hasLocalUpdate) state = saved;
  }

  Future<void> update(DualProxyConfig next) async {
    _hasLocalUpdate = true;
    state = next;
    await _store.writeProxyConfig(next);
  }
}

/// Client 1 (`FuckUESTCApiClient`): OAuth Bearer API stack for `bbs.fuckuestc.com`.
final fuckUestcClientProvider = Provider<FuckUestcClient>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).fuckuestc;
  final client = FuckUestcClient(
    config: ref.watch(appConfigProvider),
    oauthService: ref.watch(oauthServiceProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.fuckuestc),
    (_, next) => client.updateProxyConfig(next),
  );
  return client;
});

/// Client 2 (`DirectHepanClient`): host-pinned direct stack for `bbs.uestc.edu.cn`.
final hepanDirectClientProvider = Provider<HepanDirectClient>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).hepanDirect;
  final client = HepanDirectClient(
    config: ref.watch(appConfigProvider),
    vault: ref.watch(secureVaultProvider),
    authService: ref.watch(hepanAuthServiceProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.hepanDirect),
    (_, next) => client.updateProxyConfig(next),
  );
  return client;
});

/// Background exponential-backoff worker draining `pending_reaction_syncs`.
final reactionSyncWorkerProvider = Provider<ReactionSyncWorker>((ref) {
  final worker = ReactionSyncWorker(
    store: ref.watch(localStoreProvider),
    client: ref.watch(fuckUestcClientProvider),
  );
  ref.onDispose(worker.stop);
  return worker;
});

/// Optimistic direct-write + mismatch-guard + offline-sync reaction coordinator.
final reactionCoordinatorProvider = Provider<ReactionCoordinator>((ref) {
  return ReactionCoordinator(
    vault: ref.watch(secureVaultProvider),
    hepanClient: ref.watch(hepanDirectClientProvider),
    fuckUestcClient: ref.watch(fuckUestcClientProvider),
    store: ref.watch(localStoreProvider),
    syncWorker: ref.watch(reactionSyncWorkerProvider),
  );
});

/// Persisted X 3-mode theme preference (Light / Dim / Lights Out).
final xThemeModeProvider =
    StateNotifierProvider<XThemeModeNotifier, XThemeMode>((ref) {
  return XThemeModeNotifier(ref.watch(localStoreProvider));
});

class XThemeModeNotifier extends StateNotifier<XThemeMode> {
  XThemeModeNotifier(this._store) : super(XThemeMode.system) {
    unawaited(_hydrate());
  }

  final LocalStore _store;
  bool _hasLocalUpdate = false;

  Future<void> _hydrate() async {
    final saved = await _store.readThemeMode();
    if (mounted && !_hasLocalUpdate) state = saved;
  }

  Future<void> setMode(XThemeMode mode) async {
    _hasLocalUpdate = true;
    state = mode;
    await _store.writeThemeMode(mode);
  }
}

/// Persisted X 6-color accent preference.
final xAccentColorProvider =
    StateNotifierProvider<XAccentColorNotifier, XAccentColor>((ref) {
  return XAccentColorNotifier(ref.watch(localStoreProvider));
});

class XAccentColorNotifier extends StateNotifier<XAccentColor> {
  XAccentColorNotifier(this._store) : super(XAccentColor.blue) {
    unawaited(_hydrate());
  }

  final LocalStore _store;
  bool _hasLocalUpdate = false;

  Future<void> _hydrate() async {
    final saved = await _store.readAccentColor();
    if (mounted && !_hasLocalUpdate) state = saved;
  }

  Future<void> setAccent(XAccentColor accent) async {
    _hasLocalUpdate = true;
    state = accent;
    await _store.writeAccentColor(accent);
  }
}

/// Platform native installer bridge (override in headless tests).
final updateInstallerProvider = Provider<UpdateInstaller>((ref) {
  return PlatformUpdateInstaller();
});

/// Persistent atomic-JSON negative cache for missing avatars (12h `bbs404` /
/// 24h `source404`) + 30s memory-only backoff for transient failures.
///
/// Overridden in `main.dart` with a pre-initialized instance.
final avatarNegativeCacheProvider = Provider<AvatarNegativeCache>((ref) {
  final cache = AvatarNegativeCache();
  unawaited(cache.initialize());
  ref.onDispose(cache.dispose);
  return cache;
});

/// Persistent avatar disk cache (`fuckuestc_avatars_v1`, 14d / 4000 objects)
/// routed through dual-channel [DioMediaFileService] with hot proxy switching.
final avatarCacheManagerProvider = Provider<AvatarCacheManager>((ref) {
  final manager = AvatarCacheManager(
    config: ref.watch(appConfigProvider),
    oauthService: ref.watch(oauthServiceProvider),
    readProxyConfig: () => ref.read(dualProxyConfigProvider),
    negativeCache: ref.watch(avatarNegativeCacheProvider),
  );
  ref.listen<DualProxyConfig>(
    dualProxyConfigProvider,
    (_, next) => manager.updateProxyConfig(next),
  );
  ref.onDispose(() => unawaited(manager.dispose()));
  return manager;
});

/// Persistent attachment / media / emoji disk cache (`fuckuestc_media_v1`,
/// 30d / 800 objects) routed through dual-channel [DioMediaFileService].
final mediaCacheManagerProvider = Provider<MediaCacheManager>((ref) {
  final manager = MediaCacheManager(
    config: ref.watch(appConfigProvider),
    oauthService: ref.watch(oauthServiceProvider),
    readProxyConfig: () => ref.read(dualProxyConfigProvider),
  );
  ref.listen<DualProxyConfig>(
    dualProxyConfigProvider,
    (_, next) => manager.updateProxyConfig(next),
  );
  ref.onDispose(() => unawaited(manager.dispose()));
  return manager;
});

/// Throttled, concurrency-bounded avatar preheater (default + lookahead 10).
final avatarPreheaterProvider = Provider<AvatarPreheater>((ref) {
  final preheater = AvatarPreheater(
    config: ref.watch(appConfigProvider),
    avatarCacheManager: ref.watch(avatarCacheManagerProvider),
    negativeCache: ref.watch(avatarNegativeCacheProvider),
  );
  ref.onDispose(preheater.dispose);
  return preheater;
});

/// Zero-third-party-plugin native share / gallery save / clipboard / picker
/// bridge (override in widget tests with a mock implementation).
final nativeShareServiceProvider = Provider<NativeShareService>((ref) {
  return PlatformNativeShareService();
});

/// Real on-disk byte footprint of avatar + media caches shown in Settings.
final mediaCacheStatsProvider = FutureProvider<MediaCacheStats>((ref) async {
  final avatarCache = ref.watch(avatarCacheManagerProvider);
  final mediaCache = ref.watch(mediaCacheManagerProvider);
  final negativeCache = ref.watch(avatarNegativeCacheProvider);

  final results = await Future.wait<int>(<Future<int>>[
    avatarCache.computeDiskBytes(),
    mediaCache.computeDiskBytes(),
    avatarCache.countDiskFiles(),
    mediaCache.countDiskFiles(),
  ]);

  return MediaCacheStats(
    avatarBytes: results[0],
    mediaBytes: results[1],
    avatarFileCount: results[2],
    mediaFileCount: results[3],
    negativeCacheEntries: negativeCache.length,
  );
});

/// Clears all persistent avatar/media disk caches (purging real files to avoid
/// the `flutter_cache_manager 3.4.1` leak bug), resets the avatar negative
/// cache, evicts decoded images from [PaintingBinding.instance.imageCache],
/// and invalidates [mediaCacheStatsProvider].
///
/// Accepts either a Riverpod [Ref] or [WidgetRef] and returns the pre-clear
/// [MediaCacheStats] so callers can display the exact freed size in a Toast.
Future<MediaCacheStats> clearAllMediaCaches(Object ref) async {
  T readProvider<T>(ProviderListenable<T> provider) {
    if (ref is WidgetRef) return ref.read(provider);
    if (ref is Ref) return ref.read(provider);
    throw ArgumentError.value(ref, 'ref', 'Expected a Riverpod Ref or WidgetRef');
  }

  final avatarCache = readProvider(avatarCacheManagerProvider);
  final mediaCache = readProvider(mediaCacheManagerProvider);
  final negativeCache = readProvider(avatarNegativeCacheProvider);
  final preheater = readProvider(avatarPreheaterProvider);

  final beforeResults = await Future.wait<int>(<Future<int>>[
    avatarCache.computeDiskBytes(),
    mediaCache.computeDiskBytes(),
    avatarCache.countDiskFiles(),
    mediaCache.countDiskFiles(),
  ]);
  final beforeStats = MediaCacheStats(
    avatarBytes: beforeResults[0],
    mediaBytes: beforeResults[1],
    avatarFileCount: beforeResults[2],
    mediaFileCount: beforeResults[3],
    negativeCacheEntries: negativeCache.length,
  );

  preheater.reset();
  await Future.wait<void>(<Future<void>>[
    avatarCache.clearAllAndPurgeFiles(),
    mediaCache.clearAllAndPurgeFiles(),
    negativeCache.clearAll(),
  ]);

  try {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  } catch (_) {
    // Pure-Dart unit tests without a WidgetsBinding have no PaintingBinding.
  }

  if (ref is WidgetRef) {
    ref.invalidate(mediaCacheStatsProvider);
  } else if (ref is Ref) {
    ref.invalidate(mediaCacheStatsProvider);
  }

  return beforeStats;
}

/// Cross-platform in-app updater service bound to Client 1 proxy settings.
final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).fuckuestc;
  final service = AppUpdateService(
    config: ref.watch(appConfigProvider),
    installer: ref.watch(updateInstallerProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.fuckuestc),
    (_, next) => service.updateProxyConfig(next),
  );
  return service;
});

/// Reactive in-app update controller driving startup prompt & Settings screen.
final appUpdateProvider =
    StateNotifierProvider<AppUpdateNotifier, AppUpdateState>((ref) {
  return AppUpdateNotifier(
    service: ref.watch(appUpdateServiceProvider),
    store: ref.watch(localStoreProvider),
  );
});

class AppUpdateNotifier extends StateNotifier<AppUpdateState> {
  AppUpdateNotifier({
    required AppUpdateService service,
    required LocalStore store,
  })  : _service = service,
        _store = store,
        super(const AppUpdateState());

  final AppUpdateService _service;
  final LocalStore _store;
  CancelToken? _downloadCancelToken;

  /// Checks for a newer release.
  ///
  /// When [silent] is `true`, returns `true` only if an update should be
  /// proactively surfaced to the user (i.e. newer version that wasn't skipped,
  /// or a mandatory update).
  Future<bool> checkForUpdate({bool silent = false}) async {
    if (state.status == AppUpdateStatus.checking ||
        state.status == AppUpdateStatus.downloading ||
        state.status == AppUpdateStatus.verifying) {
      return false;
    }
    if (!silent) {
      state = state.copyWith(
        status: AppUpdateStatus.checking,
        clearErrorMessage: true,
        clearManualInstruction: true,
        clearManualCommand: true,
      );
    }
    try {
      final result = await _service.checkForUpdate();
      if (!mounted) return false;
      final now = DateTime.now();
      if (!result.hasUpdate) {
        state = state.copyWith(
          status: AppUpdateStatus.upToDate,
          result: result,
          checkedAt: now,
          clearErrorMessage: true,
        );
        return false;
      }

      state = state.copyWith(
        status: AppUpdateStatus.available,
        result: result,
        checkedAt: now,
        clearErrorMessage: true,
      );

      if (silent && !result.isMandatory) {
        final skipped = await _store.readSkippedUpdateVersion();
        if (skipped == result.manifest.version ||
            skipped == result.manifest.tag) {
          return false;
        }
      }
      return true;
    } catch (err) {
      if (!mounted) return false;
      if (!silent) {
        state = state.copyWith(
          status: AppUpdateStatus.error,
          errorMessage: _cleanError(err),
          checkedAt: DateTime.now(),
        );
      }
      return false;
    }
  }

  /// Returns `true` when [result] has an installable asset that satisfies
  /// [policy] (not blocked by [policy]'s date/version cutoffs and at least as
  /// new as `policy.latestVersion` / `policy.latestReleaseDate`).
  static bool isResultValidForForceUpdatePolicy(
    UpdateCheckResult? result,
    AppUpdatePolicy? policy,
  ) {
    if (result == null || result.recommendedAsset == null) {
      return false;
    }
    if (policy == null) {
      return true;
    }

    final candVer = result.manifest.version.trim();
    final candDate =
        extractIsoDate(result.manifest.publishedAt?.toUtc().toIso8601String()) ??
            '';

    if (policy.enabled) {
      if (isClientBlockedByUpdatePolicy(
        policy: policy,
        currentVersion: candVer,
        currentBuildDate: candDate,
      )) {
        return false;
      }
      if (policy.minReleaseDate.isNotEmpty && candDate.isEmpty) {
        final policyLatest = policy.latestVersion.trim();
        if (policyLatest.isEmpty) {
          return false;
        }
        final cmp = compareSemVer(candVer, policyLatest);
        if (cmp == null || cmp < 0) {
          return false;
        }
      }
    }

    final policyLatest = policy.latestVersion.trim();
    if (policyLatest.isNotEmpty) {
      final cmp = compareSemVer(candVer, policyLatest);
      if (cmp == null || cmp < 0) {
        return false;
      }
    }

    final policyLatestDate = extractIsoDate(policy.latestReleaseDate) ??
        extractIsoDate(policy.latestPublishedAt) ??
        '';
    if (policyLatestDate.isNotEmpty &&
        candDate.isNotEmpty &&
        candDate.compareTo(policyLatestDate) < 0) {
      return false;
    }

    return true;
  }

  /// Ensures release metadata satisfies [policy] (rejecting stale cached
  /// results, preferring embedded [policy] assets, then falling back to
  /// fetching a fresh `latest.json`) and starts download + install for the
  /// Server-Controlled Force-Update Gate.
  Future<void> downloadAndInstallForForceUpdate({
    AppUpdatePolicy? policy,
  }) async {
    if (state.status == AppUpdateStatus.downloading ||
        state.status == AppUpdateStatus.verifying ||
        state.status == AppUpdateStatus.installing) {
      return;
    }

    if (!isResultValidForForceUpdatePolicy(state.result, policy) &&
        policy != null) {
      final policyManifest = UpdateManifest.fromUpdatePolicy(policy);
      if (policyManifest != null && policyManifest.assets.isNotEmpty) {
        final built = await _service.buildResultFromManifest(policyManifest);
        if (!mounted) return;
        if (isResultValidForForceUpdatePolicy(built, policy)) {
          state = state.copyWith(
            status: AppUpdateStatus.available,
            result: built,
            checkedAt: DateTime.now(),
            clearErrorMessage: true,
          );
        }
      }
    }

    if (!isResultValidForForceUpdatePolicy(state.result, policy)) {
      await checkForUpdate();
      if (!mounted) return;
    }

    if (isResultValidForForceUpdatePolicy(state.result, policy)) {
      await downloadAndInstall();
    } else if (state.errorMessage == null || state.errorMessage!.isEmpty) {
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: '暂未获取到满足当前版本策略的安装包，请点击下方“浏览器打开下载页”获取最新版本。',
      );
    }
  }

  /// Downloads, SHA-256 verifies, and launches native installation for the
  /// recommended asset in the current [UpdateCheckResult].
  Future<void> downloadAndInstall() async {
    final result = state.result;
    final asset = result?.recommendedAsset;
    if (result == null || asset == null) {
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: '未找到适合当前系统的安装包，请前往 GitHub Releases 页面手动下载。',
      );
      return;
    }

    _downloadCancelToken?.cancel();
    final token = CancelToken();
    _downloadCancelToken = token;

    state = state.copyWith(
      status: AppUpdateStatus.downloading,
      receivedBytes: 0,
      totalBytes: asset.sizeBytes,
      bytesPerSecond: 0,
      downloadSourceLabel: _service.describeDownloadSource(asset.url),
      clearErrorMessage: true,
      clearManualInstruction: true,
      clearManualCommand: true,
    );

    final speedWatch = Stopwatch()..start();
    var lastSampleMs = 0;
    int? lastSampleBytes;
    var smoothedBps = 0.0;

    try {
      final verifiedFile = await _service.downloadAndVerify(
        asset: asset,
        cancelToken: token,
        onSourceChanged: (label) {
          if (!mounted) return;
          lastSampleMs = speedWatch.elapsedMilliseconds;
          lastSampleBytes = null;
          smoothedBps = 0.0;
          state = state.copyWith(
            downloadSourceLabel: label,
            bytesPerSecond: 0,
          );
        },
        onProgress: (received, total) {
          if (!mounted) return;
          final nowMs = speedWatch.elapsedMilliseconds;
          if (lastSampleBytes == null) {
            // Seed baseline from first callback so resumed .part bytes do not
            // create an artificial speed spike.
            lastSampleBytes = received;
            lastSampleMs = nowMs;
          } else {
            final dtMs = nowMs - lastSampleMs;
            if (dtMs >= 250) {
              final deltaBytes = received - lastSampleBytes!;
              if (deltaBytes >= 0) {
                final instBps = deltaBytes * 1000.0 / dtMs;
                smoothedBps = smoothedBps <= 0
                    ? instBps
                    : (smoothedBps * 0.65 + instBps * 0.35);
              }
              lastSampleMs = nowMs;
              lastSampleBytes = received;
            }
          }
          state = state.copyWith(
            status: AppUpdateStatus.downloading,
            receivedBytes: received,
            totalBytes: total,
            bytesPerSecond: smoothedBps.round(),
          );
        },
        onVerifying: () {
          if (!mounted) return;
          state = state.copyWith(
            status: AppUpdateStatus.verifying,
            bytesPerSecond: 0,
          );
        },
      );
      if (!mounted ||
          token.isCancelled ||
          !identical(_downloadCancelToken, token)) {
        return;
      }
      state = state.copyWith(
        status: AppUpdateStatus.readyToInstall,
        bytesPerSecond: 0,
        downloadedFilePath: verifiedFile.path,
      );
      await _runInstaller(asset: asset, verifiedFile: verifiedFile);
    } on DioException catch (err) {
      if (!mounted) return;
      if (CancelToken.isCancel(err)) {
        state = state.copyWith(
          status: AppUpdateStatus.available,
          receivedBytes: 0,
          bytesPerSecond: 0,
          clearErrorMessage: true,
        );
        return;
      }
      state = state.copyWith(
        status: AppUpdateStatus.error,
        bytesPerSecond: 0,
        errorMessage: '下载更新包失败，已保留已下载进度，点击重试可断点续传。',
      );
    } catch (err) {
      if (!mounted) return;
      state = state.copyWith(
        status: AppUpdateStatus.error,
        bytesPerSecond: 0,
        errorMessage: _cleanError(err),
      );
    } finally {
      speedWatch.stop();
      if (identical(_downloadCancelToken, token)) {
        _downloadCancelToken = null;
      }
    }
  }

  /// Retries native install for an already-downloaded & verified file (e.g.
  /// after granting Android's "Install unknown apps" permission).
  Future<void> retryInstallDownloaded() async {
    final asset = state.result?.recommendedAsset;
    final path = state.downloadedFilePath;
    if (asset == null || path == null || path.isEmpty) {
      await downloadAndInstall();
      return;
    }
    final file = File(path);
    if (!await file.exists()) {
      await downloadAndInstall();
      return;
    }
    await _runInstaller(asset: asset, verifiedFile: file);
  }

  Future<void> _runInstaller({
    required ReleaseAsset asset,
    required File verifiedFile,
  }) async {
    state = state.copyWith(
      status: AppUpdateStatus.installing,
      clearErrorMessage: true,
      clearManualInstruction: true,
      clearManualCommand: true,
    );
    try {
      final outcome = await _service.installVerifiedPackage(
        asset: asset,
        verifiedFile: verifiedFile,
      );
      if (!mounted) return;
      switch (outcome.kind) {
        case InstallOutcomeKind.launched:
          state = state.copyWith(
            status: AppUpdateStatus.readyToInstall,
            manualInstruction: outcome.message,
          );
        case InstallOutcomeKind.needsAndroidInstallPermission:
          state = state.copyWith(
            status: AppUpdateStatus.manualActionRequired,
            manualInstruction: outcome.message,
          );
        case InstallOutcomeKind.manualActionRequired:
          state = state.copyWith(
            status: AppUpdateStatus.manualActionRequired,
            manualInstruction: outcome.message,
            manualCommand: outcome.command,
          );
      }
    } catch (err) {
      if (!mounted) return;
      state = state.copyWith(
        status: AppUpdateStatus.error,
        errorMessage: _cleanError(err),
      );
    }
  }

  void cancelDownload() {
    _downloadCancelToken?.cancel('user_cancelled');
    _downloadCancelToken = null;
    if (state.status == AppUpdateStatus.downloading) {
      state = state.copyWith(
        status: AppUpdateStatus.available,
        receivedBytes: 0,
      );
    }
  }

  Future<void> openAndroidPermissionSettings() =>
      _service.openAndroidInstallPermissionSettings();

  Future<void> skipCurrentUpdate() async {
    final version = state.result?.manifest.version;
    if (version != null && version.isNotEmpty) {
      await _store.writeSkippedUpdateVersion(version);
    }
  }

  static String _cleanError(Object err) {
    if (err is UpdateSecurityException) return err.message;
    final raw = err.toString();
    if (raw.startsWith('Exception: ')) return raw.substring(11);
    return raw;
  }

  @override
  void dispose() {
    _downloadCancelToken?.cancel();
    super.dispose();
  }
}
