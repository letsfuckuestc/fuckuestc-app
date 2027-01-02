import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';
import 'thread_post_models.dart';

const _listEq = ListEquality<dynamic>();
const _mapEq = MapEquality<dynamic, dynamic>();

/// Single post/floor inside a thread detail response or live Hepan merge.
@immutable
class PostItem {
  const PostItem({
    required this.sourcePostId,
    required this.sequenceNo,
    required this.author,
    this.authorId,
    this.avatarUrl,
    this.postedAt,
    required this.content,
    this.isAnonymous = false,
    this.isOp = false,
    this.supportCount = 0,
    this.opposeCount = 0,
    this.userReaction,
    this.bookmarked = false,
    this.revisionCount = 0,
    this.replyTo,
    this.attachments = const <AttachmentItem>[],
    this.isLiveRealtime = false,
    this.crossReplyCount = 0,
    this.isAuthorMuted = false,
    this.essenceReason,
  });

  final String sourcePostId;
  final int sequenceNo;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final int? postedAt;
  final String content;
  final bool isAnonymous;
  final bool isOp;
  final int supportCount;
  final int opposeCount;
  /// `'support'`, `'against'`, or `null`.
  final String? userReaction;
  final bool bookmarked;
  final int revisionCount;
  final ReplyToInfo? replyTo;
  final List<AttachmentItem> attachments;
  /// True when merged from direct Hepan `GET /_/post/list` before archive sync.
  final bool isLiveRealtime;
  /// Number of replies referencing this floor across the entire thread (B5).
  final int crossReplyCount;
  /// True when the floor's author is muted by the signed-in user (B5).
  final bool isAuthorMuted;
  /// Optional essence/summary inclusion reason badge (B5).
  final String? essenceReason;

  int? get numericPostId => int.tryParse(sourcePostId);

