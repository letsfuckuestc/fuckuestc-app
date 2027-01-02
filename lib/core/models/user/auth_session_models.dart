import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';

const _mapEq = MapEquality<dynamic, dynamic>();

/// Single device-local direct Qingshuihepan account entry combining its live
/// session and optional OS-encrypted login credentials for automatic renewal.
@immutable
class HepanDirectAccountEntry {
  const HepanDirectAccountEntry({
    required this.session,
    this.savedLoginUsername,
    this.savedPassword,
  });

  final HepanDirectSession session;
  final String? savedLoginUsername;
  final String? savedPassword;

  int get bbsUid => session.bbsUid;
  String get bbsUsername => session.bbsUsername;

  bool get hasSavedPassword =>
      (savedLoginUsername ?? '').trim().isNotEmpty &&
      (savedPassword ?? '').isNotEmpty;

  HepanDirectAccountEntry copyWith({
    HepanDirectSession? session,
    String? savedLoginUsername,
    String? savedPassword,
    bool clearSavedPassword = false,
  }) {
    return HepanDirectAccountEntry(
      session: session ?? this.session,
      savedLoginUsername: clearSavedPassword
          ? null
          : (savedLoginUsername ?? this.savedLoginUsername),
      savedPassword: clearSavedPassword
          ? null
          : (savedPassword ?? this.savedPassword),
    );
  }

  factory HepanDirectAccountEntry.fromJson(Map<String, dynamic> json) {
    final sessMap = jsonMap(json['session']) ?? json;
    return HepanDirectAccountEntry(
      session: HepanDirectSession.fromJson(sessMap),
      savedLoginUsername: jsonString(json['saved_login_username']),
      savedPassword: jsonString(json['saved_password']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'session': session.toJson(),
        if (hasSavedPassword) 'saved_login_username': savedLoginUsername,
        if (hasSavedPassword) 'saved_password': savedPassword,
      };

  @override
  String toString() =>
      'HepanDirectAccountEntry(bbsUid: $bbsUid, bbsUsername: $bbsUsername, '
      'hasSavedPassword: $hasSavedPassword)';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HepanDirectAccountEntry &&
          other.session == session &&
          other.savedLoginUsername == savedLoginUsername &&
          other.savedPassword == savedPassword);

  @override
  int get hashCode => Object.hash(session, savedLoginUsername, savedPassword);
}

/// Multi-account device-local direct Qingshuihepan vault snapshot (v2).
@immutable
class HepanDirectVaultState {
  const HepanDirectVaultState({
    this.activeBbsUid,
    this.accounts = const <int, HepanDirectAccountEntry>{},
  });

  static const HepanDirectVaultState empty = HepanDirectVaultState();

  final int? activeBbsUid;
  final Map<int, HepanDirectAccountEntry> accounts;

  bool get isEmpty => accounts.isEmpty;
  bool get isNotEmpty => accounts.isNotEmpty;

  HepanDirectAccountEntry? get activeEntry {
    if (accounts.isEmpty || activeBbsUid == null) return null;
    return accounts[activeBbsUid];
  }

  HepanDirectSession? get activeSession => activeEntry?.session;

  /// Returns all valid entries ordered with active account first, then newest.
  List<HepanDirectAccountEntry> get orderedEntries {
    if (accounts.isEmpty) return const <HepanDirectAccountEntry>[];
    final list = accounts.values.toList(growable: true);
    list.sort((a, b) {
      final aActive = a.bbsUid == activeBbsUid ? 0 : 1;
      final bActive = b.bbsUid == activeBbsUid ? 0 : 1;
      if (aActive != bActive) return aActive.compareTo(bActive);
      return b.session.refreshedAt.compareTo(a.session.refreshedAt);
    });
    return List<HepanDirectAccountEntry>.unmodifiable(list);
  }

