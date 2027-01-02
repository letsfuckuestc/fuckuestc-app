import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';

const _listEq = ListEquality<dynamic>();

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