  factory PostItem.fromJson(Map<String, dynamic> json) {
    final replyToMap = jsonMap(json['reply_to']);
    final spid = jsonStringOr(
      json['source_post_id'] ?? json['post_id'] ?? json['pid'],
    );
    final seq = jsonIntOr(json['sequence_no'] ?? json['position'], 0);
    final rawEssence = jsonString(json['essence_reason'])?.trim();
    return PostItem(
      sourcePostId: spid,
      sequenceNo: seq,
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      avatarUrl: jsonString(json['avatar_url']),
      postedAt: jsonInt(json['posted_at'] ?? json['dateline']),
      content: jsonStringOr(json['content'] ?? json['message']),
      isAnonymous: jsonBool(json['is_anonymous']),
      isOp: jsonBool(json['is_op'], fallback: seq == 1),
      supportCount: jsonIntOr(json['support_count'] ?? json['support'], 0),
      opposeCount: jsonIntOr(json['oppose_count'] ?? json['oppose'], 0),
      userReaction: jsonString(json['user_reaction']),
      bookmarked: jsonBool(json['bookmarked']),
      revisionCount: jsonIntOr(json['revision_count'], 0),
      replyTo: replyToMap != null ? ReplyToInfo.fromJson(replyToMap) : null,
      attachments: jsonList(json['attachments'])
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(AttachmentItem.fromJson)
          .toList(growable: false),
      isLiveRealtime: jsonBool(json['is_live_realtime']),
      crossReplyCount: jsonIntOr(json['cross_reply_count'], 0),
      isAuthorMuted: jsonBool(json['is_author_muted']),
      essenceReason:
          (rawEssence != null && rawEssence.isNotEmpty) ? rawEssence : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'source_post_id': sourcePostId,
        'sequence_no': sequenceNo,
        'author': author,
        'author_id': authorId,
        'avatar_url': avatarUrl,
        'posted_at': postedAt,
        'content': content,
        'is_anonymous': isAnonymous,
        'is_op': isOp,
        'support_count': supportCount,
        'oppose_count': opposeCount,
        'user_reaction': userReaction,
        'bookmarked': bookmarked,
        'revision_count': revisionCount,
        'reply_to': replyTo?.toJson(),
        'attachments':
            attachments.map((a) => a.toJson()).toList(growable: false),
        if (isLiveRealtime) 'is_live_realtime': true,
        if (crossReplyCount > 0) 'cross_reply_count': crossReplyCount,
        if (isAuthorMuted) 'is_author_muted': true,
        if (essenceReason != null) 'essence_reason': essenceReason,
      };

  PostItem copyWith({
    String? sourcePostId,
    int? sequenceNo,
    String? author,
    int? authorId,
    String? avatarUrl,
    int? postedAt,
    String? content,
    bool? isAnonymous,
    bool? isOp,
    int? supportCount,
    int? opposeCount,
    String? userReaction,
    bool clearUserReaction = false,
    bool? bookmarked,
    int? revisionCount,
    ReplyToInfo? replyTo,
    List<AttachmentItem>? attachments,
    bool? isLiveRealtime,
    int? crossReplyCount,
    bool? isAuthorMuted,
    String? essenceReason,
    bool clearEssenceReason = false,
  }) {
    return PostItem(
      sourcePostId: sourcePostId ?? this.sourcePostId,
      sequenceNo: sequenceNo ?? this.sequenceNo,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      postedAt: postedAt ?? this.postedAt,
      content: content ?? this.content,
      isAnonymous: isAnonymous ?? this.isAnonymous,
      isOp: isOp ?? this.isOp,
      supportCount: supportCount ?? this.supportCount,
      opposeCount: opposeCount ?? this.opposeCount,
      userReaction:
          clearUserReaction ? null : (userReaction ?? this.userReaction),
      bookmarked: bookmarked ?? this.bookmarked,
      revisionCount: revisionCount ?? this.revisionCount,
      replyTo: replyTo ?? this.replyTo,
      attachments: attachments ?? this.attachments,
      isLiveRealtime: isLiveRealtime ?? this.isLiveRealtime,
      crossReplyCount: crossReplyCount ?? this.crossReplyCount,
      isAuthorMuted: isAuthorMuted ?? this.isAuthorMuted,
      essenceReason:
          clearEssenceReason ? null : (essenceReason ?? this.essenceReason),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PostItem &&
            other.sourcePostId == sourcePostId &&
            other.sequenceNo == sequenceNo &&
            other.author == author &&
            other.authorId == authorId &&
            other.avatarUrl == avatarUrl &&
            other.postedAt == postedAt &&
            other.content == content &&
            other.isAnonymous == isAnonymous &&
            other.isOp == isOp &&
            other.supportCount == supportCount &&
            other.opposeCount == opposeCount &&
            other.userReaction == userReaction &&
            other.bookmarked == bookmarked &&
            other.revisionCount == revisionCount &&
            other.replyTo == replyTo &&
            _listEq.equals(other.attachments, attachments) &&
            other.isLiveRealtime == isLiveRealtime &&
            other.crossReplyCount == crossReplyCount &&
            other.isAuthorMuted == isAuthorMuted &&
            other.essenceReason == essenceReason);
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        sourcePostId,
        sequenceNo,
        author,
        authorId,
        avatarUrl,
        postedAt,
        content,
        isAnonymous,
        isOp,
        supportCount,
        opposeCount,
        userReaction,
        bookmarked,
        revisionCount,
        replyTo,
        _listEq.hash(attachments),
        isLiveRealtime,
        crossReplyCount,
        isAuthorMuted,
        essenceReason,
      ]);
}

/// Participant summary inside [ThreadTopicMap].
@immutable
class TopicMapParticipant {
  const TopicMapParticipant({
    this.authorId,
    required this.author,
    this.postCount = 0,
    this.firstSeq,
    this.avatarUrl,
  });

  final int? authorId;
  final String author;
  final int postCount;
  final int? firstSeq;
  final String? avatarUrl;

  factory TopicMapParticipant.fromJson(Map<String, dynamic> json) {
    return TopicMapParticipant(
      authorId: jsonInt(json['author_id'] ?? json['uid']),
      author: jsonStringOr(json['author'] ?? json['username']),
      postCount: jsonIntOr(json['post_count'] ?? json['count'], 0),
      firstSeq: jsonInt(json['first_seq'] ?? json['first_floor']),
      avatarUrl: jsonString(json['avatar_url']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (authorId != null) 'author_id': authorId,
        'author': author,
        'post_count': postCount,
        if (firstSeq != null) 'first_seq': firstSeq,
        if (avatarUrl != null) 'avatar_url': avatarUrl,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is TopicMapParticipant &&
            other.authorId == authorId &&
            other.author == author &&
            other.postCount == postCount &&
            other.firstSeq == firstSeq &&
            other.avatarUrl == avatarUrl);
  }

  @override
  int get hashCode =>
      Object.hash(authorId, author, postCount, firstSeq, avatarUrl);
}

/// Thread overview summary returned inside `api_thread_rich` (`topic_map`).
@immutable
class ThreadTopicMap {
  const ThreadTopicMap({
    this.totalPosts = 0,
    this.participantCount = 0,
    this.imageCount = 0,
    this.hotFloors = const <int>[],
    this.participants = const <TopicMapParticipant>[],
  });

