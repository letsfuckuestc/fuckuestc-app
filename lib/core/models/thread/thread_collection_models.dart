import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';

const _listEq = ListEquality<dynamic>();

/// Item returned by `GET /api/bbs/likes`.
@immutable
class LikedPostItem {
  const LikedPostItem({
    required this.threadId,
    required this.sourcePostId,
    this.sequenceNo,
    required this.subject,
    this.forumId,
    this.forumName = '',
    this.author = '',
    this.authorId,
    this.postedAt,
    this.likedAt,
    this.excerpt = '',
    this.supportCount = 0,
    this.opposeCount = 0,
    this.jumpUrl,
  });

  final int threadId;
  final String sourcePostId;
  final int? sequenceNo;
  final String subject;
  final int? forumId;
  final String forumName;
  final String author;
  final int? authorId;
  final int? postedAt;
  final int? likedAt;
  final String excerpt;
  final int supportCount;
  final int opposeCount;
  final String? jumpUrl;

  factory LikedPostItem.fromJson(Map<String, dynamic> json) {
    return LikedPostItem(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonStringOr(json['source_post_id']),
      sequenceNo: jsonInt(json['sequence_no']),
      subject: jsonStringOr(json['subject']),
      forumId: jsonInt(json['forum_id']),
      forumName: jsonStringOr(json['forum_name']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      postedAt: jsonInt(json['posted_at']),
      likedAt: jsonInt(json['liked_at'] ?? json['updated_at']),
      excerpt: jsonStringOr(json['excerpt']),
      supportCount: jsonIntOr(json['support_count'], 0),
      opposeCount: jsonIntOr(json['oppose_count'], 0),
      jumpUrl: jsonString(json['jump_url']),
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
        'posted_at': postedAt,
        'liked_at': likedAt,
        'excerpt': excerpt,
        'support_count': supportCount,
        'oppose_count': opposeCount,
        'jump_url': jumpUrl,
      };

  LikedPostItem copyWith({
    int? threadId,
    String? sourcePostId,
    int? sequenceNo,
    String? subject,
    int? forumId,
    String? forumName,
    String? author,
    int? authorId,
    int? postedAt,
    int? likedAt,
    String? excerpt,
    int? supportCount,
    int? opposeCount,
    String? jumpUrl,
  }) {
    return LikedPostItem(
      threadId: threadId ?? this.threadId,
      sourcePostId: sourcePostId ?? this.sourcePostId,
      sequenceNo: sequenceNo ?? this.sequenceNo,
      subject: subject ?? this.subject,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      postedAt: postedAt ?? this.postedAt,
      likedAt: likedAt ?? this.likedAt,
      excerpt: excerpt ?? this.excerpt,
      supportCount: supportCount ?? this.supportCount,
      opposeCount: opposeCount ?? this.opposeCount,
      jumpUrl: jumpUrl ?? this.jumpUrl,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LikedPostItem &&
            other.threadId == threadId &&
            other.sourcePostId == sourcePostId &&
            other.sequenceNo == sequenceNo &&
            other.subject == subject &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.author == author &&
            other.authorId == authorId &&
            other.postedAt == postedAt &&
            other.likedAt == likedAt &&
            other.excerpt == excerpt &&
            other.supportCount == supportCount &&
            other.opposeCount == opposeCount &&
            other.jumpUrl == jumpUrl);
  }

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
        postedAt,
        likedAt,
        excerpt,
        supportCount,
        opposeCount,
        jumpUrl,
      );
}

/// Item returned by `GET /api/bookmarks/list`.
@immutable
class BookmarkItem {
  const BookmarkItem({
    this.id,
    required this.threadId,
    this.sourcePostId,
    this.type = 'thread',
    required this.subject,
    this.forumId,
    this.forumName = '',
    this.author = '',
    this.authorId,
    this.avatarUrl,
    this.floor,
    this.excerpt = '',
    this.tags = const <String>[],
    this.note = '',
    this.pinned = false,
    this.createdAt,
    this.updatedAt,
    this.replyCount = 0,
    this.latestPostAt,
  });

  final int? id;
  final int threadId;
  final String? sourcePostId;
  final String type;
  final String subject;
  final int? forumId;
  final String forumName;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final int? floor;
  final String excerpt;
  final List<String> tags;
  final String note;
  final bool pinned;
  final int? createdAt;
  final int? updatedAt;
  final int replyCount;
  final int? latestPostAt;

