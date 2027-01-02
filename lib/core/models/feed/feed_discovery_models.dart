import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';
import 'feed_card_models.dart';

const _listEq = ListEquality<dynamic>();

/// Paginated feed response from `/api/feed/*` and `/api/latest?rich=1`.
@immutable
class FeedPageResponse {
  const FeedPageResponse({
    this.feed = 'latest',
    this.page = 1,
    this.limit = 20,
    this.totalPages = 1,
    this.hasMore = false,
    this.items = const <FeedCardItem>[],
    this.exhaustionMeta,
    this.feedPrefs,
    this.appliedFilters,
  });

  final String feed;
  final int page;
  final int limit;
  final int totalPages;
  final bool hasMore;
  final List<FeedCardItem> items;
  final FeedExhaustionMeta? exhaustionMeta;
  final FeedPrefsSummary? feedPrefs;
  final AppliedFeedFilters? appliedFilters;

  factory FeedPageResponse.fromJson(Map<String, dynamic> json) {
    final rawItems = jsonList(json['items'] ?? json['threads']);
    final exhaustionMap = jsonMap(json['exhaustion_meta']);
    final infoMap = jsonMap(json['info']);
    final prefsMap =
        jsonMap(json['feed_prefs']) ?? jsonMap(infoMap?['feed_prefs']);
    final appliedMap = jsonMap(json['applied_filters']);
    return FeedPageResponse(
      feed: jsonStringOr(json['feed'], 'latest'),
      page: jsonIntOr(json['page'], 1),
      limit: jsonIntOr(json['limit'] ?? json['per_page'], 20),
      totalPages: jsonIntOr(json['total_pages'], 1),
      hasMore: jsonBool(json['has_more']),
      items: rawItems
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(FeedCardItem.fromJson)
          .toList(growable: false),
      exhaustionMeta: exhaustionMap != null
          ? FeedExhaustionMeta.fromJson(exhaustionMap)
          : null,
      feedPrefs:
          prefsMap != null ? FeedPrefsSummary.fromJson(prefsMap) : null,
      appliedFilters: appliedMap != null
          ? AppliedFeedFilters.fromJson(appliedMap)
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'feed': feed,
        'page': page,
        'limit': limit,
        'total_pages': totalPages,
        'has_more': hasMore,
        'items': items.map((e) => e.toJson()).toList(growable: false),
        if (exhaustionMeta != null)
          'exhaustion_meta': exhaustionMeta!.toJson(),
        if (feedPrefs != null) 'feed_prefs': feedPrefs!.toJson(),
        if (appliedFilters != null)
          'applied_filters': appliedFilters!.toJson(),
      };

  FeedPageResponse copyWith({
    String? feed,
    int? page,
    int? limit,
    int? totalPages,
    bool? hasMore,
    List<FeedCardItem>? items,
    FeedExhaustionMeta? exhaustionMeta,
    FeedPrefsSummary? feedPrefs,
    AppliedFeedFilters? appliedFilters,
  }) {
    return FeedPageResponse(
      feed: feed ?? this.feed,
      page: page ?? this.page,
      limit: limit ?? this.limit,
      totalPages: totalPages ?? this.totalPages,
      hasMore: hasMore ?? this.hasMore,
      items: items ?? this.items,
      exhaustionMeta: exhaustionMeta ?? this.exhaustionMeta,
      feedPrefs: feedPrefs ?? this.feedPrefs,
      appliedFilters: appliedFilters ?? this.appliedFilters,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedPageResponse &&
            other.feed == feed &&
            other.page == page &&
            other.limit == limit &&
            other.totalPages == totalPages &&
            other.hasMore == hasMore &&
            _listEq.equals(other.items, items) &&
            other.exhaustionMeta == exhaustionMeta &&
            other.feedPrefs == feedPrefs &&
            other.appliedFilters == appliedFilters);
  }

  @override
  int get hashCode => Object.hash(
        feed,
        page,
        limit,
        totalPages,
        hasMore,
        _listEq.hash(items),
        exhaustionMeta,
        feedPrefs,
        appliedFilters,
      );
}

/// Hotlist item returned by `GET /api/hot?window=now|24h|7d`.
@immutable
class HotThreadItem {
  const HotThreadItem({
    required this.threadId,
    this.forumId,
    this.forumName = '',
    this.forumPath,
    required this.subject,
    this.author = '',
    this.authorId,
    this.replyCount = 0,
    this.createdAt,
    this.latestPostAt,
    this.lastDetailAt,
  });

  final int threadId;
  final int? forumId;
  final String forumName;
  final String? forumPath;
  final String subject;
  final String author;
  final int? authorId;
  final int replyCount;
  final int? createdAt;
  final int? latestPostAt;
  final int? lastDetailAt;

