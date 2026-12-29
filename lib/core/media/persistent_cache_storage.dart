import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:file/file.dart' as file_pkg;
import 'package:file/local.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Persistent cross-platform [FileSystem] backed by `getApplicationCacheDirectory()`
/// (Android `context.cacheDir`, Linux `~/.cache/<appId>`, Windows
/// `%LOCALAPPDATA%\<org>\<app>`), falling back to `getApplicationSupportDirectory()`.
///
/// Solves two critical issues in `flutter_cache_manager 3.4.1`:
/// 1. Built-in `IOFileSystem` writes to `getTemporaryDirectory()` (`/tmp` on Linux),
///    which gets wiped on reboot.
/// 2. Built-in `CacheStore._removeCachedFile` (`cache_store.dart:177`) calls
///    `io.File(cacheObject.relativePath)` without joining the cache root, leaking
///    disk files on `emptyCache()` and LRU eviction. This class exposes
///    [computeDiskBytes], [purgeAllFiles], and [runOrphanGc] to guarantee real
///    disk reclamation.
class PersistentCacheFileSystem implements FileSystem {
  PersistentCacheFileSystem(
    this.cacheKey, {
    io.Directory? baseDirOverride,
  }) : _baseDirOverride = baseDirOverride;

  final String cacheKey;
  final io.Directory? _baseDirOverride;
  Future<io.Directory>? _rootDirFuture;

  static const LocalFileSystem _localFs = LocalFileSystem();

  /// Resolves and ensures the persistent cache directory exists on disk.
  Future<io.Directory> get rootDir => _rootDirFuture ??= _resolveRootDir();

  Future<io.Directory> _resolveRootDir() async {
    io.Directory base;
    if (_baseDirOverride != null) {
      base = _baseDirOverride;
    } else {
      base = await _resolvePersistentCacheBaseDir();
    }
    final dir = io.Directory(p.join(base.path, cacheKey));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<io.Directory> _resolvePersistentCacheBaseDir() async {
    try {
      return await getApplicationCacheDirectory();
    } catch (_) {
      // Fallback for platforms / test harnesses where cacheDir is unavailable.
    }
    try {
      return await getApplicationSupportDirectory();
    } catch (_) {
      return io.Directory(
        p.join(io.Directory.systemTemp.path, 'fuckuestc_app_cache'),
      );
    }
  }

  @override
  Future<file_pkg.File> createFile(String name) async {
    final dir = await rootDir;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return _localFs.directory(dir.path).childFile(name);
  }

  /// Recursively computes the true byte footprint of all files under [rootDir].
  Future<int> computeDiskBytes() async {
    final dir = await rootDir;
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is io.File) {
          try {
            total += await entity.length();
          } catch (_) {
            // File may have been concurrently evicted.
          }
        }
      }
    } catch (_) {
      return total;
    }
    return total;
  }

  /// Counts the real number of regular files currently present in [rootDir].
  Future<int> countDiskFiles() async {
    final dir = await rootDir;
    if (!await dir.exists()) return 0;
    var count = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is io.File) {
          count++;
        }
      }
    } catch (_) {
      return count;
    }
    return count;
  }

  /// Physically deletes all files inside [rootDir] and recreates the empty root.
  ///
  /// Must be paired with `CacheManager.emptyCache()` to work around
  /// `flutter_cache_manager 3.4.1`'s `cache_store.dart:177` file leak bug.
  Future<void> purgeAllFiles() async {
    final dir = await rootDir;
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      return;
    }
    try {
      await for (final entity in dir.list(followLinks: false)) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {
          // Best-effort per-entry delete.
        }
      }
    } catch (_) {
      // Directory vanished concurrently; recreate below.
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
  }

  /// Deletes disk files under [rootDir] that are no longer referenced by [repo].
  ///
  /// Skips files modified within [graceWindow] so in-flight downloads are never
  /// deleted mid-write. Returns the number of orphan files removed.
  Future<int> runOrphanGc(
    CacheInfoRepository repo, {
    Duration graceWindow = const Duration(seconds: 30),
  }) async {
    final dir = await rootDir;
    if (!await dir.exists()) return 0;

    await repo.open();
    final objects = await repo.getAllObjects();
    final liveRelativePaths = <String>{};
    for (final obj in objects) {
      final normalized = p.normalize(obj.relativePath);
      liveRelativePaths.add(normalized);
      liveRelativePaths.add(p.basename(normalized));
    }

    final cutoff = DateTime.now().subtract(graceWindow);
    var removed = 0;
    try {
      await for (final entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is! io.File) continue;
        final rel = p.normalize(p.relative(entity.path, from: dir.path));
        final base = p.basename(entity.path);
        if (liveRelativePaths.contains(rel) || liveRelativePaths.contains(base)) {
          continue;
        }
        try {
          final stat = await entity.stat();
          if (stat.modified.isAfter(cutoff)) continue;
          await entity.delete();
          removed++;
        } catch (_) {
          // Ignore races with concurrent evictions.
        }
      }
    } catch (_) {
      return removed;
    }
    return removed;
  }
}