  factory BookmarkItem.fromJson(Map<String, dynamic> json) {
    return BookmarkItem(
      id: jsonInt(json['id']),
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonString(json['source_post_id']),
      type: jsonStringOr(json['type'], 'thread'),
      subject: jsonStringOr(json['subject']),
      forumId: jsonInt(json['forum_id']),
      forumName: jsonStringOr(json['forum_name']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      avatarUrl: jsonString(json['avatar_url']),
      floor: jsonInt(json['floor']),
      excerpt: jsonStringOr(json['excerpt']),
      tags: jsonStringList(json['tags']),
      note: jsonStringOr(json['note']),
      pinned: jsonBool(json['pinned']),
      createdAt: jsonInt(json['created_at'] ?? json['bookmarked_at']),
      updatedAt: jsonInt(json['updated_at']),
      replyCount: jsonIntOr(json['reply_count'], 0),
      latestPostAt: jsonInt(json['latest_post_at']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id != null) 'id': id,
        'thread_id': threadId,
        'source_post_id': sourcePostId,
        'type': type,
        'subject': subject,
        'forum_id': forumId,
        'forum_name': forumName,
        'author': author,
        'author_id': authorId,
        'avatar_url': avatarUrl,
        'floor': floor,
        'excerpt': excerpt,
        'tags': tags,
        'note': note,
        'pinned': pinned,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'reply_count': replyCount,
        'latest_post_at': latestPostAt,
      };

  BookmarkItem copyWith({
    int? id,
    int? threadId,
    String? sourcePostId,
    String? type,
    String? subject,
    int? forumId,
    String? forumName,
    String? author,
    int? authorId,
    String? avatarUrl,
    int? floor,
    String? excerpt,
    List<String>? tags,
    String? note,
    bool? pinned,
    int? createdAt,
    int? updatedAt,
    int? replyCount,
    int? latestPostAt,
  }) {
    return BookmarkItem(
      id: id ?? this.id,
      threadId: threadId ?? this.threadId,
      sourcePostId: sourcePostId ?? this.sourcePostId,
      type: type ?? this.type,
      subject: subject ?? this.subject,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      floor: floor ?? this.floor,
      excerpt: excerpt ?? this.excerpt,
      tags: tags ?? this.tags,
      note: note ?? this.note,
      pinned: pinned ?? this.pinned,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      replyCount: replyCount ?? this.replyCount,
      latestPostAt: latestPostAt ?? this.latestPostAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is BookmarkItem &&
            other.id == id &&
            other.threadId == threadId &&
            other.sourcePostId == sourcePostId &&
            other.type == type &&
            other.subject == subject &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.author == author &&
            other.authorId == authorId &&
            other.avatarUrl == avatarUrl &&
            other.floor == floor &&
            other.excerpt == excerpt &&
            _listEq.equals(other.tags, tags) &&
            other.note == note &&
            other.pinned == pinned &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt &&
            other.replyCount == replyCount &&
            other.latestPostAt == latestPostAt);
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        id,
        threadId,
        sourcePostId,
        type,
        subject,
        forumId,
        forumName,
        author,
        authorId,
        avatarUrl,
        floor,
        excerpt,
        _listEq.hash(tags),
        note,
        pinned,
        createdAt,
        updatedAt,
        replyCount,
        latestPostAt,
      ]);
}

/// Tag summary returned in `GET /api/bookmarks/list`.
@immutable
class BookmarkTagCount {
  const BookmarkTagCount({
    required this.name,
    this.count = 0,
  });

  final String name;
  final int count;

