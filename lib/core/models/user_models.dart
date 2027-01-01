import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'json_helpers.dart';

const _listEq = ListEquality<dynamic>();
const _mapEq = MapEquality<dynamic, dynamic>();

/// Authenticated FuckUESTC account summary returned by `/api/app/bootstrap`
/// and `/oauth/userinfo`.
@immutable
class AppUser {
  const AppUser({
    required this.id,
    required this.username,
    this.avatarUrl,
    this.roles = const <String>[],
  });

  final int id;
  final String username;
  final String? avatarUrl;
  final List<String> roles;

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: jsonIntOr(json['id'] ?? json['sub'] ?? json['user_id'], 0),
      username: jsonStringOr(json['username'] ?? json['name']),
      avatarUrl: jsonString(json['avatar_url']),
      roles: jsonStringList(json['roles']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'username': username,
        'avatar_url': avatarUrl,
        'roles': roles,
      };

  AppUser copyWith({
    int? id,
    String? username,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    List<String>? roles,
  }) {
    return AppUser(
      id: id ?? this.id,
      username: username ?? this.username,
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
      roles: roles ?? this.roles,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AppUser &&
            other.id == id &&
            other.username == username &&
            other.avatarUrl == avatarUrl &&
            _listEq.equals(other.roles, roles));
  }

  @override
  int get hashCode =>
      Object.hash(id, username, avatarUrl, _listEq.hash(roles));
}

/// Public Qingshuihepan account binding metadata linked on `bbs.fuckuestc.com`.
@immutable
class BbsBindingInfo {
  const BbsBindingInfo({
    this.id = 0,
    required this.bbsUid,
    required this.bbsUsername,
    this.showBbsAccount = true,
    this.isPrimary = true,
    this.verifiedAt,
    this.credStatus,
    this.savedPasswordEnabled = false,
  });

  final int id;
  final int bbsUid;
  final String bbsUsername;
  final bool showBbsAccount;
  final bool isPrimary;
  final int? verifiedAt;
  final String? credStatus;
  final bool savedPasswordEnabled;

  /// True when the server holds either an active upstream session or an
  /// opt-in encrypted password capable of renewing it automatically.
  bool get hasServerSession =>
      bbsUid > 0 && (credStatus == 'valid' || savedPasswordEnabled);

  factory BbsBindingInfo.fromJson(Map<String, dynamic> json) {
    return BbsBindingInfo(
      id: jsonIntOr(json['id'] ?? json['binding_id'], 0),
      bbsUid: jsonIntOr(json['bbs_uid'], 0),
      bbsUsername: jsonStringOr(json['bbs_username']),
      showBbsAccount: jsonBool(
        json['show_bbs_account'] ?? json['show_public_binding'],
        fallback: true,
      ),
      isPrimary: jsonBool(json['is_primary'], fallback: true),
      verifiedAt: jsonInt(json['verified_at']),
      credStatus: jsonString(json['cred_status']),
      savedPasswordEnabled: jsonBool(json['saved_password_enabled']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id > 0) 'id': id,
        if (id > 0) 'binding_id': id,
        'bbs_uid': bbsUid,
        'bbs_username': bbsUsername,
        'show_bbs_account': showBbsAccount,
        'is_primary': isPrimary,
        if (verifiedAt != null) 'verified_at': verifiedAt,
        if (credStatus != null) 'cred_status': credStatus,
        'saved_password_enabled': savedPasswordEnabled,
      };

  BbsBindingInfo copyWith({
    int? id,
    int? bbsUid,
    String? bbsUsername,
    bool? showBbsAccount,
    bool? isPrimary,
    int? verifiedAt,
    String? credStatus,
    bool? savedPasswordEnabled,
  }) {
    return BbsBindingInfo(
      id: id ?? this.id,
      bbsUid: bbsUid ?? this.bbsUid,
      bbsUsername: bbsUsername ?? this.bbsUsername,
      showBbsAccount: showBbsAccount ?? this.showBbsAccount,
      isPrimary: isPrimary ?? this.isPrimary,
      verifiedAt: verifiedAt ?? this.verifiedAt,
      credStatus: credStatus ?? this.credStatus,
      savedPasswordEnabled: savedPasswordEnabled ?? this.savedPasswordEnabled,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is BbsBindingInfo &&
            other.id == id &&
            other.bbsUid == bbsUid &&
            other.bbsUsername == bbsUsername &&
            other.showBbsAccount == showBbsAccount &&
            other.isPrimary == isPrimary &&
            other.verifiedAt == verifiedAt &&
            other.credStatus == credStatus &&
            other.savedPasswordEnabled == savedPasswordEnabled);
  }

  @override
  int get hashCode => Object.hash(
        id,
        bbsUid,
        bbsUsername,
        showBbsAccount,
        isPrimary,
        verifiedAt,
        credStatus,
        savedPasswordEnabled,
      );
}

/// Response from `GET /api/app/bootstrap`.
@immutable
class AppBootstrap {
  const AppBootstrap({
    required this.user,
    this.bbsBinding,
    this.bbsBindings = const <BbsBindingInfo>[],
    this.maxBbsBindings,
    this.likedCount = 0,
    this.followingCount = 0,
    this.bookmarkCount = 0,
    this.replyEnabled = true,
    this.clientReportEnabled = true,
    this.isTrustedReporter = false,
  });

  final AppUser user;
  final BbsBindingInfo? bbsBinding;
  final List<BbsBindingInfo> bbsBindings;
  final int? maxBbsBindings;
  final int likedCount;
  final int followingCount;
  final int bookmarkCount;
  final bool replyEnabled;
  final bool clientReportEnabled;
  final bool isTrustedReporter;

  bool get hasMaxBbsBindings => (maxBbsBindings ?? 0) > 0;

  /// Effective ordered bindings list (active/primary first), guaranteeing
  /// backwards-compatibility even when only singular [bbsBinding] was set.
  List<BbsBindingInfo> get effectiveBindings {
    if (bbsBindings.isNotEmpty) return bbsBindings;
    if (bbsBinding != null && bbsBinding!.bbsUid > 0) {
      return <BbsBindingInfo>[bbsBinding!];
    }
    return const <BbsBindingInfo>[];
  }