/// O(1) atomic-rename JSON [CacheInfoRepository] for Linux/Windows desktop
/// (and unit tests), replacing `flutter_cache_manager`'s O(N) non-atomic
/// `JsonCacheInfoRepository` without pulling in `sqflite_common_ffi`.
class AtomicJsonCacheInfoRepository implements CacheInfoRepository {
  AtomicJsonCacheInfoRepository({
    required this.databaseName,
    io.File? fileOverride,
    io.Directory? baseDirOverride,
    this.debounceDuration = const Duration(seconds: 3),
  })  : _fileOverride = fileOverride,
        _baseDirOverride = baseDirOverride;

  final String databaseName;
  final io.File? _fileOverride;
  final io.Directory? _baseDirOverride;
  final Duration debounceDuration;

  io.File? _resolvedFile;
  int _openConnections = 0;
  Completer<bool>? _openCompleter;

  final Map<String, CacheObject> _byKey = <String, CacheObject>{};
  final Map<int, String> _idToKey = <int, String>{};
  final Map<int, Map<String, dynamic>> _jsonById = <int, Map<String, dynamic>>{};
  int _nextId = 1;

  Timer? _debounceTimer;
  bool _dirty = false;
  Future<void> _writeChain = Future<void>.value();

  Future<io.File> _getFile() async {
    final cached = _resolvedFile;
    if (cached != null) return cached;
    if (_fileOverride != null) {
      await _fileOverride.parent.create(recursive: true);
      _resolvedFile = _fileOverride;
      return _fileOverride;
    }
    io.Directory dir;
    if (_baseDirOverride != null) {
      dir = _baseDirOverride;
    } else {
      try {
        dir = await getApplicationSupportDirectory();
      } catch (_) {
        dir = io.Directory(
          p.join(io.Directory.systemTemp.path, 'fuckuestc_app_cache_meta'),
        );
      }
    }
    await dir.create(recursive: true);
    final file = io.File(p.join(dir.path, '$databaseName.json'));
    _resolvedFile = file;
    return file;
  }

  @override
  Future<bool> exists() async {
    final file = await _getFile();
    return file.exists();
  }

  @override
  Future<bool> open() async {
    _openConnections++;
    if (_openConnections > 1) {
      return _openCompleter?.future ?? true;
    }
    final completer = Completer<bool>();
    _openCompleter = completer;
    try {
      final file = await _getFile();
      await _readFile(file);
      if (!completer.isCompleted) {
        completer.complete(true);
      }
      return true;
    } catch (err, st) {
      _openConnections = 0;
      _openCompleter = null;
      if (!completer.isCompleted) {
        completer.completeError(err, st);
      }
      rethrow;
    }
  }

