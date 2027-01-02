import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';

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
