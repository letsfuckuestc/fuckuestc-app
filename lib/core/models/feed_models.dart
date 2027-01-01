import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'json_helpers.dart';

const _listEq = ListEquality<dynamic>();

/// Single preview/original image attached to a [FeedCardItem].
@immutable
class FeedImageItem {
  const FeedImageItem({
    required this.attachmentId,
    required this.previewUrl,
    required this.originalUrl,
    this.aspectMode = 'landscape',
    this.width,
    this.height,
  });

  final int attachmentId;
  final String previewUrl;
  final String originalUrl;
  final String aspectMode;
  final int? width;
  final int? height;

  factory FeedImageItem.fromJson(Map<String, dynamic> json) {
    final aid = jsonIntOr(json['attachment_id'] ?? json['aid'], 0);
    return FeedImageItem(
      attachmentId: aid,
      previewUrl: jsonStringOr(
        json['preview_url'],
        aid > 0 ? '/attachment-preview/$aid' : '',
      ),
      originalUrl: jsonStringOr(
        json['original_url'],
        aid > 0 ? '/attachment/$aid' : '',
      ),
      aspectMode: jsonStringOr(json['aspect_mode'], 'landscape'),
      width: jsonInt(json['width']),
      height: jsonInt(json['height']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'attachment_id': attachmentId,
        'preview_url': previewUrl,
        'original_url': originalUrl,
        'aspect_mode': aspectMode,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
      };

  FeedImageItem copyWith({
    int? attachmentId,
    String? previewUrl,
    String? originalUrl,
    String? aspectMode,
    int? width,
    int? height,
  }) {
    return FeedImageItem(
      attachmentId: attachmentId ?? this.attachmentId,
      previewUrl: previewUrl ?? this.previewUrl,
      originalUrl: originalUrl ?? this.originalUrl,
      aspectMode: aspectMode ?? this.aspectMode,
      width: width ?? this.width,
      height: height ?? this.height,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedImageItem &&
            other.attachmentId == attachmentId &&
            other.previewUrl == previewUrl &&
            other.originalUrl == originalUrl &&
            other.aspectMode == aspectMode &&
            other.width == width &&
            other.height == height);
  }

  @override
  int get hashCode => Object.hash(
        attachmentId,
        previewUrl,
        originalUrl,
        aspectMode,
        width,
        height,
      );
}

/// Cross-device reading progress watermark on a thread.
@immutable
class ReadProgressInfo {
  const ReadProgressInfo({
    this.lastFloor = 0,
    this.unreadReplies = 0,
    this.lastPage,
    this.lastReadTs,
  });

  final int lastFloor;
  final int unreadReplies;
  final int? lastPage;
  final int? lastReadTs;

  factory ReadProgressInfo.fromJson(Map<String, dynamic> json) {
    return ReadProgressInfo(
      lastFloor: jsonIntOr(json['last_floor'], 0),
      unreadReplies: jsonIntOr(json['unread_replies'], 0),
      lastPage: jsonInt(json['last_page']),
      lastReadTs: jsonInt(json['last_read_ts']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'last_floor': lastFloor,
        'unread_replies': unreadReplies,
        if (lastPage != null) 'last_page': lastPage,
        if (lastReadTs != null) 'last_read_ts': lastReadTs,
      };

  ReadProgressInfo copyWith({
    int? lastFloor,
    int? unreadReplies,
    int? lastPage,
    int? lastReadTs,
  }) {
    return ReadProgressInfo(
      lastFloor: lastFloor ?? this.lastFloor,
      unreadReplies: unreadReplies ?? this.unreadReplies,
      lastPage: lastPage ?? this.lastPage,
      lastReadTs: lastReadTs ?? this.lastReadTs,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReadProgressInfo &&
            other.lastFloor == lastFloor &&
            other.unreadReplies == unreadReplies &&
            other.lastPage == lastPage &&
            other.lastReadTs == lastReadTs);
  }

  @override
  int get hashCode =>
      Object.hash(lastFloor, unreadReplies, lastPage, lastReadTs);
}

/// Unified X-style feed card returned by `/api/feed/for-you`,
/// `/api/feed/quality`, `/api/latest?rich=1`, and `/api/authors/<uid>?tab=threads`.
@immutable
class FeedCardItem {
  const FeedCardItem({
    required this.threadId,
    this.opPostId,
    required this.forumId,
    required this.forumName,
    required this.subject,
    this.excerpt = '',
    this.excerptTruncated = false,
    required this.author,
    this.authorId,
    this.avatarUrl,
    this.createdAt,
    this.latestPostAt,
    this.replyCount = 0,
    this.supportCount = 0,
    this.opposeCount = 0,
    this.topic,
    this.topicLabel,
    this.images = const <FeedImageItem>[],
    this.bookmarked = false,
    this.userReaction,
    this.readProgress,
    this.whyShown,
  });

  final int threadId;
  final String? opPostId;
  final int forumId;
  final String forumName;
  final String subject;
  final String excerpt;
  final bool excerptTruncated;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final int? createdAt;
  final int? latestPostAt;
  final int replyCount;
  final int supportCount;
  final int opposeCount;
  final String? topic;
  final String? topicLabel;
  final List<FeedImageItem> images;
  final bool bookmarked;
  /// `'support'`, `'against'`, or `null`.
  final String? userReaction;
  final ReadProgressInfo? readProgress;
  final String? whyShown;

  factory FeedCardItem.fromJson(Map<String, dynamic> json) {
    final rp = jsonMap(json['read_progress']);
    final rawWhy = json['why_shown'];
    String? whyShownStr;
    if (rawWhy is String && rawWhy.trim().isNotEmpty) {
      whyShownStr = rawWhy.trim();
    } else if (rawWhy is Map) {
      whyShownStr = jsonString(rawWhy['label'] ?? rawWhy['reason']);
    }
    return FeedCardItem(
      threadId: jsonIntOr(json['thread_id'], 0),
      opPostId: jsonString(json['op_post_id']),
      forumId: jsonIntOr(json['forum_id'], 0),
      forumName: jsonStringOr(json['forum_name']),
      subject: jsonStringOr(json['subject']),
      excerpt: jsonStringOr(json['excerpt']),
      excerptTruncated: jsonBool(json['excerpt_truncated']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      avatarUrl: jsonString(json['avatar_url']),
      createdAt: jsonInt(json['created_at']),
      latestPostAt: jsonInt(json['latest_post_at']),
      replyCount: jsonIntOr(json['reply_count'], 0),
      supportCount: jsonIntOr(json['support_count'], 0),
      opposeCount: jsonIntOr(json['oppose_count'], 0),
      topic: jsonString(json['topic']),
      topicLabel: jsonString(json['topic_label']),
      images: jsonList(json['images'])
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(FeedImageItem.fromJson)
          .toList(growable: false),
      bookmarked: jsonBool(json['bookmarked']),
      userReaction: jsonString(json['user_reaction']),
      readProgress: rp != null ? ReadProgressInfo.fromJson(rp) : null,
      whyShown: whyShownStr,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'op_post_id': opPostId,
        'forum_id': forumId,
        'forum_name': forumName,
        'subject': subject,
        'excerpt': excerpt,
        if (excerptTruncated) 'excerpt_truncated': true,
        'author': author,
        'author_id': authorId,
        'avatar_url': avatarUrl,
        'created_at': createdAt,
        'latest_post_at': latestPostAt,
        'reply_count': replyCount,
        'support_count': supportCount,
        'oppose_count': opposeCount,
        'topic': topic,
        'topic_label': topicLabel,
        'images': images.map((e) => e.toJson()).toList(growable: false),
        'bookmarked': bookmarked,
        'user_reaction': userReaction,
        'read_progress': readProgress?.toJson(),
        if (whyShown != null) 'why_shown': whyShown,
      };

  FeedCardItem copyWith({
    int? threadId,
    String? opPostId,
    int? forumId,
    String? forumName,
    String? subject,
    String? excerpt,
    bool? excerptTruncated,
    String? author,
    int? authorId,
    String? avatarUrl,
    int? createdAt,
    int? latestPostAt,
    int? replyCount,
    int? supportCount,
    int? opposeCount,
    String? topic,
    String? topicLabel,
    List<FeedImageItem>? images,
    bool? bookmarked,
    String? userReaction,
    bool clearUserReaction = false,
    ReadProgressInfo? readProgress,
    String? whyShown,
  }) {
    return FeedCardItem(
      threadId: threadId ?? this.threadId,
      opPostId: opPostId ?? this.opPostId,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      subject: subject ?? this.subject,
      excerpt: excerpt ?? this.excerpt,
      excerptTruncated: excerptTruncated ?? this.excerptTruncated,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      createdAt: createdAt ?? this.createdAt,
      latestPostAt: latestPostAt ?? this.latestPostAt,
      replyCount: replyCount ?? this.replyCount,
      supportCount: supportCount ?? this.supportCount,
      opposeCount: opposeCount ?? this.opposeCount,
      topic: topic ?? this.topic,
      topicLabel: topicLabel ?? this.topicLabel,
      images: images ?? this.images,
      bookmarked: bookmarked ?? this.bookmarked,
      userReaction:
          clearUserReaction ? null : (userReaction ?? this.userReaction),
      readProgress: readProgress ?? this.readProgress,
      whyShown: whyShown ?? this.whyShown,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedCardItem &&
            other.threadId == threadId &&
            other.opPostId == opPostId &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.subject == subject &&
            other.excerpt == excerpt &&
            other.excerptTruncated == excerptTruncated &&
            other.author == author &&
            other.authorId == authorId &&
            other.avatarUrl == avatarUrl &&
            other.createdAt == createdAt &&
            other.latestPostAt == latestPostAt &&
            other.replyCount == replyCount &&
            other.supportCount == supportCount &&
            other.opposeCount == opposeCount &&
            other.topic == topic &&
            other.topicLabel == topicLabel &&
            _listEq.equals(other.images, images) &&
            other.bookmarked == bookmarked &&
            other.userReaction == userReaction &&
            other.readProgress == readProgress &&
            other.whyShown == whyShown);
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        threadId,
        opPostId,
        forumId,
        forumName,
        subject,
        excerpt,
        excerptTruncated,
        author,
        authorId,
        avatarUrl,
        createdAt,
        latestPostAt,
        replyCount,
        supportCount,
        opposeCount,
        topic,
        topicLabel,
        _listEq.hash(images),
        bookmarked,
        userReaction,
        readProgress,
        whyShown,
      ]);
}

/// Exhaustion & caught-up metadata returned by `/api/feed/for-you` and
/// `/api/feed/quality` (backend B1).
@immutable
class FeedExhaustionMeta {
  const FeedExhaustionMeta({
    this.caughtUp = false,
    this.stage = 'auto',
    this.nextStage,
    this.hiddenReadCount = 0,
    this.demotedSkipCount = 0,
    this.dividerIndex,
    this.dividerStage,
    this.primaryCount = 0,
  });

  final bool caughtUp;
  final String stage;
  final String? nextStage;
  final int hiddenReadCount;
  final int demotedSkipCount;
  final int? dividerIndex;
  final String? dividerStage;
  final int primaryCount;

  bool get hasNoticeableSuppression =>
      caughtUp || hiddenReadCount > 0 || demotedSkipCount > 0;

  factory FeedExhaustionMeta.fromJson(Map<String, dynamic> json) {
    return FeedExhaustionMeta(
      caughtUp: jsonBool(json['caught_up']),
      stage: jsonStringOr(json['stage'], 'auto'),
      nextStage: jsonString(json['next_stage']),
      hiddenReadCount: jsonIntOr(json['hidden_read_count'], 0),
      demotedSkipCount: jsonIntOr(json['demoted_skip_count'], 0),
      dividerIndex: jsonInt(json['divider_index']),
      dividerStage: jsonString(json['divider_stage']),
      primaryCount: jsonIntOr(json['primary_count'], 0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'caught_up': caughtUp,
        'stage': stage,
        if (nextStage != null) 'next_stage': nextStage,
        'hidden_read_count': hiddenReadCount,
        'demoted_skip_count': demotedSkipCount,
        if (dividerIndex != null) 'divider_index': dividerIndex,
        if (dividerStage != null) 'divider_stage': dividerStage,
        'primary_count': primaryCount,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedExhaustionMeta &&
            other.caughtUp == caughtUp &&
            other.stage == stage &&
            other.nextStage == nextStage &&
            other.hiddenReadCount == hiddenReadCount &&
            other.demotedSkipCount == demotedSkipCount &&
            other.dividerIndex == dividerIndex &&
            other.dividerStage == dividerStage &&
            other.primaryCount == primaryCount);
  }

  @override
  int get hashCode => Object.hash(
        caughtUp,
        stage,
        nextStage,
        hiddenReadCount,
        demotedSkipCount,
        dividerIndex,
        dividerStage,
        primaryCount,
      );
}

/// Active feed UX preferences echoed by `/api/feed/for-you` and `/api/feed/quality`.
@immutable
class FeedPrefsSummary {
  const FeedPrefsSummary({
    this.defaultHomeTab = 'for_you',
    this.hideReadInRecommended = true,
    this.enableSkipDemotion = true,
    this.autoExpandExhausted = true,
    this.resurfaceMode = 'smart',
  });

  final String defaultHomeTab;
  final bool hideReadInRecommended;
  final bool enableSkipDemotion;
  final bool autoExpandExhausted;
  final String resurfaceMode;

  factory FeedPrefsSummary.fromJson(Map<String, dynamic> json) {
    return FeedPrefsSummary(
      defaultHomeTab: jsonStringOr(json['default_home_tab'], 'for_you'),
      hideReadInRecommended: jsonBool(
        json['hide_read_in_recommended'],
        fallback: true,
      ),
      enableSkipDemotion: jsonBool(
        json['enable_skip_demotion'],
        fallback: true,
      ),
      autoExpandExhausted: jsonBool(
        json['auto_expand_exhausted'],
        fallback: true,
      ),
      resurfaceMode: jsonStringOr(json['resurface_mode'], 'smart'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'default_home_tab': defaultHomeTab,
        'hide_read_in_recommended': hideReadInRecommended,
        'enable_skip_demotion': enableSkipDemotion,
        'auto_expand_exhausted': autoExpandExhausted,
        'resurface_mode': resurfaceMode,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedPrefsSummary &&
            other.defaultHomeTab == defaultHomeTab &&
            other.hideReadInRecommended == hideReadInRecommended &&
            other.enableSkipDemotion == enableSkipDemotion &&
            other.autoExpandExhausted == autoExpandExhausted &&
            other.resurfaceMode == resurfaceMode);
  }

  @override
  int get hashCode => Object.hash(
        defaultHomeTab,
        hideReadInRecommended,
        enableSkipDemotion,
        autoExpandExhausted,
        resurfaceMode,
      );
}

/// Effective filters echoed by `/api/latest?rich=1` (backend B2).
@immutable
class AppliedFeedFilters {
  const AppliedFeedFilters({
    this.hideMask = 0,
    this.hiddenSlugs = const <String>[],
    this.filterAds = false,
    this.guardMask = 0,
    this.guardSlugs = const <String>[],
    this.topic,
    this.lens,
    this.unreadOnly = false,
    this.sort,
    this.scope,
    this.forumId,
    this.inheritedHideMask = false,
    this.inheritedGuardMask = false,
    this.window,
  });

  final int hideMask;
  final List<String> hiddenSlugs;
  final bool filterAds;
  final int guardMask;
  final List<String> guardSlugs;
  final String? topic;
  final String? lens;
  final bool unreadOnly;
  final String? sort;
  final String? scope;
  final int? forumId;
  final bool inheritedHideMask;
  final bool inheritedGuardMask;
  final String? window;

  factory AppliedFeedFilters.fromJson(Map<String, dynamic> json) {
    final mask = jsonIntOr(json['hide_mask'], 0);
    return AppliedFeedFilters(
      hideMask: mask,
      hiddenSlugs: jsonStringList(json['hidden_slugs']),
      filterAds: jsonBool(json['filter_ads'], fallback: mask != 0),
      guardMask: jsonIntOr(json['guard_mask'] ?? json['style_guard_mask'], 0),
      guardSlugs: jsonStringList(
        json['guard_slugs'] ?? json['style_guard_slugs'],
      ),
      topic: jsonString(json['topic']),
      lens: jsonString(json['lens'] ?? json['style_lens']),
      unreadOnly: jsonBool(json['unread'] ?? json['unread_only']),
      sort: jsonString(json['sort']),
      scope: jsonString(json['scope']),
      forumId: jsonInt(json['forum_id']),
      inheritedHideMask: jsonBool(json['inherited_hide_mask']),
      inheritedGuardMask: jsonBool(json['inherited_guard_mask']),
      window: jsonString(json['window']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'hide_mask': hideMask,
        if (hiddenSlugs.isNotEmpty) 'hidden_slugs': hiddenSlugs,
        'filter_ads': filterAds,
        'guard_mask': guardMask,
        if (guardSlugs.isNotEmpty) 'guard_slugs': guardSlugs,
        if (topic != null) 'topic': topic,
        if (lens != null) 'lens': lens,
        'unread': unreadOnly,
        if (sort != null) 'sort': sort,
        if (scope != null) 'scope': scope,
        if (forumId != null) 'forum_id': forumId,
        'inherited_hide_mask': inheritedHideMask,
        'inherited_guard_mask': inheritedGuardMask,
        if (window != null) 'window': window,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AppliedFeedFilters &&
            other.hideMask == hideMask &&
            _listEq.equals(other.hiddenSlugs, hiddenSlugs) &&
            other.filterAds == filterAds &&
            other.guardMask == guardMask &&
            _listEq.equals(other.guardSlugs, guardSlugs) &&
            other.topic == topic &&
            other.lens == lens &&
            other.unreadOnly == unreadOnly &&
            other.sort == sort &&
            other.scope == scope &&
            other.forumId == forumId &&
            other.inheritedHideMask == inheritedHideMask &&
            other.inheritedGuardMask == inheritedGuardMask &&
            other.window == window);
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        hideMask,
        _listEq.hash(hiddenSlugs),
        filterAds,
        guardMask,
        _listEq.hash(guardSlugs),
        topic,
        lens,
        unreadOnly,
        sort,
        scope,
        forumId,
        inheritedHideMask,
        inheritedGuardMask,
        window,
      ]);
}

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

/// Business tag bitmask definition (`tag_masks.py`, 7 bits).
@immutable
class TaxonomyTagSpec {
  const TaxonomyTagSpec({
    required this.bit,
    required this.slug,
    required this.label,
    this.defaultHidden = false,
  });

  final int bit;
  final String slug;
  final String label;
  final bool defaultHidden;

  factory TaxonomyTagSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyTagSpec(
      bit: jsonIntOr(json['bit'], 0),
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      defaultHidden: jsonBool(json['default_hidden']),
    );
  }
}

/// Parent topic group definition (`decision_taxonomy.py`, 9 groups).
@immutable
class TaxonomyTopicGroup {
  const TaxonomyTopicGroup({
    required this.slug,
    required this.label,
  });

  final String slug;
  final String label;

  String get filterValue => 'group:$slug';

  factory TaxonomyTopicGroup.fromJson(Map<String, dynamic> json) {
    return TaxonomyTopicGroup(
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
    );
  }
}

/// Fine-grained topic definition (`decision_taxonomy.py`, 22 topics).
@immutable
class TaxonomyTopicSpec {
  const TaxonomyTopicSpec({
    required this.slug,
    required this.label,
    required this.groupSlug,
    this.groupLabel = '',
    this.description = '',
  });

  final String slug;
  final String label;
  final String groupSlug;
  final String groupLabel;
  final String description;

  factory TaxonomyTopicSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyTopicSpec(
      slug: jsonStringOr(json['key'] ?? json['slug']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      groupSlug: jsonStringOr(json['group_slug'] ?? json['group']),
      groupLabel: jsonStringOr(json['group_label_zh'] ?? json['group_label']),
      description: jsonStringOr(json['description_zh'] ?? json['description']),
    );
  }
}

/// Style guardrail bitmask definition (`abstract_styles.py`, 5 bits).
@immutable
class TaxonomyGuardSpec {
  const TaxonomyGuardSpec({
    required this.bit,
    required this.slug,
    required this.label,
    this.description = '',
  });

  final int bit;
  final String slug;
  final String label;
  final String description;

  factory TaxonomyGuardSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyGuardSpec(
      bit: jsonIntOr(json['bit'], 0),
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      description: jsonStringOr(json['description_zh'] ?? json['description']),
    );
  }
}

/// Discovery lens definition (`abstract_styles.py`, 7 lenses).
@immutable
class TaxonomyLensSpec {
  const TaxonomyLensSpec({
    required this.slug,
    required this.label,
    this.description = '',
  });

  final String slug;
  final String label;
  final String description;

  factory TaxonomyLensSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyLensSpec(
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      description: jsonStringOr(json['description'] ?? json['description_zh']),
    );
  }
}

/// Complete feed taxonomy (7 hide_mask tags, 9 topic groups / 22 topics,
/// 5 content guards, 7 discovery lenses), parsed from `/api/app/bootstrap`'s
/// `taxonomy` payload with full static fallback matching `/srv/bbs-archive`.
@immutable
class FeedTaxonomy {
  const FeedTaxonomy({
    required this.tags,
    required this.topicGroups,
    required this.topics,
    required this.guards,
    required this.lenses,
  });

  /// All 7 hide_mask bits enabled.
  static const int kAllHideMask = 0x7F;

  /// Default server hide_mask: all 7 tag filters enabled (127).
  static const int kDefaultHideMask = kAllHideMask;

  /// One-tap clean-stream preset: commercial_ad + secondhand + closed + water + coord = 109.
  static const int kCleanStreamHideMask = 1 | 4 | 8 | 32 | 64;

  final List<TaxonomyTagSpec> tags;
  final List<TaxonomyTopicGroup> topicGroups;
  final List<TaxonomyTopicSpec> topics;
  final List<TaxonomyGuardSpec> guards;
  final List<TaxonomyLensSpec> lenses;

  List<TaxonomyTopicSpec> topicsInGroup(String groupSlug) =>
      topics.where((t) => t.groupSlug == groupSlug).toList(growable: false);

  String? topicLabelFor(String? rawTopic) {
    if (rawTopic == null || rawTopic.trim().isEmpty) return null;
    final clean = rawTopic.trim();
    if (clean.startsWith('group:')) {
      final grpSlug = clean.substring(6);
      for (final g in topicGroups) {
        if (g.slug == grpSlug) return g.label;
      }
      return grpSlug;
    }
    for (final t in topics) {
      if (t.slug == clean) return t.label;
    }
    return clean;
  }

  String? lensLabelFor(String? rawLens) {
    if (rawLens == null || rawLens.trim().isEmpty) return null;
    final clean = rawLens.trim();
    for (final l in lenses) {
      if (l.slug == clean) return l.label;
    }
    return clean;
  }

  static const FeedTaxonomy defaults = FeedTaxonomy(
    tags: <TaxonomyTagSpec>[
      TaxonomyTagSpec(
        bit: 1 << 0,
        slug: 'commercial_ad',
        label: '商业推广',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 1,
        slug: 'job_referral',
        label: '内推招聘',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 2,
        slug: 'secondhand_sublease',
        label: '二手租转',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 3,
        slug: 'closed_tombstone',
        label: '已出/失效',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 4,
        slug: 'price_shopping_qa',
        label: '问价避坑',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 5,
        slug: 'water_spam',
        label: '灌水/散水',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 6,
        slug: 'coord_utility',
        label: '撮合/跑腿事务',
        defaultHidden: true,
      ),
    ],
    topicGroups: <TaxonomyTopicGroup>[
      TaxonomyTopicGroup(slug: 'academics', label: '学业教务'),
      TaxonomyTopicGroup(slug: 'grad', label: '升学科研'),
      TaxonomyTopicGroup(slug: 'career', label: '求职职场'),
      TaxonomyTopicGroup(slug: 'campus', label: '校园治理'),
      TaxonomyTopicGroup(slug: 'emotion', label: '情感心理'),
      TaxonomyTopicGroup(slug: 'lifestyle', label: '生活消费'),
      TaxonomyTopicGroup(slug: 'utility', label: '互助事务'),
      TaxonomyTopicGroup(slug: 'tech_culture', label: '技术文娱'),
      TaxonomyTopicGroup(slug: 'society_misc', label: '社会与兜底'),
    ],
    topics: <TaxonomyTopicSpec>[
      TaxonomyTopicSpec(
        slug: 'course_exam',
        label: '选课真题与资料',
        groupSlug: 'academics',
        groupLabel: '学业教务',
      ),
      TaxonomyTopicSpec(
        slug: 'campus_admin',
        label: '体测乐跑与微教务',
        groupSlug: 'academics',
        groupLabel: '学业教务',
      ),
      TaxonomyTopicSpec(
        slug: 'grad_apply',
        label: '保研考研与留学',
        groupSlug: 'grad',
        groupLabel: '升学科研',
      ),
      TaxonomyTopicSpec(
        slug: 'advisor_lab',
        label: '导师教研室与竞赛',
        groupSlug: 'grad',
        groupLabel: '升学科研',
      ),
      TaxonomyTopicSpec(
        slug: 'career_offer',
        label: '校招实习与Offer',
        groupSlug: 'career',
        groupLabel: '求职职场',
      ),
      TaxonomyTopicSpec(
        slug: 'career_gov_work',
        label: '考公选调与职场',
        groupSlug: 'career',
        groupLabel: '求职职场',
      ),
      TaxonomyTopicSpec(
        slug: 'campus_breaking',
        label: '校园突发与维权舆情',
        groupSlug: 'campus',
        groupLabel: '校园治理',
      ),
      TaxonomyTopicSpec(
        slug: 'dorm_logistics',
        label: '宿舍后勤与资助',
        groupSlug: 'campus',
        groupLabel: '校园治理',
      ),
      TaxonomyTopicSpec(
        slug: 'ebike_transit',
        label: '电动车与校园交通',
        groupSlug: 'campus',
        groupLabel: '校园治理',
      ),
      TaxonomyTopicSpec(
        slug: 'love_relation',
        label: '恋爱情感与两性',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'dating_match',
        label: '征友脱单与鹊桥',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'mental_emo',
        label: '心理内耗与情绪树洞',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'family_life',
        label: '原生家庭与亲友',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'food_local',
        label: '吃喝探店与周边消费',
        groupSlug: 'lifestyle',
        groupLabel: '生活消费',
      ),
      TaxonomyTopicSpec(
        slug: 'health_fitness',
        label: '医疗健康与运动健身',
        groupSlug: 'lifestyle',
        groupLabel: '生活消费',
      ),
      TaxonomyTopicSpec(
        slug: 'buddy_social',
        label: '找搭子约伴与组局',
        groupSlug: 'utility',
        groupLabel: '互助事务',
      ),
      TaxonomyTopicSpec(
        slug: 'errand_lost',
        label: '失物拼车与跑腿借物',
        groupSlug: 'utility',
        groupLabel: '互助事务',
      ),
      TaxonomyTopicSpec(
        slug: 'tech_ai',
        label: '数码IT与AI工具',
        groupSlug: 'tech_culture',
        groupLabel: '技术文娱',
      ),
      TaxonomyTopicSpec(
        slug: 'photo_art',
        label: '视觉摄影与文艺创作',
        groupSlug: 'tech_culture',
        groupLabel: '技术文娱',
      ),
      TaxonomyTopicSpec(
        slug: 'game_acg_ent',
        label: '游戏电竞ACG与文娱',
        groupSlug: 'tech_culture',
        groupLabel: '技术文娱',
      ),
      TaxonomyTopicSpec(
        slug: 'news_finance',
        label: '社科时政与投资理财',
        groupSlug: 'society_misc',
        groupLabel: '社会与兜底',
      ),
      TaxonomyTopicSpec(
        slug: 'meta_water_trade',
        label: '灌水站务与交易广告',
        groupSlug: 'society_misc',
        groupLabel: '社会与兜底',
      ),
    ],
    guards: <TaxonomyGuardSpec>[
      TaxonomyGuardSpec(
        bit: 1 << 0,
        slug: 'no_nsfw',
        label: '公共防社死',
        description: '隐藏性/身体露骨内容',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 1,
        slug: 'no_hostility',
        label: '免戾气',
        description: '隐藏外向攻击/挂人/脏话泄愤帖',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 2,
        slug: 'no_distress',
        label: '护心少致郁',
        description: '隐藏极度绝望/重度致郁焦虑帖',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 3,
        slug: 'no_flex',
        label: '免凡尔赛焦虑',
        description: '隐藏凡尔赛炫耀与攀比焦虑帖',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 4,
        slug: 'no_drama',
        label: '免狗血吃瓜',
        description: '隐藏高狗血/窥私吃瓜帖',
      ),
    ],
    lenses: <TaxonomyLensSpec>[
      TaxonomyLensSpec(
        slug: 'fun',
        label: '抽象乐子',
        description: '高抽象玩梗与幽默整活内容',
      ),
      TaxonomyLensSpec(
        slug: 'deep',
        label: '深度思辨',
        description: '具备系统视野与深度思辨的讨论',
      ),
      TaxonomyLensSpec(
        slug: 'rational_debate',
        label: '理性热议',
        description: '高立场争议但低戾气的理性辩论',
      ),
      TaxonomyLensSpec(
        slug: 'drama',
        label: '吃瓜现场',
        description: '戏剧反转、神人奇事与后续追踪',
      ),
      TaxonomyLensSpec(
        slug: 'story',
        label: '真人故事',
        description: '第一人称真实自剖与完整经历叙事',
      ),
      TaxonomyLensSpec(
        slug: 'warm',
        label: '温暖治愈',
        description: '正向温暖治愈且低戾气的内容',
      ),
      TaxonomyLensSpec(
        slug: 'evergreen',
        label: '常青指南',
        description: '跨学期不过时的实测攻略与参考',
      ),
    ],
  );

  factory FeedTaxonomy.fromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return defaults;

    final parsedTags = jsonList(json['tags'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyTagSpec.fromJson)
        .where((t) => t.bit > 0 && t.slug.isNotEmpty && t.label.isNotEmpty)
        .toList(growable: false);

    final parsedGroups = jsonList(json['topic_groups'] ?? json['groups'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyTopicGroup.fromJson)
        .where((g) => g.slug.isNotEmpty && g.label.isNotEmpty)
        .toList(growable: false);

    final parsedTopics = jsonList(json['topics'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyTopicSpec.fromJson)
        .where((t) => t.slug.isNotEmpty && t.label.isNotEmpty)
        .toList(growable: false);

    final parsedGuards = jsonList(json['guards'] ?? json['style_guards'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyGuardSpec.fromJson)
        .where((g) => g.bit > 0 && g.slug.isNotEmpty && g.label.isNotEmpty)
        .toList(growable: false);

    final parsedLenses = jsonList(json['lenses'] ?? json['style_lenses'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyLensSpec.fromJson)
        .where((l) => l.slug.isNotEmpty && l.label.isNotEmpty)
        .toList(growable: false);

    return FeedTaxonomy(
      tags: parsedTags.isNotEmpty ? parsedTags : defaults.tags,
      topicGroups:
          parsedGroups.isNotEmpty ? parsedGroups : defaults.topicGroups,
      topics: parsedTopics.isNotEmpty ? parsedTopics : defaults.topics,
      guards: parsedGuards.isNotEmpty ? parsedGuards : defaults.guards,
      lenses: parsedLenses.isNotEmpty ? parsedLenses : defaults.lenses,
    );
  }
}