  final int totalPosts;
  final int participantCount;
  final int imageCount;
  final List<int> hotFloors;
  final List<TopicMapParticipant> participants;

  bool get hasContent =>
      participantCount > 0 ||
      participants.isNotEmpty ||
      hotFloors.isNotEmpty ||
      imageCount > 0;

  factory ThreadTopicMap.fromJson(Map<String, dynamic> json) {
    final participants = jsonList(json['participants'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TopicMapParticipant.fromJson)
        .where((p) => p.author.trim().isNotEmpty)
        .toList(growable: false);
    final rawHot = jsonList(json['hot_floors'] ?? json['hot_posts']);
    final hotFloors = <int>[];
    for (final item in rawHot) {
      final asNum = jsonInt(item);
      if (asNum != null && asNum > 0) {
        hotFloors.add(asNum);
      } else {
        final m = jsonMap(item);
        final seq = jsonInt(m?['floor'] ?? m?['sequence_no']);
        if (seq != null && seq > 0) hotFloors.add(seq);
      }
    }
    return ThreadTopicMap(
      totalPosts: jsonIntOr(json['total_posts'], 0),
      participantCount: jsonIntOr(
        json['participant_count'],
        participants.length,
      ),
      imageCount: jsonIntOr(json['image_count'] ?? json['images_count'], 0),
      hotFloors: List<int>.unmodifiable(hotFloors),
      participants: participants,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'total_posts': totalPosts,
        'participant_count': participantCount,
        if (imageCount > 0) 'image_count': imageCount,
        if (hotFloors.isNotEmpty) 'hot_floors': hotFloors,
        'participants':
            participants.map((p) => p.toJson()).toList(growable: false),
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadTopicMap &&
            other.totalPosts == totalPosts &&
            other.participantCount == participantCount &&
            other.imageCount == imageCount &&
            _listEq.equals(other.hotFloors, hotFloors) &&
            _listEq.equals(other.participants, participants));
  }

  @override
  int get hashCode => Object.hash(
        totalPosts,
        participantCount,
        imageCount,
        _listEq.hash(hotFloors),
        _listEq.hash(participants),
      );
}

/// Sparse date anchor for jumping along a thread's timeline (`timeline_meta`).
@immutable
class ThreadTimelineAnchor {
  const ThreadTimelineAnchor({
    required this.floor,
    required this.postedAt,
  });

  final int floor;
  final int postedAt;