  factory BookmarkTagCount.fromJson(Map<String, dynamic> json) {
    return BookmarkTagCount(
      name: jsonStringOr(json['name']),
      count: jsonIntOr(json['count'], 0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'count': count,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BookmarkTagCount &&
          other.name == name &&
          other.count == count);

  @override
  int get hashCode => Object.hash(name, count);
}

/// Item returned by `GET /api/history/list`.
@immutable
class HistoryItem {
  const HistoryItem({
    required this.threadId,
    required this.subject,
    this.excerpt = '',
    this.forumId,
    this.forumName = '',
    this.author = '',
    this.authorId,
    this.avatarUrl,
    this.createdAt,
    this.lastFloor = 0,
    this.lastPage = 1,
    this.replyCount = 0,
    this.unreadReplies = 0,
    this.visitedAt,
    this.latestPostAt,
    this.hasUpdates = false,
  });

  final int threadId;
  final String subject;
  final String excerpt;
  final int? forumId;
  final String forumName;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final int? createdAt;
  final int lastFloor;
  final int lastPage;
  final int replyCount;
  final int unreadReplies;
  final int? visitedAt;
  final int? latestPostAt;
  final bool hasUpdates;

  factory HistoryItem.fromJson(Map<String, dynamic> json) {
    final unread = jsonIntOr(json['unread_replies'], 0);
    return HistoryItem(
      threadId: jsonIntOr(json['thread_id'], 0),
      subject: jsonStringOr(json['subject']),
      excerpt: jsonStringOr(json['excerpt']),
      forumId: jsonInt(json['forum_id']),
      forumName: jsonStringOr(json['forum_name']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      avatarUrl: jsonString(json['avatar_url']),
      createdAt: jsonInt(json['created_at']),
      lastFloor: jsonIntOr(json['last_floor'], 0),
      lastPage: jsonIntOr(json['last_page'], 1),
      replyCount: jsonIntOr(json['reply_count'], 0),
      unreadReplies: unread,
      visitedAt: jsonInt(
        json['last_read_ts'] ??
            json['visited_at'] ??
            json['last_seen_at'] ??
            json['updated_at'],
      ),
      latestPostAt: jsonInt(json['latest_post_at']),
      hasUpdates: jsonBool(
        json['has_new_replies'] ?? json['has_updates'],
        fallback: unread > 0,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'subject': subject,
        'excerpt': excerpt,
        'forum_id': forumId,
        'forum_name': forumName,
        'author': author,
        'author_id': authorId,
        'avatar_url': avatarUrl,
        'created_at': createdAt,
        'last_floor': lastFloor,
        'last_page': lastPage,
        'reply_count': replyCount,
        'unread_replies': unreadReplies,
        'last_read_ts': visitedAt,
        'latest_post_at': latestPostAt,
        'has_new_replies': hasUpdates,
      };

  HistoryItem copyWith({
    int? threadId,
    String? subject,
    String? excerpt,
    int? forumId,
    String? forumName,
    String? author,
    int? authorId,
    String? avatarUrl,
    int? createdAt,
    int? lastFloor,
    int? lastPage,
    int? replyCount,
    int? unreadReplies,
    int? visitedAt,
    int? latestPostAt,
    bool? hasUpdates,
  }) {
    return HistoryItem(
      threadId: threadId ?? this.threadId,
      subject: subject ?? this.subject,
      excerpt: excerpt ?? this.excerpt,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      createdAt: createdAt ?? this.createdAt,
      lastFloor: lastFloor ?? this.lastFloor,
      lastPage: lastPage ?? this.lastPage,
      replyCount: replyCount ?? this.replyCount,
      unreadReplies: unreadReplies ?? this.unreadReplies,
      visitedAt: visitedAt ?? this.visitedAt,
      latestPostAt: latestPostAt ?? this.latestPostAt,
      hasUpdates: hasUpdates ?? this.hasUpdates,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is HistoryItem &&
            other.threadId == threadId &&
            other.subject == subject &&
            other.excerpt == excerpt &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.author == author &&
            other.authorId == authorId &&
            other.avatarUrl == avatarUrl &&
            other.createdAt == createdAt &&
            other.lastFloor == lastFloor &&
            other.lastPage == lastPage &&
            other.replyCount == replyCount &&
            other.unreadReplies == unreadReplies &&
            other.visitedAt == visitedAt &&
            other.latestPostAt == latestPostAt &&
            other.hasUpdates == hasUpdates);
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        threadId,
        subject,
        excerpt,
        forumId,
        forumName,
        author,
        authorId,
        avatarUrl,
        createdAt,
        lastFloor,
        lastPage,
        replyCount,
        unreadReplies,
        visitedAt,
        latestPostAt,
        hasUpdates,
      ]);
}

/// Generic paginated list wrapper used by likes, bookmarks, history, and authors.
@immutable
class PaginatedList<T> {
  const PaginatedList({
    required this.items,
    this.page = 1,
    this.perPage = 20,
    this.total = 0,
    this.totalPages = 1,
    this.hasMore = false,
  });

  final List<T> items;
  final int page;
  final int perPage;
  final int total;
  final int totalPages;
  final bool hasMore;

  PaginatedList<T> copyWith({
    List<T>? items,
    int? page,
    int? perPage,
    int? total,
    int? totalPages,
    bool? hasMore,
  }) {
    return PaginatedList<T>(
      items: items ?? this.items,
      page: page ?? this.page,
      perPage: perPage ?? this.perPage,
      total: total ?? this.total,
      totalPages: totalPages ?? this.totalPages,
      hasMore: hasMore ?? this.hasMore,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PaginatedList<T> &&
            _listEq.equals(other.items, items) &&
            other.page == page &&
            other.perPage == perPage &&
            other.total == total &&
            other.totalPages == totalPages &&
            other.hasMore == hasMore);
  }

  @override
  int get hashCode =>
      Object.hash(_listEq.hash(items), page, perPage, total, totalPages, hasMore);
}
