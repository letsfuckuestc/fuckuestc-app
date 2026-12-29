import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../config/app_config.dart';
import 'avatar_negative_cache.dart';
import 'media_cache_managers.dart';

/// Throttled, concurrency-bounded avatar preheater:
/// - Warms `/avatar/default` (`av:default`) on startup so `source404` hits
///   resolve instantaneously from disk with zero network calls.
/// - Preheats the next [lookaheadCount] (default 10) upcoming card/floor
///   avatars on list load/scroll with [throttleInterval] (180ms) and at most
///   [maxConcurrent] (4) parallel downloads.
class AvatarPreheater {
  AvatarPreheater({
    required this.config,
    required this.avatarCacheManager,
    required this.negativeCache,
    this.maxConcurrent = 4,
    this.throttleInterval = const Duration(milliseconds: 180),
    this.lookaheadCount = 10,
  });

  final AppConfig config;
  final AvatarCacheManager avatarCacheManager;
  final AvatarNegativeCache negativeCache;
  final int maxConcurrent;
  final Duration throttleInterval;
  final int lookaheadCount;

  final Queue<int> _pendingUids = Queue<int>();
  final Set<int> _queuedOrActive = <int>{};
  int _activeCount = 0;
  Timer? _throttleTimer;
  Future<void>? _defaultWarmFuture;
  bool _disposed = false;

  /// Warms `/avatar/default` once into [avatarCacheManager] (`av:default`).
  Future<void> preheatDefaultAvatar() {
    if (_disposed) return Future<void>.value();
    final existing = _defaultWarmFuture;
    if (existing != null) return existing;

    final future = () async {
      final url = config.avatarUrl(0);
      try {
        final cached = await avatarCacheManager.getFileFromCache('av:default');
        if (cached != null && cached.validTill.isAfter(DateTime.now())) {
          return;
        }
        await avatarCacheManager.getSingleFile(url, key: 'av:default');
      } catch (_) {
        // Best-effort warm-up; XAvatar still falls back cleanly offline.
      }
    }()
        .whenComplete(() {
      _defaultWarmFuture = null;
    });
    _defaultWarmFuture = future;
    return future;
  }

  /// Schedules throttled preheating for up to [lookaheadCount] UIDs starting
  /// at [startIndex] inside [authorIds].
  void preheatWindow(
    List<int?> authorIds, {
    int startIndex = 0,
    int? count,
    bool immediate = false,
  }) {
    if (_disposed || authorIds.isEmpty) return;
    final safeStart = startIndex.clamp(0, authorIds.length);
    final limit = count ?? lookaheadCount;
    final end = (safeStart + limit).clamp(safeStart, authorIds.length);
    final slice = <int>[];
    for (var i = safeStart; i < end; i++) {
      final uid = authorIds[i];
      if (uid != null && uid > 0) {
        slice.add(uid);
      }
    }
    schedulePreheatUids(slice, immediate: immediate);
  }

  /// Enqueues up to [lookaheadCount] UIDs for throttled background warming.
  void schedulePreheatUids(
    Iterable<int> uids, {
    bool immediate = false,
  }) {
    if (_disposed) return;
    var added = 0;
    for (final uid in uids) {
      if (added >= lookaheadCount) break;
      if (uid <= 0) continue;
      if (negativeCache.shouldSkipSource(uid)) continue;
      if (_queuedOrActive.contains(uid)) continue;
      _queuedOrActive.add(uid);
      _pendingUids.add(uid);
      added++;
    }
    if (_pendingUids.isEmpty) return;

    if (immediate) {
      _throttleTimer?.cancel();
      _throttleTimer = null;
      _pump();
      return;
    }

    _throttleTimer ??= Timer(throttleInterval, () {
      _throttleTimer = null;
      _pump();
    });
  }

  void _pump() {
    if (_disposed) return;
    while (_activeCount < maxConcurrent && _pendingUids.isNotEmpty) {
      final uid = _pendingUids.removeFirst();
      _activeCount++;
      unawaited(
        _warmSingleUid(uid).whenComplete(() {
          _activeCount--;
          _queuedOrActive.remove(uid);
          if (!_disposed && _pendingUids.isNotEmpty) {
            _pump();
          }
        }),
      );
    }
  }

  Future<void> _warmSingleUid(int uid) async {
    if (_disposed || negativeCache.shouldSkipSource(uid)) return;

    // Tier 1: archived `/avatar/<uid>` on bbs.fuckuestc.com
    if (!negativeCache.shouldSkipBbs(uid)) {
      final bbsUrl = config.avatarUrl(uid);
      final bbsKey = avatarCacheKeyForUrl(bbsUrl, config, authorId: uid);
      if (!negativeCache.isTransientBackoffActive(bbsUrl)) {
        try {
          final existing = await avatarCacheManager.getFileFromCache(bbsKey);
          if (existing != null && existing.validTill.isAfter(DateTime.now())) {
            return;
          }
          await avatarCacheManager.getSingleFile(bbsUrl, key: bbsKey);
          return;
        } on HttpExceptionWithStatus catch (err) {
          negativeCache.recordHttpError(
            uid: uid,
            url: bbsUrl,
            isBbsOrigin: true,
            isHepanOrigin: false,
            statusCode: err.statusCode,
          );
          if (err.statusCode != HttpStatus.notFound) {
            return; // Transient failure; do not hammer Tier 2.
          }
        } catch (_) {
          negativeCache.recordTransientFailure(bbsUrl);
          return;
        }
      }
    }

    // Tier 2: direct UCenter source avatar on bbs.uestc.edu.cn (zero creds)
    if (_disposed || negativeCache.shouldSkipSource(uid)) return;
    final ucUrl = config.hepanAvatarUrl(uid);
    if (ucUrl.isEmpty || negativeCache.isTransientBackoffActive(ucUrl)) return;
    final ucKey = avatarCacheKeyForUrl(ucUrl, config, authorId: uid);
    try {
      final existing = await avatarCacheManager.getFileFromCache(ucKey);
      if (existing != null && existing.validTill.isAfter(DateTime.now())) {
        return;
      }
      await avatarCacheManager.getSingleFile(ucUrl, key: ucKey);
    } on HttpExceptionWithStatus catch (err) {
      negativeCache.recordHttpError(
        uid: uid,
        url: ucUrl,
        isBbsOrigin: false,
        isHepanOrigin: true,
        statusCode: err.statusCode,
      );
    } catch (_) {
      negativeCache.recordTransientFailure(ucUrl);
    }
  }

  /// Clears pending work without disposing (e.g. on sign-out or cache wipe).
  void reset() {
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _pendingUids.clear();
    _queuedOrActive.clear();
  }

  void dispose() {
    _disposed = true;
    reset();
  }
}