  static ThreadTimelineAnchor? tryParse(Object? raw) {
    if (raw is List && raw.length >= 2) {
      final floor = jsonInt(raw[0]);
      final ts = jsonInt(raw[1]);
      if (floor != null && floor > 0 && ts != null && ts > 0) {
        return ThreadTimelineAnchor(floor: floor, postedAt: ts);
      }
      return null;
    }
    final map = jsonMap(raw);
    if (map != null) {
      final floor = jsonInt(map['floor'] ?? map['sequence_no'] ?? map['seq']);
      final ts = jsonInt(map['posted_at'] ?? map['ts'] ?? map['timestamp']);
      if (floor != null && floor > 0 && ts != null && ts > 0) {
        return ThreadTimelineAnchor(floor: floor, postedAt: ts);
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'floor': floor,
        'posted_at': postedAt,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ThreadTimelineAnchor &&
          other.floor == floor &&
          other.postedAt == postedAt);

  @override
  int get hashCode => Object.hash(floor, postedAt);
}

/// Timeline metadata returned inside `api_thread_rich` (`timeline_meta`).
@immutable
class ThreadTimelineMeta {
  const ThreadTimelineMeta({
    this.firstPostedAt,
    this.lastPostedAt,
    this.dateAnchors = const <ThreadTimelineAnchor>[],
    this.anchorsDegraded = false,
  });

  final int? firstPostedAt;
  final int? lastPostedAt;
  final List<ThreadTimelineAnchor> dateAnchors;
  final bool anchorsDegraded;

  factory ThreadTimelineMeta.fromJson(Map<String, dynamic> json) {
    final anchors = jsonList(json['date_anchors'])
        .map(ThreadTimelineAnchor.tryParse)
        .whereType<ThreadTimelineAnchor>()
        .toList(growable: false);
    return ThreadTimelineMeta(
      firstPostedAt: jsonInt(json['first_posted_at']),
      lastPostedAt: jsonInt(json['last_posted_at']),
      dateAnchors: anchors,
      anchorsDegraded: jsonBool(json['anchors_degraded']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'first_posted_at': firstPostedAt,
        'last_posted_at': lastPostedAt,
        'date_anchors':
            dateAnchors.map((a) => a.toJson()).toList(growable: false),
        'anchors_degraded': anchorsDegraded,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadTimelineMeta &&
            other.firstPostedAt == firstPostedAt &&
            other.lastPostedAt == lastPostedAt &&
            _listEq.equals(other.dateAnchors, dateAnchors) &&
            other.anchorsDegraded == anchorsDegraded);
  }

  @override
  int get hashCode => Object.hash(
        firstPostedAt,
        lastPostedAt,
        _listEq.hash(dateAnchors),
        anchorsDegraded,
      );
}

/// Paginated response from `GET /api/threads/<tid>?rich=1`.
@immutable
class ThreadDetailResponse {
  const ThreadDetailResponse({
    required this.thread,
    this.page = 1,
    this.pageSize = 20,
    this.totalPosts = 0,
    this.totalPages = 1,
    this.posts = const <PostItem>[],
    this.topicMap,
    this.timelineMeta,
    this.essenceMeta,
  });

  final ThreadMeta thread;
  final int page;
  final int pageSize;
  final int totalPosts;
  final int totalPages;
  final List<PostItem> posts;
  final ThreadTopicMap? topicMap;
  final ThreadTimelineMeta? timelineMeta;
  final Map<String, dynamic>? essenceMeta;

  bool get hasMore => page < totalPages;

  factory ThreadDetailResponse.fromJson(Map<String, dynamic> json) {
    final threadMap = jsonMap(json['thread']) ?? const <String, dynamic>{};
    final page = jsonIntOr(json['page'], 1);
    final pageSize = jsonIntOr(json['page_size'] ?? json['per_page'], 20);
    final posts = jsonList(json['posts'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(PostItem.fromJson)
        .toList(growable: false);
    final totalPosts = jsonIntOr(json['total_posts'], posts.length);
    final totalPages = jsonIntOr(
      json['total_pages'],
      pageSize > 0 ? ((totalPosts + pageSize - 1) ~/ pageSize).clamp(1, 99999) : 1,
    );
    final rawTopicMap = jsonMap(json['topic_map']);
    final rawTimeline = jsonMap(json['timeline_meta']);
    final rawEssenceMeta = jsonMap(json['essence_meta']);
    return ThreadDetailResponse(
      thread: ThreadMeta.fromJson(threadMap),
      page: page,
      pageSize: pageSize,
      totalPosts: totalPosts,
      totalPages: totalPages,
      posts: posts,
      topicMap:
          rawTopicMap != null ? ThreadTopicMap.fromJson(rawTopicMap) : null,
      timelineMeta: rawTimeline != null
          ? ThreadTimelineMeta.fromJson(rawTimeline)
          : null,
      essenceMeta: rawEssenceMeta != null
          ? Map<String, dynamic>.unmodifiable(rawEssenceMeta)
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread': thread.toJson(),
        'page': page,
        'page_size': pageSize,
        'total_posts': totalPosts,
        'total_pages': totalPages,
        'posts': posts.map((p) => p.toJson()).toList(growable: false),
        if (topicMap != null) 'topic_map': topicMap!.toJson(),
        if (timelineMeta != null) 'timeline_meta': timelineMeta!.toJson(),
        if (essenceMeta != null) 'essence_meta': essenceMeta,
      };

  ThreadDetailResponse copyWith({
    ThreadMeta? thread,
    int? page,
    int? pageSize,
    int? totalPosts,
    int? totalPages,
    List<PostItem>? posts,
    ThreadTopicMap? topicMap,
    ThreadTimelineMeta? timelineMeta,
    Map<String, dynamic>? essenceMeta,
  }) {
    return ThreadDetailResponse(
      thread: thread ?? this.thread,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      totalPosts: totalPosts ?? this.totalPosts,
      totalPages: totalPages ?? this.totalPages,
      posts: posts ?? this.posts,
      topicMap: topicMap ?? this.topicMap,
      timelineMeta: timelineMeta ?? this.timelineMeta,
      essenceMeta: essenceMeta ?? this.essenceMeta,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadDetailResponse &&
            other.thread == thread &&
            other.page == page &&
            other.pageSize == pageSize &&
            other.totalPosts == totalPosts &&
            other.totalPages == totalPages &&
            _listEq.equals(other.posts, posts) &&
            other.topicMap == topicMap &&
            other.timelineMeta == timelineMeta &&
            _mapEq.equals(other.essenceMeta, essenceMeta));
  }

  @override
  int get hashCode => Object.hash(
        thread,
        page,
        pageSize,
        totalPosts,
        totalPages,
        _listEq.hash(posts),
        topicMap,
        timelineMeta,
        _mapEq.hash(essenceMeta),
      );
}