  factory AppBootstrap.fromJson(Map<String, dynamic> json) {
    final userMap = jsonMap(json['user']) ?? const <String, dynamic>{};
    final bindingMap = jsonMap(json['bbs_binding'] ?? json['binding']);
    final parsedSingle =
        bindingMap != null && jsonIntOr(bindingMap['bbs_uid'], 0) > 0
            ? BbsBindingInfo.fromJson(bindingMap)
            : null;
    final parsedList = jsonList(json['bbs_bindings'] ?? json['bindings'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(BbsBindingInfo.fromJson)
        .where((b) => b.bbsUid > 0)
        .toList(growable: false);
    final effectiveList = parsedList.isNotEmpty
        ? parsedList
        : (parsedSingle != null
            ? <BbsBindingInfo>[parsedSingle]
            : const <BbsBindingInfo>[]);
    final resolvedPrimary = parsedSingle ??
        (effectiveList.isNotEmpty ? effectiveList.first : null);
    final rawMaxBbs = jsonInt(json['max_bbs_bindings']);
    return AppBootstrap(
      user: AppUser.fromJson(userMap),
      bbsBinding: resolvedPrimary,
      bbsBindings: effectiveList,
      maxBbsBindings: (rawMaxBbs != null && rawMaxBbs > 0) ? rawMaxBbs : null,
      likedCount: jsonIntOr(json['liked_count'], 0),
      followingCount: jsonIntOr(json['following_count'], 0),
      bookmarkCount: jsonIntOr(json['bookmark_count'], 0),
      replyEnabled: jsonBool(json['reply_enabled'], fallback: true),
      clientReportEnabled:
          jsonBool(json['client_report_enabled'], fallback: true),
      isTrustedReporter: jsonBool(
        json['is_trusted_reporter'] ?? userMap['is_trusted_reporter'],
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'user': user.toJson(),
        'bbs_binding': bbsBinding?.toJson(),
        'bbs_bindings':
            effectiveBindings.map((b) => b.toJson()).toList(growable: false),
        'max_bbs_bindings': maxBbsBindings,
        'liked_count': likedCount,
        'following_count': followingCount,
        'bookmark_count': bookmarkCount,
        'reply_enabled': replyEnabled,
        'client_report_enabled': clientReportEnabled,
        'is_trusted_reporter': isTrustedReporter,
      };

  AppBootstrap copyWith({
    AppUser? user,
    BbsBindingInfo? bbsBinding,
    bool clearBbsBinding = false,
    List<BbsBindingInfo>? bbsBindings,
    int? maxBbsBindings,
    int? likedCount,
    int? followingCount,
    int? bookmarkCount,
    bool? replyEnabled,
    bool? clientReportEnabled,
    bool? isTrustedReporter,
  }) {
    final nextBinding =
        clearBbsBinding ? null : (bbsBinding ?? this.bbsBinding);
    final nextList = bbsBindings ??
        (clearBbsBinding
            ? const <BbsBindingInfo>[]
            : (bbsBinding != null && this.bbsBindings.isEmpty
                ? <BbsBindingInfo>[bbsBinding]
                : this.bbsBindings));
    return AppBootstrap(
      user: user ?? this.user,
      bbsBinding: nextBinding,
      bbsBindings: nextList,
      maxBbsBindings: maxBbsBindings ?? this.maxBbsBindings,
      likedCount: likedCount ?? this.likedCount,
      followingCount: followingCount ?? this.followingCount,
      bookmarkCount: bookmarkCount ?? this.bookmarkCount,
      replyEnabled: replyEnabled ?? this.replyEnabled,
      clientReportEnabled: clientReportEnabled ?? this.clientReportEnabled,
      isTrustedReporter: isTrustedReporter ?? this.isTrustedReporter,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AppBootstrap &&
            other.user == user &&
            other.bbsBinding == bbsBinding &&
            _listEq.equals(other.bbsBindings, bbsBindings) &&
            other.maxBbsBindings == maxBbsBindings &&
            other.likedCount == likedCount &&
            other.followingCount == followingCount &&
            other.bookmarkCount == bookmarkCount &&
            other.replyEnabled == replyEnabled &&
            other.clientReportEnabled == clientReportEnabled &&
            other.isTrustedReporter == isTrustedReporter);
  }

  @override
  int get hashCode => Object.hash(
        user,
        bbsBinding,
        _listEq.hash(bbsBindings),
        maxBbsBindings,
        likedCount,
        followingCount,
        bookmarkCount,
        replyEnabled,
        clientReportEnabled,
        isTrustedReporter,
      );
}

/// Opt-in device-local encrypted credentials for the FuckUESTC main account,
/// enabling silent automatic re-login when OAuth refresh tokens expire.
@immutable
class MainAccountCredentials {
  const MainAccountCredentials({
    required this.username,
    required this.password,
  });

  final String username;
  final String password;

  bool get isValid => username.trim().isNotEmpty && password.isNotEmpty;

  factory MainAccountCredentials.fromJson(Map<String, dynamic> json) {
    return MainAccountCredentials(
      username: jsonStringOr(json['username']),
      password: jsonStringOr(json['password']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'username': username,
        'password': password,
      };

  @override
  String toString() =>
      'MainAccountCredentials(username: $username, password: [REDACTED])';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MainAccountCredentials &&
          other.username == username &&
          other.password == password);

  @override
  int get hashCode => Object.hash(username, password);
}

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

/// Author profile metadata returned by `GET /api/authors/<uid>`.
@immutable
class AuthorProfile {
  const AuthorProfile({
    required this.uid,
    required this.username,
    this.avatarUrl,
    this.groupTitle,
    this.registerTime,
    this.onlineTime,
    this.posts = 0,
    this.threads = 0,
    this.credits = 0,
    this.waterDrops = 0,
    this.signature,
    this.isFollowing = false,
    this.isMuted = false,
    this.frequentForums = const <AuthorForumStat>[],
  });

  final int uid;
  final String username;
  final String? avatarUrl;
  final String? groupTitle;
  final int? registerTime;
  final int? onlineTime;
  final int posts;
  final int threads;
  final int credits;
  final int waterDrops;
  final String? signature;
  final bool isFollowing;
  final bool isMuted;
  final List<AuthorForumStat> frequentForums;

  factory AuthorProfile.fromJson(
    Map<String, dynamic> json, {
    Map<String, dynamic>? stats,
  }) {
    final s = stats ?? jsonMap(json['stats']);
    final freqRaw = jsonList(s?['frequent_forums'] ?? json['frequent_forums']);
    return AuthorProfile(
      uid: jsonIntOr(json['uid'] ?? json['author_id'], 0),
      username: jsonStringOr(json['username'] ?? json['author']),
      avatarUrl: jsonString(json['avatar_url']),
      groupTitle: jsonString(json['group_title']),
      registerTime: jsonInt(json['register_time']),
      onlineTime: jsonInt(json['online_time']),
      posts: jsonIntOr(json['posts'] ?? s?['posts'] ?? s?['post_count'], 0),
      threads:
          jsonIntOr(json['threads'] ?? s?['threads'] ?? s?['thread_count'], 0),
      credits: jsonIntOr(json['credits'] ?? s?['credits'], 0),
      waterDrops: jsonIntOr(json['water_drops'] ?? s?['water_drops'], 0),
      signature: jsonString(json['signature']),
      isFollowing: jsonBool(json['is_following']),
      isMuted: jsonBool(json['is_muted']),
      frequentForums: freqRaw
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(AuthorForumStat.fromJson)
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'uid': uid,
        'username': username,
        'avatar_url': avatarUrl,
        'group_title': groupTitle,
        'register_time': registerTime,
        'online_time': onlineTime,
        'posts': posts,
        'threads': threads,
        'credits': credits,
        'water_drops': waterDrops,
        'signature': signature,
        'is_following': isFollowing,
        'is_muted': isMuted,
        'frequent_forums':
            frequentForums.map((f) => f.toJson()).toList(growable: false),
      };

  AuthorProfile copyWith({
    int? uid,
    String? username,
    String? avatarUrl,
    String? groupTitle,
    int? registerTime,
    int? onlineTime,
    int? posts,
    int? threads,
    int? credits,
    int? waterDrops,
    String? signature,
    bool? isFollowing,
    bool? isMuted,
    List<AuthorForumStat>? frequentForums,
  }) {
    return AuthorProfile(
      uid: uid ?? this.uid,
      username: username ?? this.username,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      groupTitle: groupTitle ?? this.groupTitle,
      registerTime: registerTime ?? this.registerTime,
      onlineTime: onlineTime ?? this.onlineTime,
      posts: posts ?? this.posts,
      threads: threads ?? this.threads,
      credits: credits ?? this.credits,
      waterDrops: waterDrops ?? this.waterDrops,
      signature: signature ?? this.signature,
      isFollowing: isFollowing ?? this.isFollowing,
      isMuted: isMuted ?? this.isMuted,
      frequentForums: frequentForums ?? this.frequentForums,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AuthorProfile &&
            other.uid == uid &&
            other.username == username &&
            other.avatarUrl == avatarUrl &&
            other.groupTitle == groupTitle &&
            other.registerTime == registerTime &&
            other.onlineTime == onlineTime &&
            other.posts == posts &&
            other.threads == threads &&
            other.credits == credits &&
            other.waterDrops == waterDrops &&
            other.signature == signature &&
            other.isFollowing == isFollowing &&
            other.isMuted == isMuted &&
            _listEq.equals(other.frequentForums, frequentForums));
  }

  @override
  int get hashCode => Object.hash(
        uid,
        username,
        avatarUrl,
        groupTitle,
        registerTime,
        onlineTime,
        posts,
        threads,
        credits,
        waterDrops,
        signature,
        isFollowing,
        isMuted,
        _listEq.hash(frequentForums),
      );
}

/// Frequent forum activity entry returned in `GET /api/authors/<uid>` stats.
@immutable
class AuthorForumStat {
  const AuthorForumStat({
    required this.forumId,
    required this.forumName,
    this.count = 0,
  });

  final int forumId;
  final String forumName;
  final int count;

  factory AuthorForumStat.fromJson(Map<String, dynamic> json) {
    return AuthorForumStat(
      forumId: jsonIntOr(json['forum_id'], 0),
      forumName: jsonStringOr(json['forum_name']),
      count: jsonIntOr(json['count'], 0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'forum_id': forumId,
        'forum_name': forumName,
        'count': count,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AuthorForumStat &&
          other.forumId == forumId &&
          other.forumName == forumName &&
          other.count == count);

  @override
  int get hashCode => Object.hash(forumId, forumName, count);
}

/// Single post/reply item returned by `GET /api/authors/<uid>?tab=posts`.
@immutable
class AuthorPostItem {
  const AuthorPostItem({
    required this.threadId,
    required this.sourcePostId,
    this.sequenceNo,
    required this.subject,
    this.forumId,
    this.forumName = '',
    this.author = '',
    this.authorId,
    this.avatarUrl,
    this.postedAt,
    this.excerpt = '',
    this.content = '',
  });

  final int threadId;
  final String sourcePostId;
  final int? sequenceNo;
  final String subject;
  final int? forumId;
  final String forumName;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final int? postedAt;
  final String excerpt;
  final String content;

  factory AuthorPostItem.fromJson(Map<String, dynamic> json) {
    return AuthorPostItem(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonStringOr(json['source_post_id']),
      sequenceNo: jsonInt(json['sequence_no']),
      subject: jsonStringOr(json['subject']),
      forumId: jsonInt(json['forum_id']),
      forumName: jsonStringOr(json['forum_name']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      avatarUrl: jsonString(json['avatar_url']),
      postedAt: jsonInt(json['posted_at']),
      excerpt: jsonStringOr(json['excerpt']),
      content: jsonStringOr(json['content']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'source_post_id': sourcePostId,
        'sequence_no': sequenceNo,
        'subject': subject,
        'forum_id': forumId,
        'forum_name': forumName,
        'author': author,
        'author_id': authorId,
        'avatar_url': avatarUrl,
        'posted_at': postedAt,
        'excerpt': excerpt,
        'content': content,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AuthorPostItem &&
          other.threadId == threadId &&
          other.sourcePostId == sourcePostId &&
          other.sequenceNo == sequenceNo &&
          other.subject == subject &&
          other.forumId == forumId &&
          other.forumName == forumName &&
          other.author == author &&
          other.authorId == authorId &&
          other.avatarUrl == avatarUrl &&
          other.postedAt == postedAt &&
          other.excerpt == excerpt &&
          other.content == content);

  @override
  int get hashCode => Object.hash(
        threadId,
        sourcePostId,
        sequenceNo,
        subject,
        forumId,
        forumName,
        author,
        authorId,
        avatarUrl,
        postedAt,
        excerpt,
        content,
      );
}

// -----------------------------------------------------------------------------
// Account / Bookmarks / History / Preferences / Changelog Parity Models
// -----------------------------------------------------------------------------

/// Response from B8 `GET /api/app/bbs-binding` and `POST /api/app/bbs-binding`.
@immutable
class BbsBindingStatusResponse {
  const BbsBindingStatusResponse({
    this.binding,
    this.bindings = const <BbsBindingInfo>[],
    this.maxBindings,
    this.replyEnabled = true,
    this.passwordSaveAllowed = true,
  });

  final BbsBindingInfo? binding;
  final List<BbsBindingInfo> bindings;
  final int? maxBindings;
  final bool replyEnabled;
  final bool passwordSaveAllowed;

  bool get isBound => binding != null && binding!.bbsUid > 0;
  bool get hasBindingLimit => (maxBindings ?? 0) > 0;

  List<BbsBindingInfo> get effectiveBindings {
    if (bindings.isNotEmpty) return bindings;
    if (binding != null && binding!.bbsUid > 0) {
      return <BbsBindingInfo>[binding!];
    }
    return const <BbsBindingInfo>[];
  }

  factory BbsBindingStatusResponse.fromJson(Map<String, dynamic> json) {
    final rawBinding = jsonMap(json['binding'] ?? json['bbs_binding']);
    final parsedBinding = rawBinding != null &&
            jsonIntOr(rawBinding['bbs_uid'], 0) > 0
        ? BbsBindingInfo.fromJson(rawBinding)
        : (jsonIntOr(json['bbs_uid'], 0) > 0
            ? BbsBindingInfo.fromJson(json)
            : null);
    final parsedList = jsonList(json['bindings'] ?? json['bbs_bindings'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(BbsBindingInfo.fromJson)
        .where((b) => b.bbsUid > 0)
        .toList(growable: false);
    final effectiveList = parsedList.isNotEmpty
        ? parsedList
        : (parsedBinding != null
            ? <BbsBindingInfo>[parsedBinding]
            : const <BbsBindingInfo>[]);
    final rawMaxBindings = jsonInt(json['max_bindings']);
    return BbsBindingStatusResponse(
      binding: parsedBinding ??
          (effectiveList.isNotEmpty ? effectiveList.first : null),
      bindings: effectiveList,
      maxBindings:
          (rawMaxBindings != null && rawMaxBindings > 0) ? rawMaxBindings : null,
      replyEnabled: jsonBool(json['reply_enabled'], fallback: true),
      passwordSaveAllowed: jsonBool(
        json['password_save_allowed'] ?? json['allow_save_password'],
        fallback: true,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'binding': binding?.toJson(),
        'bindings':
            effectiveBindings.map((b) => b.toJson()).toList(growable: false),
        'max_bindings': maxBindings,
        'reply_enabled': replyEnabled,
        'password_save_allowed': passwordSaveAllowed,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BbsBindingStatusResponse &&
          other.binding == binding &&
          _listEq.equals(other.bindings, bindings) &&
          other.maxBindings == maxBindings &&
          other.replyEnabled == replyEnabled &&
          other.passwordSaveAllowed == passwordSaveAllowed);

  @override
  int get hashCode => Object.hash(
        binding,
        _listEq.hash(bindings),
        maxBindings,
        replyEnabled,
        passwordSaveAllowed,
      );
}

/// Snapshot returned by `POST /api/bookmarks/remove` so a removed bookmark can
/// be cleanly restored via `POST /api/bookmarks/restore`.
@immutable
class BookmarkRemovalSnapshot {
  const BookmarkRemovalSnapshot({
    required this.threadId,
    this.sourcePostId = '',
    this.note = '',
    this.pinned = false,
    this.tags = const <String>[],
    this.createdAt,
    this.updatedAt,
  });

  final int threadId;
  final String sourcePostId;
  final String note;
  final bool pinned;
  final List<String> tags;
  final int? createdAt;
  final int? updatedAt;

  factory BookmarkRemovalSnapshot.fromJson(Map<String, dynamic> json) {
    return BookmarkRemovalSnapshot(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonStringOr(json['source_post_id']),
      note: jsonStringOr(json['note']),
      pinned: jsonBool(json['pinned']),
      tags: jsonStringList(json['tags']),
      createdAt: jsonInt(json['created_at']),
      updatedAt: jsonInt(json['updated_at']),
    );
  }

  Map<String, dynamic> toRestoreBody() => <String, dynamic>{
        'thread_id': threadId,
        'source_post_id': sourcePostId,
        'note': note,
        'pinned': pinned,
        'tags': tags,
        if (createdAt != null) 'created_at': createdAt,
        if (updatedAt != null) 'updated_at': updatedAt,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BookmarkRemovalSnapshot &&
          other.threadId == threadId &&
          other.sourcePostId == sourcePostId &&
          other.note == note &&
          other.pinned == pinned &&
          _listEq.equals(other.tags, tags) &&
          other.createdAt == createdAt &&
          other.updatedAt == updatedAt);

  @override
  int get hashCode => Object.hash(
        threadId,
        sourcePostId,
        note,
        pinned,
        _listEq.hash(tags),
        createdAt,
        updatedAt,
      );
}

/// Snapshot entry returned inside `removed_snapshots` of
/// `POST /api/history/bulk` (`action: "remove"`) for undo via `/api/history/restore`.
@immutable
class HistoryRemovalSnapshot {
  const HistoryRemovalSnapshot({
    required this.threadId,
    this.lastFloor = 0,
    this.lastPage = 1,
    this.lastReadTs,
    this.rawEntry = const <String, dynamic>{},
  });

  final int threadId;
  final int lastFloor;
  final int lastPage;
  final int? lastReadTs;
  final Map<String, dynamic> rawEntry;

  factory HistoryRemovalSnapshot.fromJson(Map<String, dynamic> json) {
    return HistoryRemovalSnapshot(
      threadId: jsonIntOr(json['thread_id'], 0),
      lastFloor: jsonIntOr(json['last_floor'], 0),
      lastPage: jsonIntOr(json['last_page'], 1),
      lastReadTs: jsonInt(json['last_read_ts'] ?? json['visited_at']),
      rawEntry: Map<String, dynamic>.unmodifiable(json),
    );
  }

  Map<String, dynamic> toRestoreEntry() {
    if (rawEntry.isNotEmpty) {
      return Map<String, dynamic>.from(rawEntry);
    }
    return <String, dynamic>{
      'thread_id': threadId,
      'last_floor': lastFloor,
      'last_page': lastPage,
      if (lastReadTs != null) 'last_read_ts': lastReadTs,
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HistoryRemovalSnapshot &&
          other.threadId == threadId &&
          other.lastFloor == lastFloor &&
          other.lastPage == lastPage &&
          other.lastReadTs == lastReadTs &&
          _mapEq.equals(other.rawEntry, rawEntry));

  @override
  int get hashCode => Object.hash(
        threadId,
        lastFloor,
        lastPage,
        lastReadTs,
        _mapEq.hash(rawEntry),
      );
}

/// Single followed or muted author entry from `GET /api/author-preferences/state`.
@immutable
class AuthorPreferenceEntry {
  const AuthorPreferenceEntry({
    required this.authorId,
    this.authorName = '',
    this.updatedAt,
    this.isFollowed = false,
    this.isMuted = false,
  });

  final int authorId;
  final String authorName;
  final int? updatedAt;
  final bool isFollowed;
  final bool isMuted;

  String get displayName =>
      authorName.trim().isNotEmpty ? authorName.trim() : 'UID $authorId';

  factory AuthorPreferenceEntry.fromJson(
    Map<String, dynamic> json, {
    bool? forceFollowed,
    bool? forceMuted,
  }) {
    return AuthorPreferenceEntry(
      authorId: jsonIntOr(json['author_id'] ?? json['uid'], 0),
      authorName: jsonStringOr(
        json['author_name_snapshot'] ??
            json['author_name'] ??
            json['username'],
      ),
      updatedAt: jsonInt(json['updated_at'] ?? json['created_at']),
      isFollowed: forceFollowed ?? jsonBool(json['is_followed']),
      isMuted: forceMuted ?? jsonBool(json['is_muted']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AuthorPreferenceEntry &&
          other.authorId == authorId &&
          other.authorName == authorName &&
          other.updatedAt == updatedAt &&
          other.isFollowed == isFollowed &&
          other.isMuted == isMuted);

  @override
  int get hashCode =>
      Object.hash(authorId, authorName, updatedAt, isFollowed, isMuted);
}

/// Aggregated response from `GET /api/author-preferences/state`.
@immutable
class AuthorPreferencesState {
  const AuthorPreferencesState({
    this.followed = const <AuthorPreferenceEntry>[],
    this.muted = const <AuthorPreferenceEntry>[],
    this.maxFollowed = 200,
    this.maxMuted = 200,
  });

  final List<AuthorPreferenceEntry> followed;
  final List<AuthorPreferenceEntry> muted;
  final int maxFollowed;
  final int maxMuted;

  Set<int> get followedIds => followed.map((e) => e.authorId).toSet();
  Set<int> get mutedIds => muted.map((e) => e.authorId).toSet();

  factory AuthorPreferencesState.fromJson(Map<String, dynamic> json) {
    final followed = <AuthorPreferenceEntry>[];
    final seenFollowed = <int>{};
    for (final raw in jsonList(json['followed_list'])) {
      final map = jsonMap(raw);
      if (map == null) continue;
      final item = AuthorPreferenceEntry.fromJson(map, forceFollowed: true);
      if (item.authorId > 0 && seenFollowed.add(item.authorId)) {
        followed.add(item);
      }
    }
    final followedItemsMap = jsonMap(json['followed_items']);
    if (followedItemsMap != null) {
      for (final entry in followedItemsMap.entries) {
        final map = jsonMap(entry.value);
        if (map == null) continue;
        final item = AuthorPreferenceEntry.fromJson(
          <String, dynamic>{'author_id': entry.key, ...map},
          forceFollowed: true,
        );
        if (item.authorId > 0 && seenFollowed.add(item.authorId)) {
          followed.add(item);
        }
      }
    }
    for (final rawId in jsonList(json['followed'])) {
      final aid = jsonInt(rawId);
      if (aid != null && aid > 0 && seenFollowed.add(aid)) {
        followed.add(AuthorPreferenceEntry(authorId: aid, isFollowed: true));
      }
    }

    final muted = <AuthorPreferenceEntry>[];
    final seenMuted = <int>{};
    for (final raw in jsonList(json['list'])) {
      final map = jsonMap(raw);
      if (map == null) continue;
      final item = AuthorPreferenceEntry.fromJson(map, forceMuted: true);
      if (item.authorId > 0 && seenMuted.add(item.authorId)) {
        muted.add(item);
      }
    }
    final mutedItemsMap = jsonMap(json['items']);
    if (mutedItemsMap != null) {
      for (final entry in mutedItemsMap.entries) {
        final map = jsonMap(entry.value);
        if (map == null) continue;
        final item = AuthorPreferenceEntry.fromJson(
          <String, dynamic>{'author_id': entry.key, ...map},
          forceMuted: true,
        );
        if (item.authorId > 0 && seenMuted.add(item.authorId)) {
          muted.add(item);
        }
      }
    }
    for (final rawId in jsonList(json['muted'])) {
      final aid = jsonInt(rawId);
      if (aid != null && aid > 0 && seenMuted.add(aid)) {
        muted.add(AuthorPreferenceEntry(authorId: aid, isMuted: true));
      }
    }

    final limits = jsonMap(json['limits']);
    return AuthorPreferencesState(
      followed: List<AuthorPreferenceEntry>.unmodifiable(followed),
      muted: List<AuthorPreferenceEntry>.unmodifiable(muted),
      maxFollowed: jsonIntOr(limits?['max_followed'], 200),
      maxMuted: jsonIntOr(limits?['max_muted'], 200),
    );
  }
}

/// Forum preference entry from `GET /api/forum-preferences/state`.
@immutable
class ForumPreferenceEntry {
  const ForumPreferenceEntry({
    required this.forumId,
    this.forumName = '',
    this.isFavorite = false,
    this.isMuted = false,
    this.updatedAt,
  });

  final int forumId;
  final String forumName;
  final bool isFavorite;
  final bool isMuted;
  final int? updatedAt;

  factory ForumPreferenceEntry.fromJson(
    int forumId,
    Map<String, dynamic> json,
  ) {
    return ForumPreferenceEntry(
      forumId: jsonIntOr(json['forum_id'], forumId),
      forumName: jsonStringOr(json['forum_name'] ?? json['name']),
      isFavorite: jsonBool(json['is_favorite'] ?? json['favorite']),
      isMuted: jsonBool(json['is_muted'] ?? json['muted']),
      updatedAt: jsonInt(json['updated_at']),
    );
  }
}

/// Detailed forum preferences state from `GET /api/forum-preferences/state`
/// used by Settings moderation & management views.
@immutable
class ForumModerationPreferences {
  const ForumModerationPreferences({
    this.favorites = const <int>[],
    this.muted = const <int>[],
    this.items = const <int, ForumPreferenceEntry>{},
    this.maxFavorites = 50,
    this.maxMuted = 50,
  });

  final List<int> favorites;
  final List<int> muted;
  final Map<int, ForumPreferenceEntry> items;
  final int maxFavorites;
  final int maxMuted;

  factory ForumModerationPreferences.fromJson(Map<String, dynamic> json) {
    final favs = jsonList(json['favorites'])
        .map(jsonInt)
        .whereType<int>()
        .where((id) => id > 0)
        .toList(growable: false);
    final muted = jsonList(json['muted'])
        .map(jsonInt)
        .whereType<int>()
        .where((id) => id > 0)
        .toList(growable: false);
    final items = <int, ForumPreferenceEntry>{};
    final rawItems = jsonMap(json['items']);
    if (rawItems != null) {
      for (final entry in rawItems.entries) {
        final fid = int.tryParse(entry.key) ?? 0;
        final map = jsonMap(entry.value);
        if (fid > 0 && map != null) {
          items[fid] = ForumPreferenceEntry.fromJson(fid, map);
        }
      }
    }
    final limits = jsonMap(json['limits']);
    return ForumModerationPreferences(
      favorites: favs,
      muted: muted,
      items: Map<int, ForumPreferenceEntry>.unmodifiable(items),
      maxFavorites: jsonIntOr(limits?['max_favorites'], 50),
      maxMuted: jsonIntOr(limits?['max_muted'], 50),
    );
  }
}

/// Static 7-bit tag filter specification (`hide_mask`).
@immutable
class TagFilterSpec {
  const TagFilterSpec({
    required this.bit,
    required this.slug,
    required this.label,
    required this.defaultHidden,
  });

  final int bit;
  final String slug;
  final String label;
  final bool defaultHidden;
}

const int kAllTagHideMask = 0x7F; // 127
const int kDefaultTagHideMask = kAllTagHideMask; // 127 (all 7 tags hidden by default)

const List<TagFilterSpec> kTagFilterSpecs = <TagFilterSpec>[
  TagFilterSpec(
    bit: 1 << 0,
    slug: 'commercial_ad',
    label: '商业推广',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 1,
    slug: 'job_referral',
    label: '内推招聘',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 2,
    slug: 'secondhand_sublease',
    label: '二手租转',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 3,
    slug: 'closed_tombstone',
    label: '已出/失效',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 4,
    slug: 'price_shopping_qa',
    label: '问价避坑',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 5,
    slug: 'water_spam',
    label: '灌水/散水',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 6,
    slug: 'coord_utility',
    label: '撮合/跑腿事务',
    defaultHidden: true,
  ),
];

/// Static 5-bit content guardrail specification (`guard_mask`).
@immutable
class StyleGuardSpec {
  const StyleGuardSpec({
    required this.bit,
    required this.slug,
    required this.label,
    required this.description,
  });

  final int bit;
  final String slug;
  final String label;
  final String description;
}

const List<StyleGuardSpec> kStyleGuardSpecs = <StyleGuardSpec>[
  StyleGuardSpec(
    bit: 1 << 0,
    slug: 'no_nsfw',
    label: '公共防社死',
    description: '隐藏性/身体露骨内容，适合在公共场合浏览',
  ),
  StyleGuardSpec(
    bit: 1 << 1,
    slug: 'no_hostility',
    label: '免戾气',
    description: '隐藏外向攻击、挂人与激烈对骂帖',
  ),
  StyleGuardSpec(
    bit: 1 << 2,
    slug: 'no_distress',
    label: '护心少致郁',
    description: '隐藏重度致郁焦虑与极端负能量内容',
  ),
  StyleGuardSpec(
    bit: 1 << 3,
    slug: 'no_flex',
    label: '免凡尔赛焦虑',
    description: '隐藏晒薪资/绩点/家境的凡尔赛攀比帖',
  ),
  StyleGuardSpec(
    bit: 1 << 4,
    slug: 'no_drama',
    label: '免狗血吃瓜',
    description: '隐藏高狗血窥私与情感抓马吃瓜帖',
  ),
];

/// Fine-grained topic definition inside the 9-group / 22-topic catalog.
@immutable
class TopicSpec {
  const TopicSpec({
    required this.key,
    required this.label,
    required this.groupSlug,
  });

  final String key;
  final String label;
  final String groupSlug;
}

/// Parent topic group in the 9-group catalog.
@immutable
class TopicGroupSpec {
  const TopicGroupSpec({
    required this.slug,
    required this.label,
    required this.topics,
  });

  final String slug;
  final String label;
  final List<TopicSpec> topics;

  String get preferenceKey => 'group:$slug';
}

const List<TopicGroupSpec> kTopicGroupCatalog = <TopicGroupSpec>[
  TopicGroupSpec(
    slug: 'academics',
    label: '学业教务',
    topics: <TopicSpec>[
      TopicSpec(key: 'course_exam', label: '选课真题与资料', groupSlug: 'academics'),
      TopicSpec(key: 'campus_admin', label: '体测乐跑与微教务', groupSlug: 'academics'),
    ],
  ),
  TopicGroupSpec(
    slug: 'grad',
    label: '升学科研',
    topics: <TopicSpec>[
      TopicSpec(key: 'grad_apply', label: '保研考研与留学', groupSlug: 'grad'),
      TopicSpec(key: 'advisor_lab', label: '导师教研室与竞赛', groupSlug: 'grad'),
    ],
  ),
  TopicGroupSpec(
    slug: 'career',
    label: '求职职场',
    topics: <TopicSpec>[
      TopicSpec(key: 'career_offer', label: '校招实习与Offer', groupSlug: 'career'),
      TopicSpec(key: 'career_gov_work', label: '考公选调与职场', groupSlug: 'career'),
    ],
  ),
  TopicGroupSpec(
    slug: 'campus',
    label: '校园治理',
    topics: <TopicSpec>[
      TopicSpec(key: 'campus_breaking', label: '校园突发与维权舆情', groupSlug: 'campus'),
      TopicSpec(key: 'dorm_logistics', label: '宿舍后勤与资助', groupSlug: 'campus'),
      TopicSpec(key: 'ebike_transit', label: '电动车与校园交通', groupSlug: 'campus'),
    ],
  ),
  TopicGroupSpec(
    slug: 'emotion',
    label: '情感心理',
    topics: <TopicSpec>[
      TopicSpec(key: 'love_relation', label: '恋爱情感与两性', groupSlug: 'emotion'),
      TopicSpec(key: 'dating_match', label: '征友脱单与鹊桥', groupSlug: 'emotion'),
      TopicSpec(key: 'mental_emo', label: '心理内耗与情绪树洞', groupSlug: 'emotion'),
      TopicSpec(key: 'family_life', label: '原生家庭与亲友', groupSlug: 'emotion'),
    ],
  ),
  TopicGroupSpec(
    slug: 'lifestyle',
    label: '生活消费',
    topics: <TopicSpec>[
      TopicSpec(key: 'food_local', label: '吃喝探店与周边消费', groupSlug: 'lifestyle'),
      TopicSpec(key: 'health_fitness', label: '医疗健康与运动健身', groupSlug: 'lifestyle'),
    ],
  ),
  TopicGroupSpec(
    slug: 'utility',
    label: '互助事务',
    topics: <TopicSpec>[
      TopicSpec(key: 'buddy_social', label: '找搭子约伴与组局', groupSlug: 'utility'),
      TopicSpec(key: 'errand_lost', label: '失物拼车与跑腿借物', groupSlug: 'utility'),
    ],
  ),
  TopicGroupSpec(
    slug: 'tech_culture',
    label: '技术文娱',
    topics: <TopicSpec>[
      TopicSpec(key: 'tech_ai', label: '数码IT与AI工具', groupSlug: 'tech_culture'),
      TopicSpec(key: 'photo_art', label: '视觉摄影与文艺创作', groupSlug: 'tech_culture'),
      TopicSpec(key: 'game_acg_ent', label: '游戏电竞ACG与文娱', groupSlug: 'tech_culture'),
    ],
  ),
  TopicGroupSpec(
    slug: 'society_misc',
    label: '社会与兜底',
    topics: <TopicSpec>[
      TopicSpec(key: 'news_finance', label: '社科时政与投资理财', groupSlug: 'society_misc'),
      TopicSpec(key: 'meta_water_trade', label: '灌水站务与交易广告', groupSlug: 'society_misc'),
    ],
  ),
];

/// Lookup helper for topic Chinese label by key.
String topicLabelForKey(String key) {
  for (final group in kTopicGroupCatalog) {
    if (group.preferenceKey == key || group.slug == key) {
      return group.label;
    }
    for (final topic in group.topics) {
      if (topic.key == key) return topic.label;
    }
  }
  return key;
}

/// 10-dimension abstract style preference catalog.
@immutable
class StyleDimSpec {
  const StyleDimSpec({
    required this.slug,
    required this.label,
    required this.description,
  });

  final String slug;
  final String label;
  final String description;
}

const List<StyleDimSpec> kStyleDimCatalog = <StyleDimSpec>[
  StyleDimSpec(
    slug: 'humor_irony',
    label: '抽象玩梗与幽默整活',
    description: '反讽反转、自嘲整活与幽默表达',
  ),
  StyleDimSpec(
    slug: 'hostility',
    label: '外向戾气与攻击挂人',
    description: '对外争执、挂人泄愤与群体开炮',
  ),
  StyleDimSpec(
    slug: 'controversy',
    label: '立场争议与辩论张力',
    description: '价值观分歧、路线辩经与多方讨论',
  ),
  StyleDimSpec(
    slug: 'valence',
    label: '情绪效价（致郁↔治愈）',
    description: '多看偏向温暖治愈，少看偏向低落树洞',
  ),
  StyleDimSpec(
    slug: 'drama_gossip',
    label: '戏剧吃瓜与狗血窥私',
    description: '强反转抓马、神人奇事与追剧吃瓜',
  ),
  StyleDimSpec(
    slug: 'narrative_self',
    label: '活人自剖与故事叙事',
    description: '第一人称真实自白与完整个人经历',
  ),
  StyleDimSpec(
    slug: 'reflective_depth',
    label: '思辨深度与系统视野',
    description: '框架分析、制度拆解与系统反思',
  ),
  StyleDimSpec(
    slug: 'flex_anxiety',
    label: '凡尔赛炫耀与攀比焦虑',
    description: '晒薪资/绩点/家境与同辈攀比',
  ),
  StyleDimSpec(
    slug: 'nsfw_explicit',
    label: '性/身体禁忌露骨度',
    description: '亲密话题与公共场合敏感图文',
  ),
  StyleDimSpec(
    slug: 'evergreen',
    label: '常青保质期',
    description: '跨学期不过时的攻略与长效经验参考',
  ),
];

/// Lookup helper for style dimension Chinese label by slug.
String styleLabelForSlug(String slug) {
  for (final spec in kStyleDimCatalog) {
    if (spec.slug == slug) return spec.label;
  }
  return slug;
}

/// Recommendation algorithm preset metadata returned inside `/api/preferences/state`.
@immutable
class RankingPresetInfo {
  const RankingPresetInfo({
    required this.slug,
    required this.label,
    required this.summary,
    this.overrides = const <String, dynamic>{},
  });

  final String slug;
  final String label;
  final String summary;
  final Map<String, dynamic> overrides;

  factory RankingPresetInfo.fromJson(Map<String, dynamic> json) {
    return RankingPresetInfo(
      slug: jsonStringOr(json['slug']),
      label: jsonStringOr(json['label'] ?? json['label_zh']),
      summary: jsonStringOr(json['summary'] ?? json['summary_zh']),
      overrides: Map<String, dynamic>.unmodifiable(
        jsonMap(json['overrides']) ?? const <String, dynamic>{},
      ),
    );
  }
}

const List<RankingPresetInfo> kDefaultRankingPresets = <RankingPresetInfo>[
  RankingPresetInfo(
    slug: 'balanced',
    label: '均衡默认',
    summary: '恢复全部出厂参数，兼顾热度、兴趣与探索。',
  ),
  RankingPresetInfo(
    slug: 'focused',
    label: '专注兴趣',
    summary: '强化关注话题与偏爱画风，减少圈外打扰。',
    overrides: <String, dynamic>{
      'beta_weight': 0.9,
      'style_weight': 1.3,
      'explicit_follow_boost': 1.75,
      'max_mult': 2.2,
      'explore_ratio': 0.05,
    },
  ),
  RankingPresetInfo(
    slug: 'explore',
    label: '破茧探索',
    summary: '提高跨圈探索比例，温和参考历史点击。',
    overrides: <String, dynamic>{
      'beta_weight': 0.3,
      'style_weight': 0.6,
      'explore_ratio': 0.35,
      'alpha': 36.0,
    },
  ),
  RankingPresetInfo(
    slug: 'quality',
    label: '高质干货',
    summary: '偏好长文干货与经验复盘，收紧屏蔽与精选门槛。',
    overrides: <String, dynamic>{
      'quality_boost_weight': 0.6,
      'explicit_mute_conf_threshold': 0.45,
      'curated_min_quality': 0.70,
    },
  ),
];

/// Implicit reading interest summary returned inside `GET /api/preferences/state`.
@immutable
class ImplicitProfileSummary {
  const ImplicitProfileSummary({
    this.enabled = true,
    this.totalClicks = 0,
    this.topTopics = const <String, double>{},
    this.topStyles = const <String, double>{},
    this.topForums = const <dynamic>[],
    this.engagementBoost = 0,
  });

  final bool enabled;
  final double totalClicks;
  final Map<String, double> topTopics;
  final Map<String, double> topStyles;
  final List<dynamic> topForums;
  final double engagementBoost;

  factory ImplicitProfileSummary.fromJson(Map<String, dynamic> json) {
    Map<String, double> parseDoubleMap(dynamic raw) {
      final map = jsonMap(raw);
      if (map == null) return const <String, double>{};
      final out = <String, double>{};
      for (final entry in map.entries) {
        final v = jsonDouble(entry.value);
        if (v != null) out[entry.key] = v;
      }
      return Map<String, double>.unmodifiable(out);
    }

    return ImplicitProfileSummary(
      enabled: jsonBool(json['enabled'], fallback: true),
      totalClicks: jsonDouble(json['total_clicks']) ?? 0.0,
      topTopics: parseDoubleMap(json['top_topics']),
      topStyles: parseDoubleMap(json['top_styles']),
      topForums: List<dynamic>.unmodifiable(jsonList(json['top_forums'])),
      engagementBoost: jsonDouble(json['engagement_boost']) ?? 0.0,
    );
  }
}

/// Complete account preference state returned by `GET /api/preferences/state`.
@immutable
class UserPreferencesState {
  const UserPreferencesState({
    this.hideMask = kDefaultTagHideMask,
    this.defaultHideMask = kDefaultTagHideMask,
    this.hiddenSlugs = const <String>[],
    this.styleGuardMask = 0,
    this.defaultStyleGuardMask = 0,
    this.styleGuardSlugs = const <String>[],
    this.topics = const <String, String>{},
    this.expandedTopics = const <String, String>{},
    this.styles = const <String, String>{},
    this.rankingOverrides = const <String, dynamic>{},
    this.effectiveRanking = const <String, dynamic>{},
    this.rankingDefaults = const <String, dynamic>{},
    this.implicitResetAt = 0,
    this.rankingPresets = kDefaultRankingPresets,
    this.implicitProfile = const ImplicitProfileSummary(),
  });

  final int hideMask;
  final int defaultHideMask;
  final List<String> hiddenSlugs;
  final int styleGuardMask;
  final int defaultStyleGuardMask;
  final List<String> styleGuardSlugs;
  final Map<String, String> topics;
  final Map<String, String> expandedTopics;
  final Map<String, String> styles;
  final Map<String, dynamic> rankingOverrides;
  final Map<String, dynamic> effectiveRanking;
  final Map<String, dynamic> rankingDefaults;
  final int implicitResetAt;
  final List<RankingPresetInfo> rankingPresets;
  final ImplicitProfileSummary implicitProfile;

  double rankingDouble(String key, double fallback) {
    return jsonDouble(effectiveRanking[key] ?? rankingDefaults[key]) ??
        fallback;
  }

  bool rankingBool(String key, {bool fallback = true}) {
    final raw = effectiveRanking[key] ?? rankingDefaults[key];
    if (raw == null) return fallback;
    return jsonBool(raw, fallback: fallback);
  }

  String rankingString(String key, String fallback) {
    return jsonString(effectiveRanking[key] ?? rankingDefaults[key]) ??
        fallback;
  }

  factory UserPreferencesState.fromJson(Map<String, dynamic> json) {
    Map<String, String> parseStringMap(dynamic raw) {
      final map = jsonMap(raw);
      if (map == null) return const <String, String>{};
      final out = <String, String>{};
      for (final entry in map.entries) {
        final v = jsonString(entry.value);
        if (v != null && v.isNotEmpty) out[entry.key] = v;
      }
      return Map<String, String>.unmodifiable(out);
    }

    final rawPresets = jsonList(json['ranking_presets'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(RankingPresetInfo.fromJson)
        .where((p) => p.slug.isNotEmpty)
        .toList(growable: false);
    final impMap = jsonMap(json['implicit_profile']);

    return UserPreferencesState(
      hideMask: jsonIntOr(json['hide_mask'], kDefaultTagHideMask),
      defaultHideMask:
          jsonIntOr(json['default_hide_mask'], kDefaultTagHideMask),
      hiddenSlugs: jsonStringList(json['hidden_slugs']),
      styleGuardMask: jsonIntOr(
        json['style_guard_mask'] ?? json['guard_mask'],
        0,
      ),
      defaultStyleGuardMask: jsonIntOr(
        json['default_style_guard_mask'] ?? json['default_guard_mask'],
        0,
      ),
      styleGuardSlugs: jsonStringList(
        json['style_guard_slugs'] ?? json['guard_slugs'],
      ),
      topics: parseStringMap(json['topics']),
      expandedTopics: parseStringMap(json['expanded_topics']),
      styles: parseStringMap(json['styles']),
      rankingOverrides: Map<String, dynamic>.unmodifiable(
        jsonMap(json['ranking_overrides']) ?? const <String, dynamic>{},
      ),
      effectiveRanking: Map<String, dynamic>.unmodifiable(
        jsonMap(json['effective_ranking']) ?? const <String, dynamic>{},
      ),
      rankingDefaults: Map<String, dynamic>.unmodifiable(
        jsonMap(json['ranking_defaults']) ?? const <String, dynamic>{},
      ),
      implicitResetAt: jsonIntOr(json['implicit_reset_at'], 0),
      rankingPresets:
          rawPresets.isNotEmpty ? rawPresets : kDefaultRankingPresets,
      implicitProfile: impMap != null
          ? ImplicitProfileSummary.fromJson(impMap)
          : const ImplicitProfileSummary(),
    );
  }

  UserPreferencesState copyWith({
    int? hideMask,
    int? styleGuardMask,
    Map<String, String>? topics,
    Map<String, String>? styles,
    Map<String, dynamic>? rankingOverrides,
    Map<String, dynamic>? effectiveRanking,
    int? implicitResetAt,
    ImplicitProfileSummary? implicitProfile,
  }) {
    return UserPreferencesState(
      hideMask: hideMask ?? this.hideMask,
      defaultHideMask: defaultHideMask,
      hiddenSlugs: hiddenSlugs,
      styleGuardMask: styleGuardMask ?? this.styleGuardMask,
      defaultStyleGuardMask: defaultStyleGuardMask,
      styleGuardSlugs: styleGuardSlugs,
      topics: topics ?? this.topics,
      expandedTopics: expandedTopics,
      styles: styles ?? this.styles,
      rankingOverrides: rankingOverrides ?? this.rankingOverrides,
      effectiveRanking: effectiveRanking ?? this.effectiveRanking,
      rankingDefaults: rankingDefaults,
      implicitResetAt: implicitResetAt ?? this.implicitResetAt,
      rankingPresets: rankingPresets,
      implicitProfile: implicitProfile ?? this.implicitProfile,
    );
  }
}

/// Single release entry returned by B10 `GET /api/changelog`.
@immutable
class ChangelogRelease {
  const ChangelogRelease({
    required this.date,
    required this.title,
    this.summary = '',
    this.items = const <String>[],
  });

  final String date;
  final String title;
  final String summary;
  final List<String> items;

  factory ChangelogRelease.fromJson(Map<String, dynamic> json) {
    return ChangelogRelease(
      date: jsonStringOr(json['date']),
      title: jsonStringOr(json['title']),
      summary: jsonStringOr(json['summary']),
      items: jsonStringList(json['items'] ?? json['changes']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'date': date,
        'title': title,
        'summary': summary,
        'items': items,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChangelogRelease &&
          other.date == date &&
          other.title == title &&
          other.summary == summary &&
          _listEq.equals(other.items, items));

  @override
  int get hashCode => Object.hash(date, title, summary, _listEq.hash(items));
}

/// Response wrapper for B10 `GET /api/changelog`.
@immutable
class ChangelogResponse {
  const ChangelogResponse({
    this.releases = const <ChangelogRelease>[],
    this.total = 0,
  });

  final List<ChangelogRelease> releases;
  final int total;

  factory ChangelogResponse.fromJson(Map<String, dynamic> json) {
    final rawList = jsonList(
      json['releases'] ?? json['items'] ?? json['changelog'],
    );
    final releases = rawList
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(ChangelogRelease.fromJson)
        .where((r) => r.title.isNotEmpty || r.items.isNotEmpty)
        .toList(growable: false);
    return ChangelogResponse(
      releases: releases,
      total: jsonIntOr(json['total'] ?? json['count'], releases.length),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChangelogResponse &&
          other.total == total &&
          _listEq.equals(other.releases, releases));

  @override
  int get hashCode => Object.hash(total, _listEq.hash(releases));
}

/// Feed & list card vertical density preference.
enum CardDensity {
  compact('compact', '紧凑'),
  standard('standard', '标准'),
  comfortable('comfortable', '舒展');

  const CardDensity(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static CardDensity fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.storageKey == raw) return value;
    }
    return CardDensity.standard;
  }
}

/// Local reading ergonomics persisted across sessions.
@immutable
class ReadingPreferences {
  const ReadingPreferences({
    this.fontScale = 1.0,
    this.cardDensity = CardDensity.standard,
    this.postsPerPage = 20,
    this.siteIconStyle = 'boat-ink',
    this.showRecommendationReason = false,
    this.enableClientThreadReport = true,
  });

  static const List<double> fontScaleChoices = <double>[
    0.90,
    1.00,
    1.10,
    1.20,
    1.30,
  ];
  static const List<int> postsPerPageChoices = <int>[10, 20, 30, 50];

  final double fontScale;
  final CardDensity cardDensity;
  final int postsPerPage;
  final String siteIconStyle;
  final bool showRecommendationReason;
  final bool enableClientThreadReport;

  factory ReadingPreferences.fromJson(Map<String, dynamic> json) {
    final scale = (jsonDouble(json['font_scale']) ?? 1.0).clamp(0.85, 1.35);
    final rawPerPage = jsonIntOr(json['posts_per_page'], 20);
    final perPage = postsPerPageChoices.contains(rawPerPage)
        ? rawPerPage
        : rawPerPage.clamp(10, 50);
    final rawIcon = (jsonString(json['site_icon_style']) ?? '').trim();
    return ReadingPreferences(
      fontScale: scale,
      cardDensity: CardDensity.fromStorageKey(jsonString(json['card_density'])),
      postsPerPage: perPage,
      siteIconStyle: rawIcon.isEmpty ? 'boat-ink' : rawIcon,
      showRecommendationReason:
          jsonBool(json['show_recommendation_reason']),
      enableClientThreadReport: jsonBool(
        json['enable_client_thread_report'],
        fallback: true,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'font_scale': fontScale,
        'card_density': cardDensity.storageKey,
        'posts_per_page': postsPerPage,
        'site_icon_style': siteIconStyle,
        'show_recommendation_reason': showRecommendationReason,
        'enable_client_thread_report': enableClientThreadReport,
      };

  ReadingPreferences copyWith({
    double? fontScale,
    CardDensity? cardDensity,
    int? postsPerPage,
    String? siteIconStyle,
    bool? showRecommendationReason,
    bool? enableClientThreadReport,
  }) {
    return ReadingPreferences(
      fontScale: (fontScale ?? this.fontScale).clamp(0.85, 1.35),
      cardDensity: cardDensity ?? this.cardDensity,
      postsPerPage: (postsPerPage ?? this.postsPerPage).clamp(10, 50),
      siteIconStyle: siteIconStyle ?? this.siteIconStyle,
      showRecommendationReason:
          showRecommendationReason ?? this.showRecommendationReason,
      enableClientThreadReport:
          enableClientThreadReport ?? this.enableClientThreadReport,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReadingPreferences &&
          other.fontScale == fontScale &&
          other.cardDensity == cardDensity &&
          other.postsPerPage == postsPerPage &&
          other.siteIconStyle == siteIconStyle &&
          other.showRecommendationReason == showRecommendationReason &&
          other.enableClientThreadReport == enableClientThreadReport);

  @override
  int get hashCode => Object.hash(
        fontScale,
        cardDensity,
        postsPerPage,
        siteIconStyle,
        showRecommendationReason,
        enableClientThreadReport,
      );
}
