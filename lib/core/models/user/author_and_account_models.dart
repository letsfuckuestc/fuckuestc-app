import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';
import 'auth_account_models.dart';

const _listEq = ListEquality<dynamic>();
const _mapEq = MapEquality<dynamic, dynamic>();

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
