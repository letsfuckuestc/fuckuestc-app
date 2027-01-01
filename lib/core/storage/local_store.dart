import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/feed_models.dart';
import '../models/json_helpers.dart';
import '../models/thread_models.dart';
import '../network/proxy_router.dart';
import '../theme/x_colors.dart';

/// Durable offline compensation record for `POST /api/bbs/reactions/sync`.
///
/// Contains ZERO credentials — only public post IDs, reaction state, and counts.
@immutable
class PendingReactionSync {
  const PendingReactionSync({
    required this.threadId,
    required this.sourcePostId,
    required this.reaction,
    this.supportCount,
    this.opposeCount,
    this.attempts = 0,
    this.revision = 0,
    this.userId,
    this.boundBbsUid,
    required this.createdAt,
    required this.nextAttemptAt,
    this.lastError,
  });

  final int threadId;
  final String sourcePostId;

  /// `'support'`, `'against'`, or `null` (cancelled).
  final String? reaction;
  final int? supportCount;
  final int? opposeCount;
  final int attempts;

  /// Monotonic operation revision preventing stale worker completions from
  /// deleting or overwriting a newer reaction toggle on the same post.
  final int revision;

  /// Optional FuckUESTC user ID and bound Hepan UID to prevent cross-account
  /// replay after account switches.
  final int? userId;
  final int? boundBbsUid;

  final DateTime createdAt;
  final DateTime nextAttemptAt;
  final String? lastError;

  String get dedupeKey {
    final u = userId != null ? '$userId' : '_';
    final b = boundBbsUid != null ? '$boundBbsUid' : '_';
    return '$u:$b:$threadId:$sourcePostId';
  }

  static String buildDedupeKey({
    required int threadId,
    required String sourcePostId,
    int? userId,
    int? boundBbsUid,
  }) {
    final u = userId != null ? '$userId' : '_';
    final b = boundBbsUid != null ? '$boundBbsUid' : '_';
    return '$u:$b:$threadId:$sourcePostId';
  }