  factory HotThreadItem.fromJson(Map<String, dynamic> json) {
    return HotThreadItem(
      threadId: jsonIntOr(json['thread_id'], 0),
      forumId: jsonInt(json['forum_id']),
      forumName: jsonStringOr(json['forum_name']),
      forumPath: jsonString(json['forum_path']),
      subject: jsonStringOr(json['subject']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      replyCount: jsonIntOr(json['reply_count'], 0),
      createdAt: jsonInt(json['created_at']),
      latestPostAt: jsonInt(json['latest_post_at']),
      lastDetailAt: jsonInt(json['last_detail_at']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'forum_id': forumId,
        'forum_name': forumName,
        'forum_path': forumPath,
        'subject': subject,
        'author': author,
        'author_id': authorId,
        'reply_count': replyCount,
        'created_at': createdAt,
        'latest_post_at': latestPostAt,
        'last_detail_at': lastDetailAt,
      };

  HotThreadItem copyWith({
    int? threadId,
    int? forumId,
    String? forumName,
    String? forumPath,
    String? subject,
    String? author,
    int? authorId,
    int? replyCount,
    int? createdAt,
    int? latestPostAt,
    int? lastDetailAt,
  }) {
    return HotThreadItem(
      threadId: threadId ?? this.threadId,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      forumPath: forumPath ?? this.forumPath,
      subject: subject ?? this.subject,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      replyCount: replyCount ?? this.replyCount,
      createdAt: createdAt ?? this.createdAt,
      latestPostAt: latestPostAt ?? this.latestPostAt,
      lastDetailAt: lastDetailAt ?? this.lastDetailAt,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is HotThreadItem &&
            other.threadId == threadId &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.forumPath == forumPath &&
            other.subject == subject &&
            other.author == author &&
            other.authorId == authorId &&
            other.replyCount == replyCount &&
            other.createdAt == createdAt &&
            other.latestPostAt == latestPostAt &&
            other.lastDetailAt == lastDetailAt);
  }

  @override
  int get hashCode => Object.hash(
        threadId,
        forumId,
        forumName,
        forumPath,
        subject,
        author,
        authorId,
        replyCount,
        createdAt,
        latestPostAt,
        lastDetailAt,
      );
}

/// Forum directory item returned by `GET /api/forums`.
@immutable
class ForumItem {
  const ForumItem({
    required this.forumId,
    required this.forumName,
    this.forumPath,
    this.threadCount = 0,
    this.replyCount = 0,
    this.latestPostAt,
    this.isFavorite = false,
    this.isMuted = false,
  });

  final int forumId;
  final String forumName;
  final String? forumPath;
  final int threadCount;
  final int replyCount;
  final int? latestPostAt;
  final bool isFavorite;
  final bool isMuted;

  factory ForumItem.fromJson(Map<String, dynamic> json) {
    return ForumItem(
      forumId: jsonIntOr(json['forum_id'], 0),
      forumName: jsonStringOr(json['forum_name'] ?? json['name']),
      forumPath: jsonString(json['forum_path']),
      threadCount: jsonIntOr(json['thread_count'] ?? json['count'], 0),
      replyCount: jsonIntOr(json['reply_count'], 0),
      latestPostAt: jsonInt(json['latest_post_at']),
      isFavorite: jsonBool(json['is_favorite']),
      isMuted: jsonBool(json['is_muted']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'forum_id': forumId,
        'forum_name': forumName,
        'forum_path': forumPath,
        'thread_count': threadCount,
        'reply_count': replyCount,
        'latest_post_at': latestPostAt,
        'is_favorite': isFavorite,
        'is_muted': isMuted,
      };

  ForumItem copyWith({
    int? forumId,
    String? forumName,
    String? forumPath,
    int? threadCount,
    int? replyCount,
    int? latestPostAt,
    bool? isFavorite,
    bool? isMuted,
  }) {
    return ForumItem(
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      forumPath: forumPath ?? this.forumPath,
      threadCount: threadCount ?? this.threadCount,
      replyCount: replyCount ?? this.replyCount,
      latestPostAt: latestPostAt ?? this.latestPostAt,
      isFavorite: isFavorite ?? this.isFavorite,
      isMuted: isMuted ?? this.isMuted,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ForumItem &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.forumPath == forumPath &&
            other.threadCount == threadCount &&
            other.replyCount == replyCount &&
            other.latestPostAt == latestPostAt &&
            other.isFavorite == isFavorite &&
            other.isMuted == isMuted);
  }

  @override
  int get hashCode => Object.hash(
        forumId,
        forumName,
        forumPath,
        threadCount,
        replyCount,
        latestPostAt,
        isFavorite,
        isMuted,
      );
}

/// Individual search match returned inside `GET /api/search`.
@immutable
class SearchHit {
  const SearchHit({
    required this.threadId,
    this.sourcePostId,
    this.sequenceNo,
    this.forumId,
    this.forumName = '',
    required this.subject,
    this.snippet = '',
    this.author = '',
    this.authorId,
    this.postedAt,
    this.createdAt,
    this.replyCount = 0,
    this.hasImages = false,
    this.hasAttachments = false,
  });

  final int threadId;
  final String? sourcePostId;
  final int? sequenceNo;
  final int? forumId;
  final String forumName;
  final String subject;
  final String snippet;
  final String author;
  final int? authorId;
  final int? postedAt;
  final int? createdAt;
  final int replyCount;
  final bool hasImages;
  final bool hasAttachments;

  factory SearchHit.fromJson(Map<String, dynamic> json) {
    return SearchHit(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonString(json['source_post_id'] ?? json['post_id']),
      sequenceNo: jsonInt(json['sequence_no'] ?? json['floor']),
      forumId: jsonInt(json['forum_id']),
      forumName: jsonStringOr(json['forum_name']),
      subject: jsonStringOr(json['subject']),
      snippet: jsonStringOr(
        json['snippet'] ?? json['excerpt'] ?? json['content_preview'],
      ),
      author: jsonStringOr(json['author'] ?? json['thread_author']),
      authorId: jsonInt(json['author_id']),
      postedAt: jsonInt(json['posted_at'] ?? json['latest_post_at']),
      createdAt: jsonInt(json['created_at']),
      replyCount: jsonIntOr(json['reply_count'], 0),
      hasImages: jsonBool(json['has_images']),
      hasAttachments: jsonBool(json['has_attachments']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'source_post_id': sourcePostId,
        'sequence_no': sequenceNo,
        'forum_id': forumId,
        'forum_name': forumName,
        'subject': subject,
        'snippet': snippet,
        'author': author,
        'author_id': authorId,
        'posted_at': postedAt,
        'created_at': createdAt,
        'reply_count': replyCount,
        'has_images': hasImages,
        'has_attachments': hasAttachments,
      };

  SearchHit copyWith({
    int? threadId,
    String? sourcePostId,
    int? sequenceNo,
    int? forumId,
    String? forumName,
    String? subject,
    String? snippet,
    String? author,
    int? authorId,
    int? postedAt,
    int? createdAt,
    int? replyCount,
    bool? hasImages,
    bool? hasAttachments,
  }) {
    return SearchHit(
      threadId: threadId ?? this.threadId,
      sourcePostId: sourcePostId ?? this.sourcePostId,
      sequenceNo: sequenceNo ?? this.sequenceNo,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      subject: subject ?? this.subject,
      snippet: snippet ?? this.snippet,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      postedAt: postedAt ?? this.postedAt,
      createdAt: createdAt ?? this.createdAt,
      replyCount: replyCount ?? this.replyCount,
      hasImages: hasImages ?? this.hasImages,
      hasAttachments: hasAttachments ?? this.hasAttachments,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SearchHit &&
            other.threadId == threadId &&
            other.sourcePostId == sourcePostId &&
            other.sequenceNo == sequenceNo &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.subject == subject &&
            other.snippet == snippet &&
            other.author == author &&
            other.authorId == authorId &&
            other.postedAt == postedAt &&
            other.createdAt == createdAt &&
            other.replyCount == replyCount &&
            other.hasImages == hasImages &&
            other.hasAttachments == hasAttachments);
  }

  @override
  int get hashCode => Object.hash(
        threadId,
        sourcePostId,
        sequenceNo,
        forumId,
        forumName,
        subject,
        snippet,
        author,
        authorId,
        postedAt,
        createdAt,
        replyCount,
        hasImages,
        hasAttachments,
      );
}

/// Paginated response from `GET /api/search` (37.9M-post Rust Tantivy backend).
@immutable
class SearchResponse {
  const SearchResponse({
    required this.query,
    this.scope = 'all',
    this.sort = 'newest',
    this.groupBy = 'none',
    this.strategy = '',
    this.totalEstimate,
    this.totalIsExact = false,
    this.totalUnit = 'posts',
    this.hasMore = false,
    this.timedOut = false,
    this.warning,
    this.hits = const <SearchHit>[],
  });

  final String query;
  final String scope;
  final String sort;
  final String groupBy;
  final String strategy;
  final int? totalEstimate;
  final bool totalIsExact;
  final String totalUnit;
  final bool hasMore;
  final bool timedOut;
  final String? warning;
  final List<SearchHit> hits;

  factory SearchResponse.fromJson(Map<String, dynamic> json) {
    final rawHits = jsonList(json['results'] ?? json['hits']);
    return SearchResponse(
      query: jsonStringOr(json['query']),
      scope: jsonStringOr(json['scope'], 'all'),
      sort: jsonStringOr(json['sort'], 'newest'),
      groupBy: jsonStringOr(json['group_by'], 'none'),
      strategy: jsonStringOr(json['strategy']),
      totalEstimate: jsonInt(json['total_estimate'] ?? json['total']),
      totalIsExact: jsonBool(json['total_is_exact']),
      totalUnit: jsonStringOr(json['total_unit'], 'posts'),
      hasMore: jsonBool(json['has_more']),
      timedOut: jsonBool(json['timed_out']),
      warning: jsonString(json['warning']),
      hits: rawHits
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(SearchHit.fromJson)
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'query': query,
        'scope': scope,
        'sort': sort,
        'group_by': groupBy,
        'strategy': strategy,
        'total_estimate': totalEstimate,
        'total_is_exact': totalIsExact,
        'total_unit': totalUnit,
        'has_more': hasMore,
        'timed_out': timedOut,
        if (warning != null) 'warning': warning,
        'results': hits.map((h) => h.toJson()).toList(growable: false),
      };

  SearchResponse copyWith({
    String? query,
    String? scope,
    String? sort,
    String? groupBy,
    String? strategy,
    int? totalEstimate,
    bool? totalIsExact,
    String? totalUnit,
    bool? hasMore,
    bool? timedOut,
    String? warning,
    List<SearchHit>? hits,
  }) {
    return SearchResponse(
      query: query ?? this.query,
      scope: scope ?? this.scope,
      sort: sort ?? this.sort,
      groupBy: groupBy ?? this.groupBy,
      strategy: strategy ?? this.strategy,
      totalEstimate: totalEstimate ?? this.totalEstimate,
      totalIsExact: totalIsExact ?? this.totalIsExact,
      totalUnit: totalUnit ?? this.totalUnit,
      hasMore: hasMore ?? this.hasMore,
      timedOut: timedOut ?? this.timedOut,
      warning: warning ?? this.warning,
      hits: hits ?? this.hits,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is SearchResponse &&
            other.query == query &&
            other.scope == scope &&
            other.sort == sort &&
            other.groupBy == groupBy &&
            other.strategy == strategy &&
            other.totalEstimate == totalEstimate &&
            other.totalIsExact == totalIsExact &&
            other.totalUnit == totalUnit &&
            other.hasMore == hasMore &&
            other.timedOut == timedOut &&
            other.warning == warning &&
            _listEq.equals(other.hits, hits));
  }

  @override
  int get hashCode => Object.hash(
        query,
        scope,
        sort,
        groupBy,
        strategy,
        totalEstimate,
        totalIsExact,
        totalUnit,
        hasMore,
        timedOut,
        warning,
        _listEq.hash(hits),
      );
}

/// Autocomplete suggestion item returned by `GET /api/search/suggest`.
@immutable
class SearchSuggestItem {
  const SearchSuggestItem({
    required this.text,
    this.kind = 'query',
    this.threadId,
    this.forumId,
    this.authorId,
    this.subtitle,
  });

  final String text;
  final String kind;
  final int? threadId;
  final int? forumId;
  final int? authorId;
  final String? subtitle;

  factory SearchSuggestItem.fromJson(Map<String, dynamic> json) {
    return SearchSuggestItem(
      text: jsonStringOr(
        json['text'] ?? json['label'] ?? json['subject'] ?? json['name'],
      ),
      kind: jsonStringOr(json['kind'] ?? json['type'], 'query'),
      threadId: jsonInt(json['thread_id']),
      forumId: jsonInt(json['forum_id']),
      authorId: jsonInt(json['author_id'] ?? json['uid']),
      subtitle: jsonString(json['subtitle'] ?? json['forum_name']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'text': text,
        'kind': kind,
        if (threadId != null) 'thread_id': threadId,
        if (forumId != null) 'forum_id': forumId,
        if (authorId != null) 'author_id': authorId,
        if (subtitle != null) 'subtitle': subtitle,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SearchSuggestItem &&
          other.text == text &&
          other.kind == kind &&
          other.threadId == threadId &&
          other.forumId == forumId &&
          other.authorId == authorId &&
          other.subtitle == subtitle);

  @override
  int get hashCode =>
      Object.hash(text, kind, threadId, forumId, authorId, subtitle);
}
