import 'dart:convert';
import 'dart:io';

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
  final DateTime createdAt;
  final DateTime nextAttemptAt;
  final String? lastError;

  String get dedupeKey => '$threadId:$sourcePostId';

  factory PendingReactionSync.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc();
    return PendingReactionSync(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonStringOr(json['source_post_id']),
      reaction: jsonString(json['reaction']),
      supportCount: jsonInt(json['support_count']),
      opposeCount: jsonInt(json['oppose_count']),
      attempts: jsonIntOr(json['attempts'], 0),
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

  Future<List<FeedCardItem>> readFeedCache(String feedKey);
  Future<void> writeFeedCache(String feedKey, List<FeedCardItem> items);

  Future<ThreadDetailResponse?> readThreadCache(int threadId, int page);
  Future<void> writeThreadCache(
    int threadId,
    int page,
    ThreadDetailResponse detail,
  );

  Future<void> clearCaches();

  /// Enqueues (or coalesces by `(threadId, sourcePostId)`) a pending reaction sync.
  Future<void> enqueueReactionSync(PendingReactionSync task);
  Future<List<PendingReactionSync>> listPendingReactionSyncs();
  Future<void> updatePendingReactionSync(PendingReactionSync task);
  Future<void> removePendingReactionSync(int threadId, String sourcePostId);
  Future<void> clearPendingReactionSyncs();
}

/// Pure in-memory [LocalStore] for fast headless unit tests.
class MemoryLocalStore implements LocalStore {
  XThemeMode _themeMode = XThemeMode.dim;
  XAccentColor _accentColor = XAccentColor.blue;
  DualProxyConfig _proxyConfig = const DualProxyConfig();
  String? _skippedUpdateVersion;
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

  @override
  Future<void> enqueueReactionSync(PendingReactionSync task) async {
    _pending[task.dedupeKey] = task;
  }

  @override
  Future<List<PendingReactionSync>> listPendingReactionSyncs() async {
    final list = _pending.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return List<PendingReactionSync>.unmodifiable(list);
  }

  @override
  Future<void> updatePendingReactionSync(PendingReactionSync task) async {
    if (_pending.containsKey(task.dedupeKey)) {
      _pending[task.dedupeKey] = task;
    }
  }

  @override
  Future<void> removePendingReactionSync(
    int threadId,
    String sourcePostId,
  ) async {
    _pending.remove('$threadId:$sourcePostId');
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

  static const int _maxCachedThreads = 40;

  final File _file;
  bool _loaded = false;
  Future<void> _writeChain = Future<void>.value();

  XThemeMode _themeMode = XThemeMode.dim;
  XAccentColor _accentColor = XAccentColor.blue;
  DualProxyConfig _proxyConfig = const DualProxyConfig();
  String? _skippedUpdateVersion;
  final Map<String, List<FeedCardItem>> _feeds = <String, List<FeedCardItem>>{};
  final Map<String, ThreadDetailResponse> _threads =
      <String, ThreadDetailResponse>{};
  final Map<String, PendingReactionSync> _pending =
      <String, PendingReactionSync>{};

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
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
        final task = PendingReactionSync.fromJson(tm);
        if (task.threadId > 0 && task.sourcePostId.isNotEmpty) {
          _pending[task.dedupeKey] = task;
        }
      }
    } catch (_) {
      // Fail-safe recovery on corrupted local cache file.
    }
  }

  Future<void> _persist() {
    final snapshot = jsonEncode(<String, dynamic>{
      'version': 1,
      'theme_mode': _themeMode.storageKey,
      'accent_color': _accentColor.storageKey,
      'proxy_config': _proxyConfig.toJson(),
      if (_skippedUpdateVersion != null)
        'skipped_update_version': _skippedUpdateVersion,
      'feed_cache': _feeds.map(
        (k, v) => MapEntry(k, v.map((item) => item.toJson()).toList()),
      ),
      'thread_cache': _threads.map((k, v) => MapEntry(k, v.toJson())),
      'pending_reaction_syncs':
          _pending.values.map((t) => t.toJson()).toList(growable: false),
    });

    _writeChain = _writeChain.then((_) async {
      await _file.parent.create(recursive: true);
      final tmp = File('${_file.path}.tmp');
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
    _pending[task.dedupeKey] = task;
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
    if (_pending.containsKey(task.dedupeKey)) {
      _pending[task.dedupeKey] = task;
      await _persist();
    }
  }

  @override
  Future<void> removePendingReactionSync(
    int threadId,
    String sourcePostId,
  ) async {
    await _ensureLoaded();
    if (_pending.remove('$threadId:$sourcePostId') != null) {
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