  Future<void> _readFile(io.File file) async {
    _byKey.clear();
    _idToKey.clear();
    _jsonById.clear();
    _nextId = 1;
    if (!await file.exists()) return;
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      var maxId = 0;
      for (final item in decoded) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        try {
          final obj = CacheObject.fromMap(map);
          final id = obj.id;
          if (id == null) continue;
          _byKey[obj.key] = obj;
          _idToKey[id] = obj.key;
          _jsonById[id] = map;
          if (id > maxId) maxId = id;
        } catch (_) {
          // Skip malformed single record instead of losing entire index.
        }
      }
      _nextId = maxId + 1;
    } catch (_) {
      // Fail-safe recovery on corrupted index file.
    }
  }

  @override
  Future<CacheObject?> get(String key) async => _byKey[key];

  @override
  Future<List<CacheObject>> getAllObjects() async =>
      _byKey.values.toList(growable: false);

  @override
  Future<CacheObject> insert(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async {
    if (cacheObject.id != null) {
      throw ArgumentError("Inserted objects shouldn't have an existing id.");
    }
    final existing = _byKey[cacheObject.key];
    if (existing?.id != null) {
      final updated = cacheObject.copyWith(id: existing!.id);
      return _put(updated, setTouchedToNow);
    }
    final id = _nextId++;
    final withId = cacheObject.copyWith(id: id);
    return _put(withId, setTouchedToNow);
  }

  @override
  Future<int> update(
    CacheObject cacheObject, {
    bool setTouchedToNow = true,
  }) async {
    if (cacheObject.id == null) {
      throw ArgumentError('Updated objects should have an existing id.');
    }
    _put(cacheObject, setTouchedToNow);
    return 1;
  }

  @override
  Future<dynamic> updateOrInsert(CacheObject cacheObject) {
    if (cacheObject.id != null) {
      return update(cacheObject);
    }
    final existing = _byKey[cacheObject.key];
    if (existing?.id != null) {
      return update(cacheObject.copyWith(id: existing!.id));
    }
    return insert(cacheObject);
  }

  CacheObject _put(CacheObject cacheObject, bool setTouchedToNow) {
    final id = cacheObject.id!;
    final previousKey = _idToKey[id];
    if (previousKey != null && previousKey != cacheObject.key) {
      _byKey.remove(previousKey);
    }
    final map = cacheObject.toMap(setTouchedToNow: setTouchedToNow);
    final stored = CacheObject.fromMap(map);
    _byKey[stored.key] = stored;
    _idToKey[id] = stored.key;
    _jsonById[id] = map;
    _schedulePersist();
    return stored;
  }

  @override
  Future<int> delete(int id) async {
    final key = _idToKey.remove(id);
    if (key == null) return 0;
    _byKey.remove(key);
    _jsonById.remove(id);
    _schedulePersist();
    return 1;
  }

  @override
  Future<int> deleteAll(Iterable<int> ids) async {
    var deleted = 0;
    for (final id in ids) {
      final key = _idToKey.remove(id);
      if (key != null) {
        _byKey.remove(key);
        _jsonById.remove(id);
        deleted++;
      }
    }
    if (deleted > 0) {
      _schedulePersist();
    }
    return deleted;
  }

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async {
    if (_byKey.length <= capacity) return const <CacheObject>[];
    final sorted = _byKey.values.toList(growable: false)
      ..sort(
        (a, b) => (a.touched ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(b.touched ?? DateTime.fromMillisecondsSinceEpoch(0)),
      );
    return sorted.sublist(0, sorted.length - capacity);
  }

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) async {
    final cutoff = DateTime.now().subtract(maxAge);
    return _byKey.values
        .where(
          (obj) =>
              obj.touched != null && obj.touched!.isBefore(cutoff),
        )
        .toList(growable: false);
  }

  void _schedulePersist() {
    _dirty = true;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(debounceDuration, () {
      unawaited(flush());
    });
  }

  /// Flushes any pending index mutations atomically via `.tmp` + `rename`.
  Future<void> flush() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (!_dirty) return _writeChain;
    _dirty = false;

    final snapshot = jsonEncode(_jsonById.values.toList(growable: false));
    _writeChain = _writeChain.then((_) async {
      final file = await _getFile();
      await file.parent.create(recursive: true);
      final tmp = io.File(
        '${file.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await tmp.writeAsString(snapshot, flush: true);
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

  @override
  Future<bool> close() async {
    if (_openConnections <= 0) return true;
    _openConnections--;
    if (_openConnections > 0) return false;
    _openCompleter = null;
    await flush();
    return true;
  }

  @override
  Future<void> deleteDataFile() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _dirty = false;
    _byKey.clear();
    _idToKey.clear();
    _jsonById.clear();
    _nextId = 1;
    await _writeChain;
    final file = await _getFile();
    if (await file.exists()) {
      await file.delete();
    }
  }
}

/// Builds the platform-appropriate [CacheInfoRepository]:
/// - Android (production): native SQLite [CacheObjectProvider] (B-tree index)
/// - Linux / Windows / macOS / overridden tests: [AtomicJsonCacheInfoRepository]
CacheInfoRepository createPlatformCacheRepository({
  required String databaseName,
  io.Directory? baseDirOverride,
}) {
  if (baseDirOverride == null && !kIsWeb && io.Platform.isAndroid) {
    return CacheObjectProvider(databaseName: databaseName);
  }
  return AtomicJsonCacheInfoRepository(
    databaseName: databaseName,
    baseDirOverride: baseDirOverride,
  );
}
