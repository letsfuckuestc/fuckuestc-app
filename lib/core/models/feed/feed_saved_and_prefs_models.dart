import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';

const _listEq = ListEquality<dynamic>();

/// User favorite & muted forum sets from `GET /api/forum-preferences/state`.
@immutable
class ForumPreferencesState {
  const ForumPreferencesState({
    this.favoriteIds = const <int>[],
    this.mutedIds = const <int>[],
  });

  final List<int> favoriteIds;
  final List<int> mutedIds;

  Set<int> get favoriteSet => favoriteIds.toSet();
  Set<int> get mutedSet => mutedIds.toSet();

  factory ForumPreferencesState.fromJson(Map<String, dynamic> json) {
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
    return ForumPreferencesState(favoriteIds: favs, mutedIds: muted);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ForumPreferencesState &&
          _listEq.equals(other.favoriteIds, favoriteIds) &&
          _listEq.equals(other.mutedIds, mutedIds));

  @override
  int get hashCode =>
      Object.hash(_listEq.hash(favoriteIds), _listEq.hash(mutedIds));
}

/// Response from `POST /api/read-progress/dismiss`.
@immutable
class ReadProgressDismissResult {
  const ReadProgressDismissResult({
    this.ok = true,
    this.scope = 'all',
    this.dismissedBeforeTs = 0,
    this.previousDismissedBeforeTs = 0,
  });

  final bool ok;
  final String scope;
  final int dismissedBeforeTs;
  final int previousDismissedBeforeTs;

  factory ReadProgressDismissResult.fromJson(Map<String, dynamic> json) {
    return ReadProgressDismissResult(
      ok: jsonBool(json['ok'], fallback: true),
      scope: jsonStringOr(json['scope'], 'all'),
      dismissedBeforeTs: jsonIntOr(json['dismissed_before_ts'], 0),
      previousDismissedBeforeTs:
          jsonIntOr(json['previous_dismissed_before_ts'], 0),
    );
  }
}

/// Saved search record returned by `/api/saved-searches/state` and `/item`.
@immutable
class SavedSearchItem {
  const SavedSearchItem({
    this.id,
    this.canonicalKey = '',
    required this.name,
    this.query = '',
    this.scope = 'all',
    this.sort = 'newest',
    this.forumId,
    this.forumLabel,
    this.threadId,
    this.author,
    this.authorId,
    this.after,
    this.before,
    this.hasImages = false,
    this.hasAttachments = false,
    this.createdAt,
    this.updatedAt,
  });

  final int? id;
  final String canonicalKey;
  final String name;
  final String query;
  final String scope;
  final String sort;
  final int? forumId;
  final String? forumLabel;
  final int? threadId;
  final String? author;
  final int? authorId;
  final String? after;
  final String? before;
  final bool hasImages;
  final bool hasAttachments;
  final int? createdAt;
  final int? updatedAt;

  factory SavedSearchItem.fromJson(Map<String, dynamic> json) {
    final qStr = jsonStringOr(json['q'] ?? json['query']);
    final rawForumId = jsonInt(json['forum_id']);
    final rawThreadId = jsonInt(json['thread_id']);
    final rawAuthorId = jsonInt(json['author_id']);
    final rawAuthor = jsonString(json['author']);
    final rawAfter = jsonString(json['after_date'] ?? json['after']);
    final rawBefore = jsonString(json['before_date'] ?? json['before']);
    return SavedSearchItem(
      id: jsonInt(json['id']),
      canonicalKey: jsonStringOr(json['canonical_key'] ?? json['key']),
      name: jsonStringOr(
        json['name'],
        qStr.isNotEmpty ? qStr : '已保存搜索',
      ),
      query: qStr,
      scope: jsonStringOr(json['scope'], 'all'),
      sort: jsonStringOr(json['sort'], 'newest'),
      forumId: (rawForumId != null && rawForumId > 0) ? rawForumId : null,
      forumLabel: jsonString(json['forum_label']),
      threadId: (rawThreadId != null && rawThreadId > 0) ? rawThreadId : null,
      author: (rawAuthor != null && rawAuthor.trim().isNotEmpty)
          ? rawAuthor.trim()
          : null,
      authorId: (rawAuthorId != null && rawAuthorId > 0) ? rawAuthorId : null,
      after: (rawAfter != null && rawAfter.trim().isNotEmpty)
          ? rawAfter.trim()
          : null,
      before: (rawBefore != null && rawBefore.trim().isNotEmpty)
          ? rawBefore.trim()
          : null,
      hasImages: jsonBool(json['has_images']),
      hasAttachments: jsonBool(json['has_attachments']),
      createdAt: jsonInt(json['created_at']),
      updatedAt: jsonInt(json['updated_at']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id != null) 'id': id,
        if (canonicalKey.isNotEmpty) 'canonical_key': canonicalKey,
        'name': name,
        'q': query,
        'scope': scope,
        'sort': sort,
        if (forumId != null) 'forum_id': forumId,
        if (forumLabel != null && forumLabel!.isNotEmpty)
          'forum_label': forumLabel,
        if (threadId != null) 'thread_id': threadId,
        if (author != null && author!.isNotEmpty) 'author': author,
        if (authorId != null) 'author_id': authorId,
        if (after != null && after!.isNotEmpty) 'after_date': after,
        if (before != null && before!.isNotEmpty) 'before_date': before,
        'has_images': hasImages,
        'has_attachments': hasAttachments,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SavedSearchItem &&
            other.id == id &&
            other.canonicalKey == canonicalKey &&
            other.name == name &&
            other.query == query &&
            other.scope == scope &&
            other.sort == sort &&
            other.forumId == forumId &&
            other.forumLabel == forumLabel &&
            other.threadId == threadId &&
            other.author == author &&
            other.authorId == authorId &&
            other.after == after &&
            other.before == before &&
            other.hasImages == hasImages &&
            other.hasAttachments == hasAttachments);
  }

  @override
  int get hashCode => Object.hash(
        id,
        canonicalKey,
        name,
        query,
        scope,
        sort,
        forumId,
        forumLabel,
        threadId,
        author,
        authorId,
        after,
        before,
        hasImages,
        hasAttachments,
      );
}
