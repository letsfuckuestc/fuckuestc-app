import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import '../models/json_helpers.dart';
import '../models/user_models.dart';

/// Minimal key-value secure storage abstraction enabling deterministic headless
/// unit tests without platform channels.
abstract interface class KeyValueVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<void> deleteAll();
}

/// In-memory [KeyValueVault] implementation for tests and ephemeral previews.
class MemoryKeyValueVault implements KeyValueVault {
  final Map<String, String> _store = <String, String>{};

  Map<String, String> get debugSnapshot => Map<String, String>.unmodifiable(_store);

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _store.clear();
  }
}

/// Production [KeyValueVault] backed by OS native secure storage:
/// - Android Keystore + `EncryptedSharedPreferences`
/// - Windows DPAPI
/// - macOS Keychain
class FlutterSecureStorageVault implements KeyValueVault {
  FlutterSecureStorageVault({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                encryptedSharedPreferences: true,
                resetOnError: true,
              ),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// Non-blocking Linux credential vault storing JSON in a `0600` owner-only
/// file inside a `0700` `$XDG_CONFIG_HOME/com.fuckuestc.app/` directory,
/// serialized across concurrent processes via an exclusive OS file lock.
///
/// Replaces `flutter_secure_storage_linux` (`libsecret`) on Linux desktop,
/// whose `warmupKeyring()` executes `secret_password_storev_sync()` on the GTK
/// main thread on every read/write, leaks `GTask`, and floods
/// `gnome-keyring-daemon` with duplicate registration warnings.
///
/// On upgraded installations, performs a bounded one-time migration from
/// [legacyVault] (defaulting to [FlutterSecureStorageVault] outside tests)
/// before writing a `.libsecret_migrated_v1` marker so subsequent launches
/// never touch `libsecret` again.
class LinuxFileKeyValueVault implements KeyValueVault {
  LinuxFileKeyValueVault({
    File? file,
    Map<String, String>? environment,
    KeyValueVault? legacyVault,
    bool enableLegacyMigration = true,
    Duration legacyMigrationTimeout = const Duration(seconds: 3),
  })  : _fileOverride = file,
        _environment = environment,
        _legacyVault = legacyVault,
        _enableLegacyMigration = enableLegacyMigration,
        _legacyMigrationTimeout = legacyMigrationTimeout;

  static const List<String> _legacyMigrationKeys = <String>[
    SecureVault.oauthTokensKey,
    SecureVault.hepanDirectSessionKey,
  ];

  static final Map<String, Future<void>> _pathChains =
      <String, Future<void>>{};

  final File? _fileOverride;
  final Map<String, String>? _environment;
  final KeyValueVault? _legacyVault;
  final bool _enableLegacyMigration;
  final Duration _legacyMigrationTimeout;

  bool _dirModeEnsured = false;
  bool _migrationChecked = false;

  File _resolveFile() {
    if (_fileOverride != null) return _fileOverride;
    final env = _environment ?? Platform.environment;
    final xdgConfig = (env['XDG_CONFIG_HOME'] ?? '').trim();
    final home = (env['HOME'] ?? '').trim();
    if (xdgConfig.isEmpty && home.isEmpty) {
      throw const FileSystemException(
        'Cannot locate owner-private config directory: both XDG_CONFIG_HOME and HOME are unset',
      );
    }
    final baseDir = xdgConfig.isNotEmpty ? xdgConfig : p.join(home, '.config');
    return File(p.join(baseDir, 'com.fuckuestc.app', 'credentials.json'));
  }

  File _migrationMarkerFile(File credFile) =>
      File(p.join(credFile.parent.path, '.libsecret_migrated_v1'));

  File _lockFile(File credFile) => File('${credFile.path}.lock');

  File _keyFile(File credFile) =>
      File(p.join(credFile.parent.path, '.vault_key'));

  static const String _encPrefix = 'enc:v1:';
  static String? _cachedMachineId;

  String _readMachineBinding() {
    if (_cachedMachineId != null) return _cachedMachineId!;
    var machine = '';
    for (final path in const <String>[
      '/etc/machine-id',
      '/var/lib/dbus/machine-id',
    ]) {
      try {
        final f = File(path);
        if (f.existsSync()) {
          final text = f.readAsStringSync().trim();
          if (text.isNotEmpty) {
            machine = text;
            break;
          }
        }
      } catch (_) {}
    }
    final env = _environment ?? Platform.environment;
    final userHint = '${env['USER'] ?? ''}|${env['HOME'] ?? ''}';
    _cachedMachineId = '$machine|$userHint';
    return _cachedMachineId!;
  }

  Future<List<int>> _loadOrCreateMasterKeyUnlocked(
    File credFile, {
    required bool createIfMissing,
  }) async {
    final kf = _keyFile(credFile);
    List<int>? rawKey;
    if (await kf.exists()) {
      try {
        final decoded = base64Url.decode((await kf.readAsString()).trim());
        if (decoded.length == 32) {
          rawKey = decoded;
        }
      } catch (_) {}
    }
    if (rawKey == null) {
      if (!createIfMissing) {
        return const <int>[];
      }
      await _ensurePrivateDir(credFile.parent);
      final rng = Random.secure();
      rawKey = List<int>.generate(32, (_) => rng.nextInt(256));
      final tmp = File(
        '${kf.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await tmp.writeAsString('${base64UrlEncode(rawKey)}\n', flush: true);
        await _enforcePosixMode(tmp.path, '600', 0x180);
        await tmp.rename(kf.path);
      } catch (_) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
        rethrow;
      }
    }
    final machineBytes = utf8.encode(_readMachineBinding());
    return Hmac(sha256, rawKey)
        .convert(<int>[...utf8.encode('fuckuestc.linux.vault.v1|'), ...machineBytes])
        .bytes;
  }

  static bool _constantTimeBytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  static List<int> _hmacCtrXor(
    List<int> encKey,
    List<int> nonce,
    List<int> input,
  ) {
    final out = Uint8List(input.length);
    var offset = 0;
    var counter = 0;
    while (offset < input.length) {
      final blockInput = <int>[
        ...nonce,
        (counter >> 24) & 0xFF,
        (counter >> 16) & 0xFF,
        (counter >> 8) & 0xFF,
        counter & 0xFF,
      ];
      final stream = Hmac(sha256, encKey).convert(blockInput).bytes;
      final remaining = input.length - offset;
      final take = remaining < stream.length ? remaining : stream.length;
      for (var i = 0; i < take; i++) {
        out[offset + i] = input[offset + i] ^ stream[i];
      }
      offset += take;
      counter++;
    }
    return out;
  }

  static String _encryptValue(List<int> masterKey, String keyName, String plaintext) {
    final encKey = Hmac(sha256, masterKey)
        .convert(utf8.encode('enc|$keyName'))
        .bytes;
    final macKey = Hmac(sha256, masterKey)
        .convert(utf8.encode('mac|$keyName'))
        .bytes;
    final rng = Random.secure();
    final nonce = List<int>.generate(16, (_) => rng.nextInt(256));
    final ptBytes = utf8.encode(plaintext);
    final ctBytes = _hmacCtrXor(encKey, nonce, ptBytes);
    final mac = Hmac(sha256, macKey)
        .convert(<int>[...utf8.encode('$keyName|'), ...nonce, ...ctBytes])
        .bytes;
    return '$_encPrefix${base64UrlEncode(nonce)}:${base64UrlEncode(ctBytes)}:${base64UrlEncode(mac)}';
  }

  static String? _decryptValue(List<int> masterKey, String keyName, String stored) {
    if (!stored.startsWith(_encPrefix)) {
      // Backwards-compatible read of legacy unencrypted Linux file entries.
      return stored;
    }
    if (masterKey.isEmpty) return null;
    final body = stored.substring(_encPrefix.length);
    final parts = body.split(':');
    if (parts.length != 3) return null;
    try {
      final nonce = base64Url.decode(parts[0]);
      final ctBytes = base64Url.decode(parts[1]);
      final expectedMac = base64Url.decode(parts[2]);
      if (nonce.length != 16 || expectedMac.length != 32) return null;
      final macKey = Hmac(sha256, masterKey)
          .convert(utf8.encode('mac|$keyName'))
          .bytes;
      final actualMac = Hmac(sha256, macKey)
          .convert(<int>[...utf8.encode('$keyName|'), ...nonce, ...ctBytes])
          .bytes;
      if (!_constantTimeBytesEqual(actualMac, expectedMac)) return null;
      final encKey = Hmac(sha256, masterKey)
          .convert(utf8.encode('enc|$keyName'))
          .bytes;
      final ptBytes = _hmacCtrXor(encKey, nonce, ctBytes);
      return utf8.decode(ptBytes);
    } catch (_) {
      return null;
    }
  }

  Future<void> _enforcePosixMode(
    String targetPath,
    String octalMode,
    int expectedMask,
  ) async {
    if (kIsWeb || Platform.isWindows) return;
    final res = await Process.run('chmod', <String>[octalMode, targetPath]);
    if (res.exitCode != 0) {
      throw FileSystemException(
        'Failed to restrict permissions ($octalMode): ${res.stderr}',
        targetPath,
      );
    }
    final actualMode = (await FileStat.stat(targetPath)).mode & 0x1FF;
    // Octal 077 == 0x3F (group & other rwx bits must all be zero).
    if ((actualMode & 0x3F) != 0 || actualMode != expectedMask) {
      throw FileSystemException(
        'Refusing to persist credentials with insecure mode 0${actualMode.toRadixString(8)}',
        targetPath,
      );
    }
  }

  Future<void> _ensurePrivateDir(Directory dir) async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      _dirModeEnsured = false;
    }
    if (!_dirModeEnsured) {
      await _enforcePosixMode(dir.path, '700', 0x1C0);
      _dirModeEnsured = true;
    }
  }

  Future<T> _withInterprocessLock<T>(
    File credFile,
    Future<T> Function() action, {
    bool createDir = true,
  }) async {
    if (createDir) {
      await _ensurePrivateDir(credFile.parent);
    } else if (!await credFile.parent.exists()) {
      return action();
    }
    final lockFile = _lockFile(credFile);
    final raf = await lockFile.open(mode: FileMode.write);
    try {
      await _enforcePosixMode(lockFile.path, '600', 0x180);
      await raf.lock(FileLock.blockingExclusive);
      try {
        return await action();
      } finally {
        await raf.unlock();
      }
    } finally {
      await raf.close();
    }
  }

  Future<Map<String, String>> _readAllUnlocked(
    File file, {
    bool rethrowIoErrors = false,
  }) async {
    if (!await file.exists()) return <String, String>{};
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <String, String>{};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      final hasEncrypted = decoded.values.any(
        (v) => v is String && v.startsWith(_encPrefix),
      );
      final masterKey = hasEncrypted
          ? await _loadOrCreateMasterKeyUnlocked(file, createIfMissing: false)
          : const <int>[];
      final out = <String, String>{};
      decoded.forEach((k, v) {
        if (k is String && v is String) {
          final plain = _decryptValue(masterKey, k, v);
          if (plain != null) {
            out[k] = plain;
          }
        }
      });
      return out;
    } on FileSystemException {
      if (rethrowIoErrors) rethrow;
      return <String, String>{};
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> _writeAllUnlocked(File file, Map<String, String> data) async {
    await _ensurePrivateDir(file.parent);
    final masterKey =
        await _loadOrCreateMasterKeyUnlocked(file, createIfMissing: true);
    final encrypted = <String, String>{
      for (final e in data.entries)
        e.key: _encryptValue(masterKey, e.key, e.value),
    };
    final tmp = File(
      '${file.path}.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tmp.writeAsString(jsonEncode(encrypted), flush: true);
      await _enforcePosixMode(tmp.path, '600', 0x180);
      await tmp.rename(file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  KeyValueVault? _resolveLegacyVault() {
    if (_legacyVault != null) return _legacyVault;
    if (!_enableLegacyMigration) return null;
    if (_fileOverride != null) return null;
    if (kIsWeb ||
        !Platform.isLinux ||
        Platform.environment['FLUTTER_TEST'] == 'true') {
      return null;
    }
    return FlutterSecureStorageVault();
  }

  Future<void> _maybeMigrateLegacyOnceUnlocked(File credFile) async {
    if (_migrationChecked) return;
    final legacy = _resolveLegacyVault();
    if (legacy == null) {
      _migrationChecked = true;
      return;
    }
    final marker = _migrationMarkerFile(credFile);
    if (await marker.exists() || await credFile.exists()) {
      _migrationChecked = true;
      return;
    }

    final migrated = <String, String>{};
    var readSucceeded = true;
    for (final key in _legacyMigrationKeys) {
      try {
        final value = await legacy.read(key).timeout(_legacyMigrationTimeout);
        if (value != null && value.trim().isNotEmpty) {
          migrated[key] = value;
        }
      } catch (_) {
        readSucceeded = false;
        break;
      }
    }

    if (!readSucceeded) {
      // Legacy keyring unavailable/locked: leave marker unwritten so a future
      // launch after unlocking can retry once, while never blocking startup.
      _migrationChecked = true;
      return;
    }

    if (migrated.isNotEmpty) {
      await _writeAllUnlocked(credFile, migrated);
      // Verify the new file reads back identically before cleaning legacy keys.
      final verified = await _readAllUnlocked(credFile);
      final allVerified = migrated.entries.every(
        (e) => verified[e.key] == e.value,
      );
      if (!allVerified) {
        throw FileSystemException(
          'Migrated Linux credential verification failed',
          credFile.path,
        );
      }
      for (final key in migrated.keys) {
        try {
          await legacy.delete(key).timeout(_legacyMigrationTimeout);
        } catch (_) {
          // Best-effort legacy cleanup after verified migration.
        }
      }
    }

    await _ensurePrivateDir(credFile.parent);
    await marker.writeAsString('1\n', flush: true);
    await _enforcePosixMode(marker.path, '600', 0x180);
    _migrationChecked = true;
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final pathKey = _resolveFile().path;
    final prev = _pathChains[pathKey] ?? Future<void>.value();
    final completer = Completer<T>();
    late final Future<void> next;
    next = prev.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (err, st) {
        completer.completeError(err, st);
      }
    }).whenComplete(() {
      if (identical(_pathChains[pathKey], next)) {
        _pathChains.remove(pathKey);
      }
    });
    _pathChains[pathKey] = next;
    return completer.future;
  }

  @override
  Future<String?> read(String key) => _serialized(() async {
        final file = _resolveFile();
        final needsMigrationCheck =
            !_migrationChecked && _resolveLegacyVault() != null;
        return _withInterprocessLock(
          file,
          () async {
            if (needsMigrationCheck) {
              await _maybeMigrateLegacyOnceUnlocked(file);
            }
            final map = await _readAllUnlocked(file);
            return map[key];
          },
          createDir: needsMigrationCheck,
        );
      });

  @override
  Future<void> write(String key, String value) => _serialized(() async {
        final file = _resolveFile();
        await _withInterprocessLock(file, () async {
          await _maybeMigrateLegacyOnceUnlocked(file);
          final map = await _readAllUnlocked(file, rethrowIoErrors: true);
          map[key] = value;
          await _writeAllUnlocked(file, map);
        });
      });

  @override
  Future<void> delete(String key) => _serialized(() async {
        final file = _resolveFile();
        final needsMigrationCheck =
            !_migrationChecked && _resolveLegacyVault() != null;
        await _withInterprocessLock(
          file,
          () async {
            if (needsMigrationCheck) {
              await _maybeMigrateLegacyOnceUnlocked(file);
            }
            final map = await _readAllUnlocked(file, rethrowIoErrors: true);
            if (!map.containsKey(key)) return;
            map.remove(key);
            await _writeAllUnlocked(file, map);
          },
          createDir: needsMigrationCheck,
        );
      });

  @override
  Future<void> deleteAll() => _serialized(() async {
        final file = _resolveFile();
        final legacy = _resolveLegacyVault();
        final needsLegacyCleanup =
            legacy != null && !await _migrationMarkerFile(file).exists();
        await _withInterprocessLock(
          file,
          () async {
            if (await file.exists()) {
              await file.delete();
            }
            final kf = _keyFile(file);
            if (await kf.exists()) {
              await kf.delete();
            }
            if (needsLegacyCleanup) {
              for (final key in _legacyMigrationKeys) {
                try {
                  await legacy.delete(key).timeout(_legacyMigrationTimeout);
                } catch (_) {
                  // Best-effort cleanup when legacy keyring is unavailable.
                }
              }
            }
          },
          createDir: false,
        );
      });
}

/// Ephemeral PKCE state persisted across Android Custom Tabs / activity
/// recreation so deep-link OAuth callbacks never lose the code verifier.
class PendingOAuthPkce {
  const PendingOAuthPkce({
    required this.codeVerifier,
    required this.state,
    required this.redirectUri,
    required this.createdAt,
  });

  final String codeVerifier;
  final String state;
  final String redirectUri;
  final DateTime createdAt;

  bool isExpired({DateTime? now, Duration ttl = const Duration(minutes: 15)}) {
    final current = (now ?? DateTime.now().toUtc()).toUtc();
    return current.difference(createdAt.toUtc()) > ttl;
  }

  factory PendingOAuthPkce.fromJson(Map<String, dynamic> json) {
    return PendingOAuthPkce(
      codeVerifier: jsonStringOr(json['code_verifier']),
      state: jsonStringOr(json['state']),
      redirectUri: jsonStringOr(json['redirect_uri']),
      createdAt: jsonDateTime(json['created_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'code_verifier': codeVerifier,
        'state': state,
        'redirect_uri': redirectUri,
        'created_at': createdAt.toUtc().toIso8601String(),
      };
}

/// Credential vault keeping OAuth tokens (`oauth_tokens`),
/// device-local direct Qingshuihepan session (`hepan_direct_session`), and
/// short-lived PKCE handshake state in strictly isolated storage namespaces.
///
/// Caches decoded [OAuthTokens] and [HepanDirectSession] in memory and
/// coalesces concurrent cold reads via singleflight futures so hot request and
/// media-fetch paths NEVER repeatedly invoke OS keychains (especially Linux
/// `flutter_secure_storage_linux`, whose `libsecret` calls run synchronously
/// on the GTK main UI thread).
class SecureVault {
  SecureVault({KeyValueVault? backing})
      : _backing = backing ?? defaultBacking();

  /// Chooses the safest non-blocking storage implementation per OS:
  /// - Linux desktop: owner-only (`0700`/`0600`) atomic XDG JSON file
  ///   (eliminates `flutter_secure_storage_linux` GTK main-thread stalls).
  /// - Android / Windows / macOS: native OS secure storage plugin.
  static KeyValueVault defaultBacking() {
    if (!kIsWeb && Platform.isLinux) {
      return LinuxFileKeyValueVault();
    }
    return FlutterSecureStorageVault();
  }

  static const String oauthTokensKey = 'fuckuestc.v1.oauth_tokens';
  static const String mainAccountCredsKey = 'fuckuestc.v1.main_account_creds';
  static const String hepanDirectSessionKey =
      'fuckuestc.v1.hepan_direct_session';
  static const String hepanDirectSessionsKey =
      'fuckuestc.v1.hepan_direct_sessions_v2';
  static const String pendingOAuthPkceKey = 'fuckuestc.v1.pending_oauth_pkce';

  final KeyValueVault _backing;

  bool _oauthLoaded = false;
  OAuthTokens? _oauthCache;
  Future<OAuthTokens?>? _oauthInflightRead;
  Future<void> _oauthWriteChain = Future<void>.value();
  int _oauthGen = 0;
  int _oauthWriteSeq = 0;

  bool _mainCredsLoaded = false;
  MainAccountCredentials? _mainCredsCache;
  Future<MainAccountCredentials?>? _mainCredsInflightRead;
  Future<void> _mainCredsWriteChain = Future<void>.value();
  int _mainCredsGen = 0;
  int _mainCredsWriteSeq = 0;

  bool _hepanLoaded = false;
  HepanDirectVaultState _hepanStateCache = HepanDirectVaultState.empty;
  Future<HepanDirectVaultState>? _hepanInflightRead;
  Future<void> _hepanWriteChain = Future<void>.value();
  int _hepanGen = 0;
  int _hepanWriteSeq = 0;

  /// Drops the in-memory credential cache so the next read re-hydrates from
  /// the underlying [KeyValueVault].
  @visibleForTesting
  void invalidateCache() {
    _oauthGen++;
    _oauthLoaded = false;
    _oauthCache = null;
    _oauthInflightRead = null;

    _mainCredsGen++;
    _mainCredsLoaded = false;
    _mainCredsCache = null;
    _mainCredsInflightRead = null;

    _hepanGen++;
    _hepanLoaded = false;
    _hepanStateCache = HepanDirectVaultState.empty;
    _hepanInflightRead = null;
  }

  Future<OAuthTokens?> readOAuthTokens() {
    if (_oauthLoaded) {
      return Future<OAuthTokens?>.value(_oauthCache);
    }
    final inflight = _oauthInflightRead;
    if (inflight != null) {
      return inflight;
    }
    final readGen = _oauthGen;
    late final Future<OAuthTokens?> future;
    future = _readOAuthTokensFromBacking().then((tokens) {
      if (_oauthGen == readGen) {
        _oauthCache = tokens;
        _oauthLoaded = true;
      }
      return _oauthLoaded ? _oauthCache : tokens;
    }).whenComplete(() {
      if (identical(_oauthInflightRead, future)) {
        _oauthInflightRead = null;
      }
    });
    _oauthInflightRead = future;
    return future;
  }

  Future<OAuthTokens?> _readOAuthTokensFromBacking() async {
    await _oauthWriteChain.catchError((Object _) {});
    final raw = await _backing.read(oauthTokensKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      final map = jsonMap(decoded);
      if (map == null) return null;
      final tokens = OAuthTokens.fromJson(map);
      if (tokens.accessToken.trim().isEmpty) return null;
      return tokens;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeOAuthTokens(OAuthTokens tokens) {
    final myWriteSeq = ++_oauthWriteSeq;
    _oauthGen++;
    _oauthInflightRead = null;
    _oauthLoaded = false;
    final encoded = jsonEncode(tokens.toJson());
    final op = _oauthWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.write(oauthTokensKey, encoded);
      if (_oauthWriteSeq == myWriteSeq) {
        _oauthGen++;
        _oauthCache = tokens;
        _oauthLoaded = true;
      }
    });
    _oauthWriteChain = op;
    return op;
  }

  Future<void> clearOAuthTokens() {
    final myWriteSeq = ++_oauthWriteSeq;
    _oauthGen++;
    _oauthInflightRead = null;
    _oauthLoaded = false;
    _oauthCache = null;
    final op = _oauthWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.delete(oauthTokensKey);
      if (_oauthWriteSeq == myWriteSeq) {
        _oauthGen++;
        _oauthCache = null;
        _oauthLoaded = true;
      }
    });
    _oauthWriteChain = op;
    return op;
  }

  Future<PendingOAuthPkce?> readPendingOAuthPkce({DateTime? now}) async {
    final raw = await _backing.read(pendingOAuthPkceKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      final map = jsonMap(decoded);
      if (map == null) return null;
      final pending = PendingOAuthPkce.fromJson(map);
      if (pending.codeVerifier.trim().isEmpty ||
          pending.state.trim().isEmpty ||
          pending.isExpired(now: now)) {
        await clearPendingOAuthPkce();
        return null;
      }
      return pending;
    } catch (_) {
      return null;
    }
  }

  Future<void> writePendingOAuthPkce(PendingOAuthPkce pending) async {
    await _backing.write(pendingOAuthPkceKey, jsonEncode(pending.toJson()));
  }

  Future<void> clearPendingOAuthPkce() => _backing.delete(pendingOAuthPkceKey);

  Future<MainAccountCredentials?> readMainAccountCreds() {
    if (_mainCredsLoaded) {
      return Future<MainAccountCredentials?>.value(_mainCredsCache);
    }
    final inflight = _mainCredsInflightRead;
    if (inflight != null) return inflight;
    final readGen = _mainCredsGen;
    late final Future<MainAccountCredentials?> future;
    future = _readMainAccountCredsFromBacking().then((creds) {
      if (_mainCredsGen == readGen) {
        _mainCredsCache = creds;
        _mainCredsLoaded = true;
      }
      return _mainCredsLoaded ? _mainCredsCache : creds;
    }).whenComplete(() {
      if (identical(_mainCredsInflightRead, future)) {
        _mainCredsInflightRead = null;
      }
    });
    _mainCredsInflightRead = future;
    return future;
  }

  Future<MainAccountCredentials?> _readMainAccountCredsFromBacking() async {
    await _mainCredsWriteChain.catchError((Object _) {});
    final raw = await _backing.read(mainAccountCredsKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonMap(jsonDecode(raw));
      if (map == null) return null;
      final creds = MainAccountCredentials.fromJson(map);
      return creds.isValid ? creds : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeMainAccountCreds(MainAccountCredentials creds) {
    final myWriteSeq = ++_mainCredsWriteSeq;
    _mainCredsGen++;
    _mainCredsInflightRead = null;
    _mainCredsLoaded = false;
    final encoded = jsonEncode(creds.toJson());
    final op = _mainCredsWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.write(mainAccountCredsKey, encoded);
      if (_mainCredsWriteSeq == myWriteSeq) {
        _mainCredsGen++;
        _mainCredsCache = creds;
        _mainCredsLoaded = true;
      }
    });
    _mainCredsWriteChain = op;
    return op;
  }

  Future<void> clearMainAccountCreds() {
    final myWriteSeq = ++_mainCredsWriteSeq;
    _mainCredsGen++;
    _mainCredsInflightRead = null;
    _mainCredsLoaded = false;
    _mainCredsCache = null;
    final op = _mainCredsWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.delete(mainAccountCredsKey);
      if (_mainCredsWriteSeq == myWriteSeq) {
        _mainCredsGen++;
        _mainCredsCache = null;
        _mainCredsLoaded = true;
      }
    });
    _mainCredsWriteChain = op;
    return op;
  }

  Future<HepanDirectVaultState> readHepanVaultState() {
    if (_hepanLoaded) {
      return Future<HepanDirectVaultState>.value(_hepanStateCache);
    }
    final inflight = _hepanInflightRead;
    if (inflight != null) {
      return inflight;
    }
    final readGen = _hepanGen;
    late final Future<HepanDirectVaultState> future;
    future = _readHepanVaultStateFromBacking().then((state) {
      if (_hepanGen == readGen) {
        _hepanStateCache = state;
        _hepanLoaded = true;
      }
      return _hepanLoaded ? _hepanStateCache : state;
    }).whenComplete(() {
      if (identical(_hepanInflightRead, future)) {
        _hepanInflightRead = null;
      }
    });
    _hepanInflightRead = future;
    return future;
  }

  Future<HepanDirectVaultState> _readHepanVaultStateRawFromBacking() async {
    final rawPrimary = await _backing.read(hepanDirectSessionKey);
    if (rawPrimary != null && rawPrimary.trim().isNotEmpty) {
      try {
        final map = jsonMap(jsonDecode(rawPrimary));
        if (map == null) return HepanDirectVaultState.empty;
        if (map.containsKey('accounts')) {
          return HepanDirectVaultState.fromJson(map);
        }
        final legacySession = HepanDirectSession.fromJson(map);
        if (!legacySession.isValid) return HepanDirectVaultState.empty;
        return HepanDirectVaultState(
          activeBbsUid: legacySession.bbsUid,
          accounts: <int, HepanDirectAccountEntry>{
            legacySession.bbsUid:
                HepanDirectAccountEntry(session: legacySession),
          },
        );
      } catch (_) {
        // Corrupt primary key fails closed cleanly.
        return HepanDirectVaultState.empty;
      }
    }
    // Compatibility fallback if an earlier build wrote to v2 auxiliary key.
    final rawV2 = await _backing.read(hepanDirectSessionsKey);
    if (rawV2 != null && rawV2.trim().isNotEmpty) {
      try {
        final map = jsonMap(jsonDecode(rawV2));
        if (map != null) {
          return HepanDirectVaultState.fromJson(map);
        }
      } catch (_) {}
    }
    return HepanDirectVaultState.empty;
  }

  Future<HepanDirectVaultState> _readHepanVaultStateFromBacking() async {
    await _hepanWriteChain.catchError((Object _) {});
    return _readHepanVaultStateRawFromBacking();
  }

  Future<void> _mutateHepanVaultState(
    HepanDirectVaultState Function(HepanDirectVaultState current) transform,
  ) {
    final myWriteSeq = ++_hepanWriteSeq;
    _hepanGen++;
    _hepanInflightRead = null;
    _hepanLoaded = false;
    final op = _hepanWriteChain.catchError((Object _) {}).then((_) async {
      // Always consume the latest committed state directly from backing inside
      // the serialized chain so concurrent mutations NEVER read a stale cache.
      final current = await _readHepanVaultStateRawFromBacking();
      final next = transform(current);
      if (next.isEmpty) {
        await _backing.delete(hepanDirectSessionKey);
        await _backing.delete(hepanDirectSessionsKey);
      } else {
        await _backing.write(
          hepanDirectSessionKey,
          jsonEncode(next.toJson()),
        );
        await _backing.delete(hepanDirectSessionsKey);
      }
      if (_hepanWriteSeq == myWriteSeq) {
        _hepanGen++;
        _hepanStateCache = next;
        _hepanLoaded = true;
      }
    });
    _hepanWriteChain = op;
    return op;
  }

  Future<HepanDirectSession?> readHepanSession() async {
    final state = await readHepanVaultState();
    return state.activeSession;
  }

  Future<HepanDirectSession?> readHepanSessionByUid(int bbsUid) async {
    final state = await readHepanVaultState();
    return state.accounts[bbsUid]?.session;
  }

  Future<HepanDirectAccountEntry?> readHepanEntryByUid(int bbsUid) async {
    final state = await readHepanVaultState();
    return state.accounts[bbsUid];
  }

  Future<void> writeHepanSession(
    HepanDirectSession session, {
    bool makeActive = true,
    String? savedLoginUsername,
    String? savedPassword,
    bool clearSavedPassword = false,
  }) {
    return _mutateHepanVaultState((current) {
      final existing = current.accounts[session.bbsUid];
      final nextUser = clearSavedPassword
          ? null
          : ((savedLoginUsername != null && savedLoginUsername.trim().isNotEmpty)
              ? savedLoginUsername.trim()
              : existing?.savedLoginUsername);
      final nextPw = clearSavedPassword
          ? null
          : ((savedPassword != null && savedPassword.isNotEmpty)
              ? savedPassword
              : existing?.savedPassword);
      final nextAccounts =
          Map<int, HepanDirectAccountEntry>.from(current.accounts);
      nextAccounts[session.bbsUid] = HepanDirectAccountEntry(
        session: session,
        savedLoginUsername: nextUser,
        savedPassword: nextPw,
      );
      // Only auto-activate on makeActive=false when the vault was completely
      // empty; preserve an explicitly inactive vault (activeBbsUid == null when
      // other accounts exist) so background keepalive cookie refreshes never
      // silently promote a secondary account to active.
      final int? nextActive;
      if (makeActive) {
        nextActive = session.bbsUid;
      } else if (current.accounts.isEmpty) {
        nextActive = session.bbsUid;
      } else if (current.activeBbsUid != null &&
          nextAccounts.containsKey(current.activeBbsUid)) {
        nextActive = current.activeBbsUid;
      } else {
        nextActive = null;
      }
      return HepanDirectVaultState(
        activeBbsUid: nextActive,
        accounts: Map<int, HepanDirectAccountEntry>.unmodifiable(nextAccounts),
      );
    });
  }

  Future<HepanDirectSession?> switchActiveHepanSession(int bbsUid) async {
    await _mutateHepanVaultState((current) {
      if (!current.accounts.containsKey(bbsUid)) return current;
      return HepanDirectVaultState(
        activeBbsUid: bbsUid,
        accounts: current.accounts,
      );
    });
    return readHepanSession();
  }

  Future<void> clearHepanSavedPassword(int bbsUid) {
    return _mutateHepanVaultState((current) {
      final entry = current.accounts[bbsUid];
      if (entry == null || !entry.hasSavedPassword) return current;
      final nextAccounts =
          Map<int, HepanDirectAccountEntry>.from(current.accounts);
      nextAccounts[bbsUid] = entry.copyWith(clearSavedPassword: true);
      return HepanDirectVaultState(
        activeBbsUid: current.activeBbsUid,
        accounts: Map<int, HepanDirectAccountEntry>.unmodifiable(nextAccounts),
      );
    });
  }

  Future<void> removeHepanSession(
    int bbsUid, {
    bool promoteFallback = true,
  }) {
    return _mutateHepanVaultState((current) {
      if (!current.accounts.containsKey(bbsUid)) return current;
      final nextAccounts =
          Map<int, HepanDirectAccountEntry>.from(current.accounts)
            ..remove(bbsUid);
      if (nextAccounts.isEmpty) {
        return HepanDirectVaultState.empty;
      }
      final nextActive = current.activeBbsUid == bbsUid
          ? (promoteFallback ? nextAccounts.keys.first : null)
          : current.activeBbsUid;
      return HepanDirectVaultState(
        activeBbsUid: nextActive,
        accounts: Map<int, HepanDirectAccountEntry>.unmodifiable(nextAccounts),
      );
    });
  }

  Future<void> clearHepanSession() {
    final myWriteSeq = ++_hepanWriteSeq;
    _hepanGen++;
    _hepanInflightRead = null;
    _hepanLoaded = false;
    _hepanStateCache = HepanDirectVaultState.empty;
    final op = _hepanWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.delete(hepanDirectSessionsKey);
      await _backing.delete(hepanDirectSessionKey);
      if (_hepanWriteSeq == myWriteSeq) {
        _hepanGen++;
        _hepanStateCache = HepanDirectVaultState.empty;
        _hepanLoaded = true;
      }
    });
    _hepanWriteChain = op;
    return op;
  }

  /// Clears all namespaces cleanly.
  Future<void> clearAll() async {
    await clearOAuthTokens();
    await clearMainAccountCreds();
    await clearPendingOAuthPkce();
    await clearHepanSession();
  }
}