  factory HepanDirectVaultState.fromJson(Map<String, dynamic> json) {
    final hasExplicitActive = json.containsKey('active_bbs_uid');
    final activeUid = jsonInt(json['active_bbs_uid']);
    final rawMap = jsonMap(json['accounts']) ?? const <String, dynamic>{};
    final out = <int, HepanDirectAccountEntry>{};
    for (final val in rawMap.values) {
      final entryMap = jsonMap(val);
      if (entryMap == null) continue;
      final entry = HepanDirectAccountEntry.fromJson(entryMap);
      if (entry.session.isValid) {
        out[entry.bbsUid] = entry;
      }
    }
    final resolvedActive = (activeUid != null && out.containsKey(activeUid))
        ? activeUid
        : (hasExplicitActive ? null : (out.isNotEmpty ? out.keys.first : null));
    return HepanDirectVaultState(
      activeBbsUid: resolvedActive,
      accounts: Map<int, HepanDirectAccountEntry>.unmodifiable(out),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'active_bbs_uid': activeBbsUid,
        'accounts': <String, dynamic>{
          for (final e in accounts.entries) e.key.toString(): e.value.toJson(),
        },
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HepanDirectVaultState &&
          other.activeBbsUid == activeBbsUid &&
          _mapEq.equals(other.accounts, accounts));

  @override
  int get hashCode => Object.hash(activeBbsUid, _mapEq.hash(accounts));
}

/// Device-local direct Qingshuihepan session stored exclusively inside OS secure
/// storage and ONLY sent to `https://bbs.uestc.edu.cn`.
@immutable
class HepanDirectSession {
  const HepanDirectSession({
    required this.bbsUid,
    required this.bbsUsername,
    required this.authorization,
    required this.cookie,
    required this.refreshedAt,
    this.authChannel = 'webview',
  });

  final int bbsUid;
  final String bbsUsername;
  final String authorization;
  final String cookie;
  final DateTime refreshedAt;
  final String authChannel;

  bool get isValid =>
      bbsUid > 0 &&
      authorization.trim().isNotEmpty &&
      cookie.trim().isNotEmpty;

  factory HepanDirectSession.fromJson(Map<String, dynamic> json) {
    return HepanDirectSession(
      bbsUid: jsonIntOr(json['bbs_uid'], 0),
      bbsUsername: jsonStringOr(json['bbs_username']),
      authorization: jsonStringOr(json['authorization']),
      cookie: jsonStringOr(json['cookie']),
      refreshedAt: jsonDateTime(json['refreshed_at']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      authChannel: jsonStringOr(json['auth_channel'], 'webview'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'bbs_uid': bbsUid,
        'bbs_username': bbsUsername,
        'authorization': authorization,
        'cookie': cookie,
        'refreshed_at': refreshedAt.toUtc().toIso8601String(),
        'auth_channel': authChannel,
      };

  HepanDirectSession copyWith({
    int? bbsUid,
    String? bbsUsername,
    String? authorization,
    String? cookie,
    DateTime? refreshedAt,
    String? authChannel,
  }) {
    return HepanDirectSession(
      bbsUid: bbsUid ?? this.bbsUid,
      bbsUsername: bbsUsername ?? this.bbsUsername,
      authorization: authorization ?? this.authorization,
      cookie: cookie ?? this.cookie,
      refreshedAt: refreshedAt ?? this.refreshedAt,
      authChannel: authChannel ?? this.authChannel,
    );
  }

  @override
  String toString() =>
      'HepanDirectSession(bbsUid: $bbsUid, bbsUsername: $bbsUsername, '
      'authChannel: $authChannel, authorization: [REDACTED], cookie: [REDACTED])';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is HepanDirectSession &&
            other.bbsUid == bbsUid &&
            other.bbsUsername == bbsUsername &&
            other.authorization == authorization &&
            other.cookie == cookie &&
            other.refreshedAt == refreshedAt &&
            other.authChannel == authChannel);
  }

  @override
  int get hashCode => Object.hash(
        bbsUid,
        bbsUsername,
        authorization,
        cookie,
        refreshedAt,
        authChannel,
      );
}

/// OAuth 2.0 token bundle stored in the isolated `oauth_tokens` vault namespace.
@immutable
class OAuthTokens {
  const OAuthTokens({
    required this.accessToken,
    this.refreshToken,
    this.tokenType = 'Bearer',
    this.scope,
    this.expiresAt,
    this.clientId,
    this.updatedAt,
  });

