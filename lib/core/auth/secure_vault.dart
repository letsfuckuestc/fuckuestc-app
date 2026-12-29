import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:meta/meta.dart';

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
/// - Linux `libsecret`
/// - Windows DPAPI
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
      : _backing = backing ?? FlutterSecureStorageVault();

  static const String oauthTokensKey = 'fuckuestc.v1.oauth_tokens';
  static const String hepanDirectSessionKey =
      'fuckuestc.v1.hepan_direct_session';
  static const String pendingOAuthPkceKey = 'fuckuestc.v1.pending_oauth_pkce';

  final KeyValueVault _backing;

  bool _oauthLoaded = false;
  OAuthTokens? _oauthCache;
  Future<OAuthTokens?>? _oauthInflightRead;
  Future<void> _oauthWriteChain = Future<void>.value();
  int _oauthGen = 0;
  int _oauthWriteSeq = 0;

  bool _hepanLoaded = false;
  HepanDirectSession? _hepanCache;
  Future<HepanDirectSession?>? _hepanInflightRead;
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

    _hepanGen++;
    _hepanLoaded = false;
    _hepanCache = null;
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

  Future<HepanDirectSession?> readHepanSession() {
    if (_hepanLoaded) {
      return Future<HepanDirectSession?>.value(_hepanCache);
    }
    final inflight = _hepanInflightRead;
    if (inflight != null) {
      return inflight;
    }
    final readGen = _hepanGen;
    late final Future<HepanDirectSession?> future;
    future = _readHepanSessionFromBacking().then((session) {
      if (_hepanGen == readGen) {
        _hepanCache = session;
        _hepanLoaded = true;
      }
      return _hepanLoaded ? _hepanCache : session;
    }).whenComplete(() {
      if (identical(_hepanInflightRead, future)) {
        _hepanInflightRead = null;
      }
    });
    _hepanInflightRead = future;
    return future;
  }

  Future<HepanDirectSession?> _readHepanSessionFromBacking() async {
    await _hepanWriteChain.catchError((Object _) {});
    final raw = await _backing.read(hepanDirectSessionKey);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      final map = jsonMap(decoded);
      if (map == null) return null;
      final session = HepanDirectSession.fromJson(map);
      if (!session.isValid) return null;
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<void> writeHepanSession(HepanDirectSession session) {
    final myWriteSeq = ++_hepanWriteSeq;
    _hepanGen++;
    _hepanInflightRead = null;
    _hepanLoaded = false;
    final encoded = jsonEncode(session.toJson());
    final op = _hepanWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.write(hepanDirectSessionKey, encoded);
      if (_hepanWriteSeq == myWriteSeq) {
        _hepanGen++;
        _hepanCache = session;
        _hepanLoaded = true;
      }
    });
    _hepanWriteChain = op;
    return op;
  }

  Future<void> clearHepanSession() {
    final myWriteSeq = ++_hepanWriteSeq;
    _hepanGen++;
    _hepanInflightRead = null;
    _hepanLoaded = false;
    _hepanCache = null;
    final op = _hepanWriteChain.catchError((Object _) {}).then((_) async {
      await _backing.delete(hepanDirectSessionKey);
      if (_hepanWriteSeq == myWriteSeq) {
        _hepanGen++;
        _hepanCache = null;
        _hepanLoaded = true;
      }
    });
    _hepanWriteChain = op;
    return op;
  }

  /// Clears all namespaces cleanly.
  Future<void> clearAll() async {
    await clearOAuthTokens();
    await clearPendingOAuthPkce();
    await clearHepanSession();
  }
}
