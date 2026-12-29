import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Persistent miss stage for an author UID's avatar lookup chain.
///
/// - [bbs404]: `bbs.fuckuestc.com/avatar/<uid>` returned 404 (unarchived).
///   Skip `/avatar/<uid>` for 12 hours and try UCenter directly.
/// - [source404]: UCenter `bbs.uestc.edu.cn` also returned 404 or redirected
///   to `noavatar_*.gif`. Skip both network hops for 24 hours and serve the
///   cached `/avatar/default` silhouette with ZERO network requests.
enum AvatarMissStage {
  bbs404('bbs_404'),
  source404('source_404');

  const AvatarMissStage(this.storageKey);

  final String storageKey;

  static AvatarMissStage? fromStorageKey(String? raw) {
    for (final stage in AvatarMissStage.values) {
      if (stage.storageKey == raw) return stage;
    }
    return null;
  }
}

@immutable
class AvatarMissEntry {
  const AvatarMissEntry({
    required this.stage,
    required this.expiresAt,
  });

  final AvatarMissStage stage;
  final DateTime expiresAt;

  bool isExpiredAt(DateTime now) => !expiresAt.isAfter(now);
}

/// Persistent atomic JSON negative cache for missing avatars + short in-memory
/// backoff for transient HTTP failures (401/429/5xx/timeouts).
///
/// Lookup methods ([stageFor], [shouldSkipBbs], [shouldSkipSource]) are
/// synchronous O(1) map reads so `XAvatar.build()` never flickers or triggers
/// duplicate 404 requests across cold restarts.
class AvatarNegativeCache {
  AvatarNegativeCache({
    File? file,
    DateTime Function()? clock,
    this.persistDebounce = const Duration(seconds: 2),
    this.maxEntries = defaultMaxEntries,
  })  : _file = file,
        _clock = clock ?? _defaultUtcClock;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  static const Duration bbs404Ttl = Duration(hours: 12);
  static const Duration source404Ttl = Duration(hours: 24);
  static const Duration transientBackoffTtl = Duration(seconds: 30);
  static const int defaultMaxEntries = 10000;
  static const int _maxTransientEntries = 2000;
  static const String defaultFileName = 'avatar_neg_cache_v1.json';

  File? _file;
  final DateTime Function() _clock;
  final Duration persistDebounce;
  final int maxEntries;

  // Insertion-ordered map acting as O(1) LRU index.
  final LinkedHashMap<int, AvatarMissEntry> _entries =
      LinkedHashMap<int, AvatarMissEntry>();
  final LinkedHashMap<String, DateTime> _transientBackoff =
      LinkedHashMap<String, DateTime>();

  bool _initialized = false;
  bool _dirty = false;
  Timer? _persistTimer;
  Future<void> _writeChain = Future<void>.value();

  bool get isInitialized => _initialized;

  /// Number of currently active (non-expired) persistent negative entries.
  int get length {
    _pruneExpired();
    return _entries.length;
  }

  /// Loads persisted negative cache from disk into memory.
  ///
  /// Safe to call multiple times; degrades silently to memory-only if platform
  /// paths are unavailable (e.g. headless widget tests).
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    final file = await _resolveFile();
    if (file == null || !await file.exists()) return;

    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final entriesRaw = decoded['entries'];
      if (entriesRaw is! Map) return;

