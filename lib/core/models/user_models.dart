import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'json_helpers.dart';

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
    required this.bbsUid,
    required this.bbsUsername,
    this.showBbsAccount = true,
    this.verifiedAt,
    this.credStatus,
  });

  final int bbsUid;
  final String bbsUsername;
  final bool showBbsAccount;
  final int? verifiedAt;
  final String? credStatus;

  factory BbsBindingInfo.fromJson(Map<String, dynamic> json) {
    return BbsBindingInfo(
      bbsUid: jsonIntOr(json['bbs_uid'], 0),
      bbsUsername: jsonStringOr(json['bbs_username']),
      showBbsAccount: jsonBool(json['show_bbs_account'], fallback: true),
      verifiedAt: jsonInt(json['verified_at']),
      credStatus: jsonString(json['cred_status']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'bbs_uid': bbsUid,
        'bbs_username': bbsUsername,
        'show_bbs_account': showBbsAccount,
        if (verifiedAt != null) 'verified_at': verifiedAt,
        if (credStatus != null) 'cred_status': credStatus,
      };

  BbsBindingInfo copyWith({
    int? bbsUid,
    String? bbsUsername,
    bool? showBbsAccount,
    int? verifiedAt,
    String? credStatus,
  }) {
    return BbsBindingInfo(
      bbsUid: bbsUid ?? this.bbsUid,
      bbsUsername: bbsUsername ?? this.bbsUsername,
      showBbsAccount: showBbsAccount ?? this.showBbsAccount,
      verifiedAt: verifiedAt ?? this.verifiedAt,
      credStatus: credStatus ?? this.credStatus,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is BbsBindingInfo &&
            other.bbsUid == bbsUid &&
            other.bbsUsername == bbsUsername &&
            other.showBbsAccount == showBbsAccount &&
            other.verifiedAt == verifiedAt &&
            other.credStatus == credStatus);
  }

  @override
  int get hashCode =>
      Object.hash(bbsUid, bbsUsername, showBbsAccount, verifiedAt, credStatus);
}

/// Response from `GET /api/app/bootstrap`.
@immutable
class AppBootstrap {
  const AppBootstrap({
    required this.user,
    this.bbsBinding,
    this.likedCount = 0,
    this.followingCount = 0,
    this.bookmarkCount = 0,
    this.replyEnabled = true,
  });

  final AppUser user;
  final BbsBindingInfo? bbsBinding;
  final int likedCount;
  final int followingCount;
  final int bookmarkCount;
  final bool replyEnabled;

  factory AppBootstrap.fromJson(Map<String, dynamic> json) {
    final userMap = jsonMap(json['user']) ?? const <String, dynamic>{};
    final bindingMap = jsonMap(json['bbs_binding'] ?? json['binding']);
    return AppBootstrap(
      user: AppUser.fromJson(userMap),
      bbsBinding: bindingMap != null && jsonIntOr(bindingMap['bbs_uid'], 0) > 0
          ? BbsBindingInfo.fromJson(bindingMap)
          : null,
      likedCount: jsonIntOr(json['liked_count'], 0),
      followingCount: jsonIntOr(json['following_count'], 0),
      bookmarkCount: jsonIntOr(json['bookmark_count'], 0),
      replyEnabled: jsonBool(json['reply_enabled'], fallback: true),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'user': user.toJson(),
        'bbs_binding': bbsBinding?.toJson(),
        'liked_count': likedCount,
        'following_count': followingCount,
        'bookmark_count': bookmarkCount,
        'reply_enabled': replyEnabled,
      };

  AppBootstrap copyWith({
    AppUser? user,
    BbsBindingInfo? bbsBinding,
    bool clearBbsBinding = false,
    int? likedCount,
    int? followingCount,
    int? bookmarkCount,
    bool? replyEnabled,
  }) {
    return AppBootstrap(
      user: user ?? this.user,
      bbsBinding: clearBbsBinding ? null : (bbsBinding ?? this.bbsBinding),
      likedCount: likedCount ?? this.likedCount,
      followingCount: followingCount ?? this.followingCount,
      bookmarkCount: bookmarkCount ?? this.bookmarkCount,
      replyEnabled: replyEnabled ?? this.replyEnabled,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AppBootstrap &&
            other.user == user &&
            other.bbsBinding == bbsBinding &&
            other.likedCount == likedCount &&
            other.followingCount == followingCount &&
            other.bookmarkCount == bookmarkCount &&
            other.replyEnabled == replyEnabled);
  }

  @override
  int get hashCode => Object.hash(
        user,
        bbsBinding,
        likedCount,
        followingCount,
        bookmarkCount,
        replyEnabled,
      );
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
