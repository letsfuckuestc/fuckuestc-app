import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
class SecureVault {
  SecureVault({KeyValueVault? backing})
      : _backing = backing ?? FlutterSecureStorageVault();

  static const String oauthTokensKey = 'fuckuestc.v1.oauth_tokens';
  static const String hepanDirectSessionKey =
      'fuckuestc.v1.hepan_direct_session';
  static const String pendingOAuthPkceKey = 'fuckuestc.v1.pending_oauth_pkce';

  final KeyValueVault _backing;

  Future<OAuthTokens?> readOAuthTokens() async {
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

  Future<void> writeOAuthTokens(OAuthTokens tokens) async {
    await _backing.write(oauthTokensKey, jsonEncode(tokens.toJson()));
  }

  Future<void> clearOAuthTokens() => _backing.delete(oauthTokensKey);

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

  Future<HepanDirectSession?> readHepanSession() async {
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

  Future<void> writeHepanSession(HepanDirectSession session) async {
    await _backing.write(hepanDirectSessionKey, jsonEncode(session.toJson()));
  }

  Future<void> clearHepanSession() => _backing.delete(hepanDirectSessionKey);

  /// Clears all namespaces cleanly.
  Future<void> clearAll() async {
    await clearOAuthTokens();
    await clearPendingOAuthPkce();
    await clearHepanSession();
  }
}