      final now = _clock();
      for (final entry in entriesRaw.entries) {
        final uid = int.tryParse(entry.key.toString());
        if (uid == null || uid <= 0) continue;
        final val = entry.value;
        if (val is! Map) continue;
        final stage = AvatarMissStage.fromStorageKey(val['stage']?.toString());
        final expMs = val['expires_at_ms'];
        if (stage == null || expMs is! int) continue;
        final expiresAt =
            DateTime.fromMillisecondsSinceEpoch(expMs, isUtc: true);
        if (!expiresAt.isAfter(now)) continue;
        _entries[uid] = AvatarMissEntry(stage: stage, expiresAt: expiresAt);
      }
      _trimToCapacity();
    } catch (_) {
      // Fail-safe recovery on corrupted negative cache file.
    }
  }

  Future<File?> _resolveFile() async {
    if (_file != null) return _file;
    try {
      final supportDir = await getApplicationSupportDirectory();
      await supportDir.create(recursive: true);
      _file = File(p.join(supportDir.path, defaultFileName));
      return _file;
    } catch (_) {
      return null;
    }
  }

  /// Synchronous O(1) lookup of active miss stage for [uid].
  AvatarMissStage? stageFor(int uid) {
    if (uid <= 0) return null;
    final entry = _entries[uid];
    if (entry == null) return null;
    if (entry.isExpiredAt(_clock())) {
      _entries.remove(uid);
      _schedulePersist();
      return null;
    }
    return entry.stage;
  }

  /// Whether `/avatar/<uid>` on `bbs.fuckuestc.com` should be skipped.
  bool shouldSkipBbs(int uid) => stageFor(uid) != null;

  /// Whether UCenter fallback on `bbs.uestc.edu.cn` should also be skipped
  /// (serving cached `/avatar/default` directly with zero network calls).
  bool shouldSkipSource(int uid) => stageFor(uid) == AvatarMissStage.source404;

  /// Checks whether [url] is in the short 30s in-memory transient backoff.
  bool isTransientBackoffActive(String url) {
    final expires = _transientBackoff[url];
    if (expires == null) return false;
    if (!expires.isAfter(_clock())) {
      _transientBackoff.remove(url);
      return false;
    }
    return true;
  }

  /// Records a 404 from `bbs.fuckuestc.com/avatar/<uid>` (12h TTL).
  ///
  /// Never downgrades an active [AvatarMissStage.source404] entry.
  void recordBbs404(int uid) {
    if (uid <= 0) return;
    final now = _clock();
    final existing = _entries[uid];
    if (existing != null &&
        existing.stage == AvatarMissStage.source404 &&
        !existing.isExpiredAt(now)) {
      return;
    }
    _entries.remove(uid);
    _entries[uid] = AvatarMissEntry(
      stage: AvatarMissStage.bbs404,
      expiresAt: now.add(bbs404Ttl),
    );
    _trimToCapacity();
    _schedulePersist();
  }

  /// Records a 404 / `noavatar` redirect from `bbs.uestc.edu.cn` (24h TTL).
  void recordSource404(int uid) {
    if (uid <= 0) return;
    final now = _clock();
    _entries.remove(uid);
    _entries[uid] = AvatarMissEntry(
      stage: AvatarMissStage.source404,
      expiresAt: now.add(source404Ttl),
    );
    _trimToCapacity();
    _schedulePersist();
  }

  /// Records a transient failure (401/429/5xx/network/timeout) in memory ONLY
  /// for 30s. NEVER persisted to disk.
  void recordTransientFailure(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _transientBackoff.remove(trimmed);
    _transientBackoff[trimmed] = _clock().add(transientBackoffTtl);
    while (_transientBackoff.length > _maxTransientEntries) {
      _transientBackoff.remove(_transientBackoff.keys.first);
    }
  }

  /// Classifies an HTTP failure on an avatar fetch:
  /// - Only confirmed HTTP 404 is persisted into negative cache.
  /// - Transient 401/429/5xx/timeouts go strictly to 30s in-memory backoff.
  void recordHttpError({
    required int? uid,
    required String url,
    required bool isBbsOrigin,
    required bool isHepanOrigin,
    int? statusCode,
  }) {
    if (statusCode == HttpStatus.notFound && uid != null && uid > 0) {
      if (isBbsOrigin) {
        recordBbs404(uid);
        return;
      }
      if (isHepanOrigin) {
        recordSource404(uid);
        return;
      }
    }
    recordTransientFailure(url);
  }

  /// Targeted invalidation for pull-to-refresh (only clears visible UIDs so
  /// known 404s across the rest of the database stay suppressed).
  Future<void> clearForUids(Iterable<int> uids) async {
    var changed = false;
    final uidStrings = <String>{};
    for (final uid in uids) {
      if (uid <= 0) continue;
      if (_entries.remove(uid) != null) {
        changed = true;
      }
      uidStrings.add('/avatar/$uid');
    }
    if (uidStrings.isNotEmpty) {
      _transientBackoff.removeWhere(
        (url, _) => uidStrings.any(url.contains),
      );
    }
    if (changed) {
      _dirty = true;
      await flush();
    }
  }

  /// Clears all persistent negative entries and transient backoffs (called on
  /// Settings "clear cache" and `signOutFuckuestc()`).
  Future<void> clearAll() async {
    _entries.clear();
    _transientBackoff.clear();
    _dirty = true;
    await flush();
  }

  void _pruneExpired() {
    final now = _clock();
    _entries.removeWhere((_, entry) => entry.isExpiredAt(now));
  }

  void _trimToCapacity() {
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void _schedulePersist() {
    _dirty = true;
    if (_initialized && _file == null) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(persistDebounce, () {
      unawaited(flush());
    });
  }

  /// Atomically flushes the negative cache JSON to disk (`.tmp` + `rename`).
  Future<void> flush() {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (!_dirty) return _writeChain;
    _dirty = false;
    _pruneExpired();

    final encodedEntries = <String, Map<String, dynamic>>{};
    for (final entry in _entries.entries) {
      encodedEntries['${entry.key}'] = <String, dynamic>{
        'stage': entry.value.stage.storageKey,
        'expires_at_ms': entry.value.expiresAt.toUtc().millisecondsSinceEpoch,
      };
    }
    final payload = jsonEncode(<String, dynamic>{
      'version': 1,
      'entries': encodedEntries,
    });

    _writeChain = _writeChain.then((_) async {
      final file = await _resolveFile();
      if (file == null) return;
      await file.parent.create(recursive: true);
      final tmp = File(
        '${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await tmp.writeAsString(payload, flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {
          // Best-effort temp cleanup.
        }
      }
    });
    return _writeChain;
  }

  void dispose() {
    _persistTimer?.cancel();
    _persistTimer = null;
  }
}