  factory PendingReactionSync.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc();
    return PendingReactionSync(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonStringOr(json['source_post_id']),
      reaction: jsonString(json['reaction']),
      supportCount: jsonInt(json['support_count']),
      opposeCount: jsonInt(json['oppose_count']),
      attempts: jsonIntOr(json['attempts'], 0),
      revision: jsonIntOr(json['revision'], 0),
      userId: jsonInt(json['user_id']),
      boundBbsUid: jsonInt(json['bound_bbs_uid']),
      createdAt: jsonDateTime(json['created_at']) ?? now,
      nextAttemptAt: jsonDateTime(json['next_attempt_at']) ?? now,
      lastError: jsonString(json['last_error']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'source_post_id': sourcePostId,
        'reaction': reaction,
        'support_count': supportCount,
        'oppose_count': opposeCount,
        'attempts': attempts,
        if (revision > 0) 'revision': revision,
        if (userId != null) 'user_id': userId,
        if (boundBbsUid != null) 'bound_bbs_uid': boundBbsUid,
        'created_at': createdAt.toUtc().toIso8601String(),
        'next_attempt_at': nextAttemptAt.toUtc().toIso8601String(),
        if (lastError != null) 'last_error': lastError,
      };

  PendingReactionSync copyWith({
    int? threadId,
    String? sourcePostId,
    String? reaction,
    bool clearReaction = false,
    int? supportCount,
    int? opposeCount,
    int? attempts,
    int? revision,
    int? userId,
    int? boundBbsUid,
    DateTime? createdAt,
    DateTime? nextAttemptAt,
    String? lastError,
    bool clearLastError = false,
  }) {
    return PendingReactionSync(
      threadId: threadId ?? this.threadId,
      sourcePostId: sourcePostId ?? this.sourcePostId,
      reaction: clearReaction ? null : (reaction ?? this.reaction),
      supportCount: supportCount ?? this.supportCount,
      opposeCount: opposeCount ?? this.opposeCount,
      attempts: attempts ?? this.attempts,
      revision: revision ?? this.revision,
      userId: userId ?? this.userId,
      boundBbsUid: boundBbsUid ?? this.boundBbsUid,
      createdAt: createdAt ?? this.createdAt,
      nextAttemptAt: nextAttemptAt ?? this.nextAttemptAt,
      lastError: clearLastError ? null : (lastError ?? this.lastError),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PendingReactionSync &&
          other.threadId == threadId &&
          other.sourcePostId == sourcePostId &&
          other.reaction == reaction &&
          other.supportCount == supportCount &&
          other.opposeCount == opposeCount &&
          other.attempts == attempts &&
          other.revision == revision &&
          other.userId == userId &&
          other.boundBbsUid == boundBbsUid &&
          other.createdAt == createdAt &&
          other.nextAttemptAt == nextAttemptAt &&
          other.lastError == lastError);

  @override
  int get hashCode => Object.hash(
        threadId,
        sourcePostId,
        reaction,
        supportCount,
        opposeCount,
        attempts,
        revision,
        userId,
        boundBbsUid,
        createdAt,
        nextAttemptAt,
        lastError,
      );
}

/// Abstract local cache + non-secret preferences + durable offline reaction
/// sync queue (`pending_reaction_syncs`).
abstract interface class LocalStore {
  Future<XThemeMode> readThemeMode();
  Future<void> writeThemeMode(XThemeMode mode);

  Future<XAccentColor> readAccentColor();
  Future<void> writeAccentColor(XAccentColor accent);

  Future<DualProxyConfig> readProxyConfig();
  Future<void> writeProxyConfig(DualProxyConfig config);

  Future<String?> readSkippedUpdateVersion();
  Future<void> writeSkippedUpdateVersion(String? version);

  Future<bool> readLocalKeepaliveEnabled();
  Future<void> writeLocalKeepaliveEnabled(bool enabled);

  Future<Set<int>> readLocalKeepaliveUids();
  Future<void> writeLocalKeepaliveUids(Set<int> uids);

  Future<bool> readNotificationsPopupEnabled();
  Future<void> writeNotificationsPopupEnabled(bool enabled);

  Future<List<int>> readSeenNotificationIds(int bbsUid);
  Future<void> writeSeenNotificationIds(int bbsUid, List<int> ids);

  Future<List<FeedCardItem>> readFeedCache(String feedKey);
  Future<void> writeFeedCache(String feedKey, List<FeedCardItem> items);

  Future<ThreadDetailResponse?> readThreadCache(int threadId, int page);
  Future<void> writeThreadCache(
    int threadId,
    int page,
    ThreadDetailResponse detail,
  );

  Future<void> clearCaches();

  /// Enqueues (or coalesces by `(userId, threadId, sourcePostId)`) a pending
  /// reaction sync, assigning a monotonically increasing revision.
  Future<void> enqueueReactionSync(PendingReactionSync task);
  Future<List<PendingReactionSync>> listPendingReactionSyncs();
  Future<void> updatePendingReactionSync(PendingReactionSync task);
  Future<void> removePendingReactionSync(
    int threadId,
    String sourcePostId, {
    int? userId,
    int? boundBbsUid,
    int? expectedRevision,
  });
  Future<void> clearPendingReactionSyncs();
}

/// Pure in-memory [LocalStore] for fast headless unit tests.
class MemoryLocalStore implements LocalStore {
  XThemeMode _themeMode = XThemeMode.system;
  XAccentColor _accentColor = XAccentColor.blue;
  DualProxyConfig _proxyConfig = const DualProxyConfig();
  String? _skippedUpdateVersion;
  bool _localKeepaliveEnabled = false;
  Set<int> _localKeepaliveUids = <int>{};
  bool _notificationsPopupEnabled = true;
  final Map<int, List<int>> _seenNotificationIds = <int, List<int>>{};
  final Map<String, List<FeedCardItem>> _feeds = <String, List<FeedCardItem>>{};
  final Map<String, ThreadDetailResponse> _threads =
      <String, ThreadDetailResponse>{};
  final Map<String, PendingReactionSync> _pending =
      <String, PendingReactionSync>{};

  @override
  Future<XThemeMode> readThemeMode() async => _themeMode;

  @override
  Future<void> writeThemeMode(XThemeMode mode) async {
    _themeMode = mode;
  }

  @override
  Future<XAccentColor> readAccentColor() async => _accentColor;

  @override
  Future<void> writeAccentColor(XAccentColor accent) async {
    _accentColor = accent;
  }

  @override
  Future<DualProxyConfig> readProxyConfig() async => _proxyConfig;

  @override
  Future<void> writeProxyConfig(DualProxyConfig config) async {
    _proxyConfig = config;
  }

  @override
  Future<String?> readSkippedUpdateVersion() async => _skippedUpdateVersion;

  @override
  Future<void> writeSkippedUpdateVersion(String? version) async {
    final trimmed = version?.trim();
    _skippedUpdateVersion =
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  @override
  Future<bool> readLocalKeepaliveEnabled() async => _localKeepaliveEnabled;

  @override
  Future<void> writeLocalKeepaliveEnabled(bool enabled) async {
    _localKeepaliveEnabled = enabled;
  }

  @override
  Future<Set<int>> readLocalKeepaliveUids() async =>
      Set<int>.unmodifiable(_localKeepaliveUids);

  @override
  Future<void> writeLocalKeepaliveUids(Set<int> uids) async {
    _localKeepaliveUids = Set<int>.from(uids.where((u) => u > 0));
    _localKeepaliveEnabled = _localKeepaliveUids.isNotEmpty;
  }

  @override
  Future<bool> readNotificationsPopupEnabled() async =>
      _notificationsPopupEnabled;

  @override
  Future<void> writeNotificationsPopupEnabled(bool enabled) async {
    _notificationsPopupEnabled = enabled;
  }

  @override
  Future<List<int>> readSeenNotificationIds(int bbsUid) async =>
      List<int>.unmodifiable(_seenNotificationIds[bbsUid] ?? const <int>[]);

  @override
  Future<void> writeSeenNotificationIds(int bbsUid, List<int> ids) async {
    if (bbsUid <= 0) return;
    _seenNotificationIds[bbsUid] =
        ids.where((v) => v > 0).take(50).toList(growable: false);
  }

  @override
  Future<List<FeedCardItem>> readFeedCache(String feedKey) async =>
      List<FeedCardItem>.unmodifiable(_feeds[feedKey] ?? const <FeedCardItem>[]);

  @override
  Future<void> writeFeedCache(String feedKey, List<FeedCardItem> items) async {
    _feeds[feedKey] = List<FeedCardItem>.unmodifiable(items);
  }

  @override
  Future<ThreadDetailResponse?> readThreadCache(int threadId, int page) async =>
      _threads['$threadId:$page'];

  @override
  Future<void> writeThreadCache(
    int threadId,
    int page,
    ThreadDetailResponse detail,
  ) async {
    _threads['$threadId:$page'] = detail;
  }

  @override
  Future<void> clearCaches() async {
    _feeds.clear();
    _threads.clear();
  }

  int _nextReactionRev = 0;

  @override
  Future<void> enqueueReactionSync(PendingReactionSync task) async {
    final prev = _pending[task.dedupeKey];
    final rev = ++_nextReactionRev;
    final effectiveRev = prev != null && prev.revision >= rev
        ? prev.revision + 1
        : (task.revision > rev ? task.revision : rev);
    _pending[task.dedupeKey] = task.copyWith(revision: effectiveRev);
  }

  @override
  Future<List<PendingReactionSync>> listPendingReactionSyncs() async {
    final list = _pending.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List<PendingReactionSync>.unmodifiable(list);
  }

  @override
  Future<void> updatePendingReactionSync(PendingReactionSync task) async {
    final existing = _pending[task.dedupeKey];
    if (existing != null &&
        task.revision > 0 &&
        existing.revision == task.revision) {
      _pending[task.dedupeKey] = task;
    }
  }

  @override
  Future<void> removePendingReactionSync(
    int threadId,
    String sourcePostId, {
    int? userId,
    int? boundBbsUid,
    int? expectedRevision,
  }) async {
    final key = PendingReactionSync.buildDedupeKey(
      threadId: threadId,
      sourcePostId: sourcePostId,
      userId: userId,
      boundBbsUid: boundBbsUid,
    );
    final existing = _pending[key];
    if (existing == null) return;
    if (expectedRevision != null && existing.revision != expectedRevision) {
      return;
    }
    _pending.remove(key);
  }

  @override
  Future<void> clearPendingReactionSyncs() async {
    _pending.clear();
  }
}

/// Atomic file-backed durable JSON [LocalStore] that works cleanly on Android,
/// Linux, Windows, and pure Dart tests without native FFI/SQLite library issues.
class FileLocalStore implements LocalStore {
  FileLocalStore({required File file}) : _file = file;

  /// Opens the default per-app local store file in `getApplicationSupportDirectory()`.
  static Future<FileLocalStore> openDefault() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return FileLocalStore(file: File(p.join(dir.path, 'fuckuestc_store.json')));
  }

  static const int _maxCachedThreads = 15;

  /// Top-level / static isolate entry point so the closure NEVER captures
  /// `this` ([FileLocalStore], which holds unsendable `_writeChain` Futures).
  static Future<String> _encodeJsonInIsolate(Map<String, dynamic> payload) {
    return Isolate.run(() => jsonEncode(payload));
  }

  final File _file;
  Future<void>? _loadFuture;
  Future<void> _writeChain = Future<void>.value();
  int _nextReactionRev = 0;

  XThemeMode _themeMode = XThemeMode.system;
  XAccentColor _accentColor = XAccentColor.blue;
  DualProxyConfig _proxyConfig = const DualProxyConfig();
  String? _skippedUpdateVersion;
  bool _localKeepaliveEnabled = false;
  Set<int> _localKeepaliveUids = <int>{};
  bool _notificationsPopupEnabled = true;
  final Map<int, List<int>> _seenNotificationIds = <int, List<int>>{};
  final Map<String, List<FeedCardItem>> _feeds = <String, List<FeedCardItem>>{};
  final Map<String, ThreadDetailResponse> _threads =
      <String, ThreadDetailResponse>{};
  final Map<String, PendingReactionSync> _pending =
      <String, PendingReactionSync>{};

  Future<void> _ensureLoaded() {
    return _loadFuture ??= _loadFromDisk();
  }

  Future<void> _loadFromDisk() async {
    if (!await _file.exists()) return;
    try {
      final raw = await _file.readAsString();
      if (raw.trim().isEmpty) return;
      final root = jsonMap(jsonDecode(raw));
      if (root == null) return;

      _themeMode = XThemeMode.fromStorageKey(jsonString(root['theme_mode']));
      _accentColor =
          XAccentColor.fromStorageKey(jsonString(root['accent_color']));
      final proxyMap = jsonMap(root['proxy_config']);
      if (proxyMap != null) {
        _proxyConfig = DualProxyConfig.fromJson(proxyMap);
      }
      _skippedUpdateVersion = jsonString(root['skipped_update_version']);
      _localKeepaliveEnabled = jsonBool(root['local_keepalive_enabled']);
      _localKeepaliveUids = jsonList(root['local_keepalive_uids'])
          .map(jsonInt)
          .whereType<int>()
          .where((u) => u > 0)
          .toSet();
      _notificationsPopupEnabled =
          jsonBool(root['notifications_popup_enabled'], fallback: true);
      final seenMap = jsonMap(root['seen_notification_ids']);
      if (seenMap != null) {
        for (final entry in seenMap.entries) {
          final uid = int.tryParse(entry.key);
          if (uid == null || uid <= 0) continue;
          final list = jsonList(entry.value)
              .map(jsonInt)
              .whereType<int>()
              .where((v) => v > 0)
              .take(50)
              .toList(growable: false);
          if (list.isNotEmpty) {
            _seenNotificationIds[uid] = list;
          }
        }
      }

      final feedsMap = jsonMap(root['feed_cache']);
      if (feedsMap != null) {
        for (final entry in feedsMap.entries) {
          final items = jsonList(entry.value)
              .map(jsonMap)
              .whereType<Map<String, dynamic>>()
              .map(FeedCardItem.fromJson)
              .toList(growable: false);
          _feeds[entry.key] = items;
        }
      }

      final threadsMap = jsonMap(root['thread_cache']);
      if (threadsMap != null) {
        for (final entry in threadsMap.entries) {
          final tm = jsonMap(entry.value);
          if (tm != null) {
            _threads[entry.key] = ThreadDetailResponse.fromJson(tm);
          }
        }
      }

      for (final rawTask in jsonList(root['pending_reaction_syncs'])) {
        final tm = jsonMap(rawTask);
        if (tm == null) continue;
        final loadedTask = PendingReactionSync.fromJson(tm);
        if (loadedTask.threadId > 0 && loadedTask.sourcePostId.isNotEmpty) {
          final task = loadedTask.revision > 0
              ? loadedTask
              : loadedTask.copyWith(revision: ++_nextReactionRev);
          _pending[task.dedupeKey] = task;
          if (task.revision > _nextReactionRev) {
            _nextReactionRev = task.revision;
          }
        }
      }
    } catch (_) {
      // Fail-safe recovery on corrupted local cache file.
    }
  }

  Future<void> _persist() {
    final payload = <String, dynamic>{
      'version': 1,
      'theme_mode': _themeMode.storageKey,
      'accent_color': _accentColor.storageKey,
      'proxy_config': _proxyConfig.toJson(),
      if (_skippedUpdateVersion != null)
        'skipped_update_version': _skippedUpdateVersion,
      'local_keepalive_enabled': _localKeepaliveEnabled,
      'local_keepalive_uids': _localKeepaliveUids.toList(growable: false),
      'notifications_popup_enabled': _notificationsPopupEnabled,
      if (_seenNotificationIds.isNotEmpty)
        'seen_notification_ids': _seenNotificationIds.map(
          (k, v) => MapEntry(k.toString(), v),
        ),
      'feed_cache': _feeds.map(
        (k, v) => MapEntry(k, v.map((item) => item.toJson()).toList()),
      ),
      'thread_cache': _threads.map((k, v) => MapEntry(k, v.toJson())),
      'pending_reaction_syncs':
          _pending.values.map((t) => t.toJson()).toList(growable: false),
    };
    final useWorker = _threads.isNotEmpty || _feeds.length >= 2;

    _writeChain = _writeChain.catchError((Object _) {}).then((_) async {
      final snapshot = useWorker
          ? await _encodeJsonInIsolate(payload)
          : jsonEncode(payload);
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.$pid.tmp');
      await tmp.writeAsString(snapshot, flush: true);
      await tmp.rename(_file.path);
    });
    return _writeChain;
  }

  @override
  Future<XThemeMode> readThemeMode() async {
    await _ensureLoaded();
    return _themeMode;
  }

  @override
  Future<void> writeThemeMode(XThemeMode mode) async {
    await _ensureLoaded();
    _themeMode = mode;
    await _persist();
  }

  @override
  Future<XAccentColor> readAccentColor() async {
    await _ensureLoaded();
    return _accentColor;
  }

  @override
  Future<void> writeAccentColor(XAccentColor accent) async {
    await _ensureLoaded();
    _accentColor = accent;
    await _persist();
  }

  @override
  Future<DualProxyConfig> readProxyConfig() async {
    await _ensureLoaded();
    return _proxyConfig;
  }

  @override
  Future<void> writeProxyConfig(DualProxyConfig config) async {
    await _ensureLoaded();
    _proxyConfig = config;
    await _persist();
  }

  @override
  Future<String?> readSkippedUpdateVersion() async {
    await _ensureLoaded();
    return _skippedUpdateVersion;
  }

  @override
  Future<void> writeSkippedUpdateVersion(String? version) async {
    await _ensureLoaded();
    final trimmed = version?.trim();
    _skippedUpdateVersion =
        (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    await _persist();
  }

  @override
  Future<bool> readLocalKeepaliveEnabled() async {
    await _ensureLoaded();
    return _localKeepaliveEnabled;
  }

  @override
  Future<void> writeLocalKeepaliveEnabled(bool enabled) async {
    await _ensureLoaded();
    _localKeepaliveEnabled = enabled;
    await _persist();
  }

  @override
  Future<Set<int>> readLocalKeepaliveUids() async {
    await _ensureLoaded();
    return Set<int>.unmodifiable(_localKeepaliveUids);
  }

  @override
  Future<void> writeLocalKeepaliveUids(Set<int> uids) async {
    await _ensureLoaded();
    _localKeepaliveUids = Set<int>.from(uids.where((u) => u > 0));
    _localKeepaliveEnabled = _localKeepaliveUids.isNotEmpty;
    await _persist();
  }

  @override
  Future<bool> readNotificationsPopupEnabled() async {
    await _ensureLoaded();
    return _notificationsPopupEnabled;
  }

  @override
  Future<void> writeNotificationsPopupEnabled(bool enabled) async {
    await _ensureLoaded();
    _notificationsPopupEnabled = enabled;
    await _persist();
  }

  @override
  Future<List<int>> readSeenNotificationIds(int bbsUid) async {
    await _ensureLoaded();
    return List<int>.unmodifiable(
      _seenNotificationIds[bbsUid] ?? const <int>[],
    );
  }

  @override
  Future<void> writeSeenNotificationIds(int bbsUid, List<int> ids) async {
    if (bbsUid <= 0) return;
    await _ensureLoaded();
    final next = ids.where((v) => v > 0).take(50).toList(growable: false);
    final prev = _seenNotificationIds[bbsUid];
    if (prev != null &&
        prev.length == next.length &&
        List<int>.generate(next.length, (i) => i)
            .every((i) => prev[i] == next[i])) {
      return;
    }
    _seenNotificationIds[bbsUid] = next;
    await _persist();
  }

  @override
  Future<List<FeedCardItem>> readFeedCache(String feedKey) async {
    await _ensureLoaded();
    return List<FeedCardItem>.unmodifiable(
      _feeds[feedKey] ?? const <FeedCardItem>[],
    );
  }

  @override
  Future<void> writeFeedCache(String feedKey, List<FeedCardItem> items) async {
    await _ensureLoaded();
    _feeds[feedKey] = List<FeedCardItem>.unmodifiable(items.take(50));
    await _persist();
  }

  @override
  Future<ThreadDetailResponse?> readThreadCache(int threadId, int page) async {
    await _ensureLoaded();
    return _threads['$threadId:$page'];
  }

  @override
  Future<void> writeThreadCache(
    int threadId,
    int page,
    ThreadDetailResponse detail,
  ) async {
    await _ensureLoaded();
    final key = '$threadId:$page';
    _threads.remove(key);
    _threads[key] = detail;
    while (_threads.length > _maxCachedThreads) {
      _threads.remove(_threads.keys.first);
    }
    await _persist();
  }

  @override
  Future<void> clearCaches() async {
    await _ensureLoaded();
    _feeds.clear();
    _threads.clear();
    await _persist();
  }

  @override
  Future<void> enqueueReactionSync(PendingReactionSync task) async {
    await _ensureLoaded();
    final prev = _pending[task.dedupeKey];
    final rev = ++_nextReactionRev;
    final effectiveRev = prev != null && prev.revision >= rev
        ? prev.revision + 1
        : (task.revision > rev ? task.revision : rev);
    _pending[task.dedupeKey] = task.copyWith(revision: effectiveRev);
    await _persist();
  }

  @override
  Future<List<PendingReactionSync>> listPendingReactionSyncs() async {
    await _ensureLoaded();
    final list = _pending.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List<PendingReactionSync>.unmodifiable(list);
  }

  @override
  Future<void> updatePendingReactionSync(PendingReactionSync task) async {
    await _ensureLoaded();
    final existing = _pending[task.dedupeKey];
    if (existing != null &&
        task.revision > 0 &&
        existing.revision == task.revision) {
      _pending[task.dedupeKey] = task;
      await _persist();
    }
  }

  @override
  Future<void> removePendingReactionSync(
    int threadId,
    String sourcePostId, {
    int? userId,
    int? boundBbsUid,
    int? expectedRevision,
  }) async {
    await _ensureLoaded();
    final key = PendingReactionSync.buildDedupeKey(
      threadId: threadId,
      sourcePostId: sourcePostId,
      userId: userId,
      boundBbsUid: boundBbsUid,
    );
    final existing = _pending[key];
    if (existing == null) return;
    if (expectedRevision != null && existing.revision != expectedRevision) {
      return;
    }
    if (_pending.remove(key) != null) {
      await _persist();
    }
  }

  @override
  Future<void> clearPendingReactionSyncs() async {
    await _ensureLoaded();
    _pending.clear();
    await _persist();
  }
}