  final String accessToken;
  final String? refreshToken;
  final String tokenType;
  final String? scope;
  final DateTime? expiresAt;
  final String? clientId;
  final DateTime? updatedAt;

  bool isExpiredOrExpiringSoon({
    DateTime? now,
    Duration leeway = const Duration(seconds: 60),
  }) {
    final exp = expiresAt;
    if (exp == null) return false;
    final current = (now ?? DateTime.now().toUtc()).toUtc();
    return !exp.toUtc().isAfter(current.add(leeway));
  }

  bool get canRefresh => (refreshToken ?? '').trim().isNotEmpty;

  factory OAuthTokens.fromJson(Map<String, dynamic> json) {
    return OAuthTokens(
      accessToken: jsonStringOr(json['access_token']),
      refreshToken: jsonString(json['refresh_token']),
      tokenType: jsonStringOr(json['token_type'], 'Bearer'),
      scope: jsonString(json['scope']),
      expiresAt: jsonDateTime(json['expires_at']),
      clientId: jsonString(json['client_id']),
      updatedAt: jsonDateTime(json['updated_at']),
    );
  }

  /// Parses an RFC 6749 `/oauth/token` JSON response containing `expires_in`.
  factory OAuthTokens.fromTokenEndpoint(
    Map<String, dynamic> json, {
    String? previousRefreshToken,
    String? clientId,
    DateTime? now,
  }) {
    final current = (now ?? DateTime.now().toUtc()).toUtc();
    final expiresIn = jsonInt(json['expires_in']);
    final explicitExpiresAt = jsonDateTime(json['expires_at']);
    final computedExpiresAt = explicitExpiresAt ??
        (expiresIn != null && expiresIn > 0
            ? current.add(Duration(seconds: expiresIn))
            : null);
    final nextRefresh = jsonString(json['refresh_token']);
    return OAuthTokens(
      accessToken: jsonStringOr(json['access_token']),
      refreshToken:
          (nextRefresh != null && nextRefresh.trim().isNotEmpty)
              ? nextRefresh.trim()
              : previousRefreshToken,
      tokenType: jsonStringOr(json['token_type'], 'Bearer'),
      scope: jsonString(json['scope']),
      expiresAt: computedExpiresAt,
      clientId: jsonString(json['client_id']) ?? clientId,
      updatedAt: current,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'token_type': tokenType,
        'scope': scope,
        'expires_at': expiresAt?.toUtc().toIso8601String(),
        'client_id': clientId,
        'updated_at': updatedAt?.toUtc().toIso8601String(),
      };

  OAuthTokens copyWith({
    String? accessToken,
    String? refreshToken,
    bool clearRefreshToken = false,
    String? tokenType,
    String? scope,
    DateTime? expiresAt,
    String? clientId,
    DateTime? updatedAt,
  }) {
    return OAuthTokens(
      accessToken: accessToken ?? this.accessToken,
      refreshToken:
          clearRefreshToken ? null : (refreshToken ?? this.refreshToken),
      tokenType: tokenType ?? this.tokenType,
      scope: scope ?? this.scope,
      expiresAt: expiresAt ?? this.expiresAt,
      clientId: clientId ?? this.clientId,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  String toString() =>
      'OAuthTokens(tokenType: $tokenType, scope: $scope, '
      'expiresAt: $expiresAt, accessToken: [REDACTED], refreshToken: [REDACTED])';

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is OAuthTokens &&
            other.accessToken == accessToken &&
            other.refreshToken == refreshToken &&
            other.tokenType == tokenType &&
            other.scope == scope &&
            other.expiresAt == expiresAt &&
            other.clientId == clientId &&
            other.updatedAt == updatedAt);
  }

  @override
  int get hashCode => Object.hash(
        accessToken,
        refreshToken,
        tokenType,
        scope,
        expiresAt,
        clientId,
        updatedAt,
      );
}
