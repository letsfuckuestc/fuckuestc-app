import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import 'feed_models.dart';
import 'json_helpers.dart';

const _listEq = ListEquality<dynamic>();
const _mapEq = MapEquality<dynamic, dynamic>();

/// Target floor quoted/replied to by a post.
@immutable
class ReplyToInfo {
  const ReplyToInfo({
    required this.pid,
    this.floor,
    this.author = '',
    this.authorId,
    this.snippet = '',
  });

  final String pid;
  final int? floor;
  final String author;
  final int? authorId;
  final String snippet;

  factory ReplyToInfo.fromJson(Map<String, dynamic> json) {
    return ReplyToInfo(
      pid: jsonStringOr(json['pid'] ?? json['source_post_id']),
      floor: jsonInt(json['floor'] ?? json['sequence_no']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      snippet: jsonStringOr(json['snippet'] ?? json['excerpt']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'pid': pid,
        'floor': floor,
        'author': author,
        if (authorId != null) 'author_id': authorId,
        'snippet': snippet,
      };

  ReplyToInfo copyWith({
    String? pid,
    int? floor,
    String? author,
    int? authorId,
    String? snippet,
  }) {
    return ReplyToInfo(
      pid: pid ?? this.pid,
      floor: floor ?? this.floor,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      snippet: snippet ?? this.snippet,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReplyToInfo &&
            other.pid == pid &&
            other.floor == floor &&
            other.author == author &&
            other.authorId == authorId &&
            other.snippet == snippet);
  }

  @override
  int get hashCode => Object.hash(pid, floor, author, authorId, snippet);
}

/// Attachment metadata on a thread post.
@immutable
class AttachmentItem {
  const AttachmentItem({
    required this.attachmentId,
    required this.filename,
    this.isImage = false,
    this.size,
    this.width,
    this.height,
    this.previewUrl,
    this.originalUrl,
    this.mimeType,
  });

  final int attachmentId;
  final String filename;
  final bool isImage;
  final int? size;
  final int? width;
  final int? height;
  final String? previewUrl;
  final String? originalUrl;
  final String? mimeType;

  factory AttachmentItem.fromJson(Map<String, dynamic> json) {
    final aid = jsonIntOr(json['attachment_id'] ?? json['aid'], 0);
    return AttachmentItem(
      attachmentId: aid,
      filename: jsonStringOr(json['filename'] ?? json['name']),
      isImage: jsonBool(json['is_image']),
      size: jsonInt(json['size'] ?? json['filesize']),
      width: jsonInt(json['width']),
      height: jsonInt(json['height']),
      previewUrl: jsonString(json['preview_url']) ??
          (aid > 0 ? '/attachment-preview/$aid' : null),
      originalUrl: jsonString(json['original_url']) ??
          (aid > 0 ? '/attachment/$aid' : null),
      mimeType: jsonString(json['mime_type']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'attachment_id': attachmentId,
        'filename': filename,
        'is_image': isImage,
        'size': size,
        'width': width,
        if (height != null) 'height': height,
        'preview_url': previewUrl,
        'original_url': originalUrl,
        if (mimeType != null) 'mime_type': mimeType,
      };

  AttachmentItem copyWith({
    int? attachmentId,
    String? filename,
    bool? isImage,
    int? size,
    int? width,
    int? height,
    String? previewUrl,
    String? originalUrl,
    String? mimeType,
  }) {
    return AttachmentItem(
      attachmentId: attachmentId ?? this.attachmentId,
      filename: filename ?? this.filename,
      isImage: isImage ?? this.isImage,
      size: size ?? this.size,
      width: width ?? this.width,
      height: height ?? this.height,
      previewUrl: previewUrl ?? this.previewUrl,
      originalUrl: originalUrl ?? this.originalUrl,
      mimeType: mimeType ?? this.mimeType,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AttachmentItem &&
            other.attachmentId == attachmentId &&
            other.filename == filename &&
            other.isImage == isImage &&
            other.size == size &&
            other.width == width &&
            other.height == height &&
            other.previewUrl == previewUrl &&
            other.originalUrl == originalUrl &&
            other.mimeType == mimeType);
  }

  @override
  int get hashCode => Object.hash(
        attachmentId,
        filename,
        isImage,
        size,
        width,
        height,
        previewUrl,
        originalUrl,
        mimeType,
      );
}

/// Support / oppose aggregate count pair for a single post.
@immutable
class ReactionCounts {
  const ReactionCounts({
    required this.support,
    required this.oppose,
  });

  final int support;
  final int oppose;

  factory ReactionCounts.fromJson(Map<String, dynamic> json) {
    return ReactionCounts(
      support: jsonIntOr(json['support'] ?? json['support_count'], 0),
      oppose: jsonIntOr(json['oppose'] ?? json['oppose_count'], 0),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'support': support,
        'oppose': oppose,
      };

  ReactionCounts copyWith({
    int? support,
    int? oppose,
  }) {
    return ReactionCounts(
      support: support ?? this.support,
      oppose: oppose ?? this.oppose,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReactionCounts &&
            other.support == support &&
            other.oppose == oppose);
  }

  @override
  int get hashCode => Object.hash(support, oppose);
}

/// Thread interaction capabilities returned inside
/// `GET /api/bbs/thread/<tid>/reactions`.
@immutable
class ThreadInteractInfo {
  const ThreadInteractInfo({
    this.enabled = false,
    this.loggedIn = false,
    this.bbsBound = false,
    this.credValid = false,
    this.bbsUid,
    this.bbsUsername = '',
  });

  final bool enabled;
  final bool loggedIn;
  final bool bbsBound;
  final bool credValid;
  final int? bbsUid;
  final String bbsUsername;

  factory ThreadInteractInfo.fromJson(Map<String, dynamic> json) {
    return ThreadInteractInfo(
      enabled: jsonBool(json['enabled']),
      loggedIn: jsonBool(json['logged_in']),
      bbsBound: jsonBool(json['bbs_bound']),
      credValid: jsonBool(json['cred_valid']),
      bbsUid: jsonInt(json['bbs_uid']),
      bbsUsername: jsonStringOr(json['bbs_username']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'enabled': enabled,
        'logged_in': loggedIn,
        'bbs_bound': bbsBound,
        'cred_valid': credValid,
        'bbs_uid': bbsUid,
        'bbs_username': bbsUsername,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadInteractInfo &&
            other.enabled == enabled &&
            other.loggedIn == loggedIn &&
            other.bbsBound == bbsBound &&
            other.credValid == credValid &&
            other.bbsUid == bbsUid &&
            other.bbsUsername == bbsUsername);
  }

  @override
  int get hashCode => Object.hash(
        enabled,
        loggedIn,
        bbsBound,
        credValid,
        bbsUid,
        bbsUsername,
      );
}

/// Response from `GET /api/bbs/thread/<tid>/reactions`.
@immutable
class ThreadReactionsResponse {
  const ThreadReactionsResponse({
    required this.threadId,
    required this.page,
    this.refreshed = false,
    this.counts = const <String, ReactionCounts>{},
    this.userReactions = const <String, String>{},
    this.interact = const ThreadInteractInfo(),
  });

  final int threadId;
  final int page;
  final bool refreshed;
  final Map<String, ReactionCounts> counts;
  final Map<String, String> userReactions;
  final ThreadInteractInfo interact;

  factory ThreadReactionsResponse.fromJson(Map<String, dynamic> json) {
    final countsMap = <String, ReactionCounts>{};
    final rawCounts = jsonMap(json['counts']);
    if (rawCounts != null) {
      for (final entry in rawCounts.entries) {
        final pair = jsonMap(entry.value);
        if (pair != null) {
          countsMap[entry.key] = ReactionCounts.fromJson(pair);
        }
      }
    }
    final userRx = <String, String>{};
    final rawUserRx = jsonMap(json['user_reactions']);
    if (rawUserRx != null) {
      for (final entry in rawUserRx.entries) {
        final val = jsonString(entry.value);
        if (val != null && val.isNotEmpty) {
          userRx[entry.key] = val;
        }
      }
    }
    final interactMap = jsonMap(json['interact']);
    return ThreadReactionsResponse(
      threadId: jsonIntOr(json['thread_id'], 0),
      page: jsonIntOr(json['page'], 1),
      refreshed: jsonBool(json['refreshed']),
      counts: countsMap,
      userReactions: userRx,
      interact: interactMap != null
          ? ThreadInteractInfo.fromJson(interactMap)
          : const ThreadInteractInfo(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        'page': page,
        'refreshed': refreshed,
        'counts': counts.map((k, v) => MapEntry(k, v.toJson())),
        'user_reactions': userReactions,
        'interact': interact.toJson(),
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadReactionsResponse &&
            other.threadId == threadId &&
            other.page == page &&
            other.refreshed == refreshed &&
            _mapEq.equals(other.counts, counts) &&
            _mapEq.equals(other.userReactions, userReactions) &&
            other.interact == interact);
  }

  @override
  int get hashCode => Object.hash(
        threadId,
        page,
        refreshed,
        _mapEq.hash(counts),
        _mapEq.hash(userReactions),
        interact,
      );
}

/// Optional thread poll option.
@immutable
class PollOptionItem {
  const PollOptionItem({
    required this.id,
    required this.label,
    this.votes = 0,
    this.percent,
  });

  final int id;
  final String label;
  final int votes;
  final double? percent;

  factory PollOptionItem.fromJson(Map<String, dynamic> json) {
    return PollOptionItem(
      id: jsonIntOr(json['id'] ?? json['option_id'], 0),
      label: jsonStringOr(json['label'] ?? json['text'] ?? json['option']),
      votes: jsonIntOr(json['votes'] ?? json['count'], 0),
      percent: jsonDouble(json['percent']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        'votes': votes,
        if (percent != null) 'percent': percent,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PollOptionItem &&
          other.id == id &&
          other.label == label &&
          other.votes == votes &&
          other.percent == percent);

  @override
  int get hashCode => Object.hash(id, label, votes, percent);
}

/// Optional thread poll block attached to [ThreadMeta].
@immutable
class PollInfo {
  const PollInfo({
    this.multiple = false,
    this.maxChoices = 1,
    this.totalVoters = 0,
    this.expired = false,
    this.options = const <PollOptionItem>[],
  });

  final bool multiple;
  final int maxChoices;
  final int totalVoters;
  final bool expired;
  final List<PollOptionItem> options;

  factory PollInfo.fromJson(Map<String, dynamic> json) {
    return PollInfo(
      multiple: jsonBool(json['multiple']),
      maxChoices: jsonIntOr(json['max_choices'], 1),
      totalVoters: jsonIntOr(json['total_voters'] ?? json['voters'], 0),
      expired: jsonBool(json['expired']),
      options: jsonList(json['options'])
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(PollOptionItem.fromJson)
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'multiple': multiple,
        'max_choices': maxChoices,
        'total_voters': totalVoters,
        'expired': expired,
        'options': options.map((o) => o.toJson()).toList(growable: false),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PollInfo &&
          other.multiple == multiple &&
          other.maxChoices == maxChoices &&
          other.totalVoters == totalVoters &&
          other.expired == expired &&
          _listEq.equals(other.options, options));

  @override
  int get hashCode => Object.hash(
        multiple,
        maxChoices,
        totalVoters,
        expired,
        _listEq.hash(options),
      );
}

/// Thread-level metadata returned inside `GET /api/threads/<tid>?rich=1`.
@immutable
class ThreadMeta {
  const ThreadMeta({
    required this.threadId,
    this.opPostId,
    required this.forumId,
    required this.forumName,
    this.forumPath,
    required this.subject,
    required this.author,
    this.authorId,
    this.avatarUrl,
    this.createdAt,
    this.latestPostAt,
    this.replyCount = 0,
    this.supportCount = 0,
    this.opposeCount = 0,
    this.allowAnonymous = false,
    this.bookmarked = false,
    this.readProgress,
    this.poll,
  });

  final int threadId;
  final String? opPostId;
  final int forumId;
  final String forumName;
  final String? forumPath;
  final String subject;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final int? createdAt;
  final int? latestPostAt;
  final int replyCount;
  final int supportCount;
  final int opposeCount;
  final bool allowAnonymous;
  final bool bookmarked;
  final ReadProgressInfo? readProgress;
  final PollInfo? poll;

  factory ThreadMeta.fromJson(Map<String, dynamic> json) {
    final rp = jsonMap(json['read_progress']);
    final pollMap = jsonMap(json['poll']);
    return ThreadMeta(
      threadId: jsonIntOr(json['thread_id'], 0),
      opPostId: jsonString(json['op_post_id']),
      forumId: jsonIntOr(json['forum_id'], 0),
      forumName: jsonStringOr(json['forum_name']),
      forumPath: jsonString(json['forum_path']),
      subject: jsonStringOr(json['subject']),
      author: jsonStringOr(json['author']),
      authorId: jsonInt(json['author_id']),
      avatarUrl: jsonString(json['avatar_url']),
      createdAt: jsonInt(json['created_at']),
      latestPostAt: jsonInt(json['latest_post_at']),
      replyCount: jsonIntOr(json['reply_count'], 0),
      supportCount: jsonIntOr(json['support_count'], 0),
      opposeCount: jsonIntOr(json['oppose_count'], 0),
      allowAnonymous: jsonBool(
        json['allow_anonymous'],
        fallback: jsonIntOr(json['forum_id'], 0) == 371,
      ),
      bookmarked: jsonBool(json['bookmarked']),
      readProgress: rp != null ? ReadProgressInfo.fromJson(rp) : null,
      poll: pollMap != null ? PollInfo.fromJson(pollMap) : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread_id': threadId,
        if (opPostId != null) 'op_post_id': opPostId,
        'forum_id': forumId,
        'forum_name': forumName,
        if (forumPath != null) 'forum_path': forumPath,
        'subject': subject,
        'author': author,
        'author_id': authorId,
        'avatar_url': avatarUrl,
        'created_at': createdAt,
        'latest_post_at': latestPostAt,
        'reply_count': replyCount,
        'support_count': supportCount,
        'oppose_count': opposeCount,
        'allow_anonymous': allowAnonymous,
        'bookmarked': bookmarked,
        'read_progress': readProgress?.toJson(),
        if (poll != null) 'poll': poll!.toJson(),
      };

  ThreadMeta copyWith({
    int? threadId,
    String? opPostId,
    int? forumId,
    String? forumName,
    String? forumPath,
    String? subject,
    String? author,
    int? authorId,
    String? avatarUrl,
    int? createdAt,
    int? latestPostAt,
    int? replyCount,
    int? supportCount,
    int? opposeCount,
    bool? allowAnonymous,
    bool? bookmarked,
    ReadProgressInfo? readProgress,
    PollInfo? poll,
  }) {
    return ThreadMeta(
      threadId: threadId ?? this.threadId,
      opPostId: opPostId ?? this.opPostId,
      forumId: forumId ?? this.forumId,
      forumName: forumName ?? this.forumName,
      forumPath: forumPath ?? this.forumPath,
      subject: subject ?? this.subject,
      author: author ?? this.author,
      authorId: authorId ?? this.authorId,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      createdAt: createdAt ?? this.createdAt,
      latestPostAt: latestPostAt ?? this.latestPostAt,
      replyCount: replyCount ?? this.replyCount,
      supportCount: supportCount ?? this.supportCount,
      opposeCount: opposeCount ?? this.opposeCount,
      allowAnonymous: allowAnonymous ?? this.allowAnonymous,
      bookmarked: bookmarked ?? this.bookmarked,
      readProgress: readProgress ?? this.readProgress,
      poll: poll ?? this.poll,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadMeta &&
            other.threadId == threadId &&
            other.opPostId == opPostId &&
            other.forumId == forumId &&
            other.forumName == forumName &&
            other.forumPath == forumPath &&
            other.subject == subject &&
            other.author == author &&
            other.authorId == authorId &&
            other.avatarUrl == avatarUrl &&
            other.createdAt == createdAt &&
            other.latestPostAt == latestPostAt &&
            other.replyCount == replyCount &&
            other.supportCount == supportCount &&
            other.opposeCount == opposeCount &&
            other.allowAnonymous == allowAnonymous &&
            other.bookmarked == bookmarked &&
            other.readProgress == readProgress &&
            other.poll == poll);
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        threadId,
        opPostId,
        forumId,
        forumName,
        forumPath,
        subject,
        author,
        authorId,
        avatarUrl,
        createdAt,
        latestPostAt,
        replyCount,
        supportCount,
        opposeCount,
        allowAnonymous,
        bookmarked,
        readProgress,
        poll,
      ]);
}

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

  int? get numericPostId => int.tryParse(sourcePostId);

  factory PostItem.fromJson(Map<String, dynamic> json) {
    final replyToMap = jsonMap(json['reply_to']);
    final spid = jsonStringOr(
      json['source_post_id'] ?? json['post_id'] ?? json['pid'],
    );
    final seq = jsonIntOr(json['sequence_no'] ?? json['position'], 0);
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
            other.isLiveRealtime == isLiveRealtime);
  }

  @override
  int get hashCode => Object.hash(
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
  });

  final ThreadMeta thread;
  final int page;
  final int pageSize;
  final int totalPosts;
  final int totalPages;
  final List<PostItem> posts;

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
    return ThreadDetailResponse(
      thread: ThreadMeta.fromJson(threadMap),
      page: page,
      pageSize: pageSize,
      totalPosts: totalPosts,
      totalPages: totalPages,
      posts: posts,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'thread': thread.toJson(),
        'page': page,
        'page_size': pageSize,
        'total_posts': totalPosts,
        'total_pages': totalPages,
        'posts': posts.map((p) => p.toJson()).toList(growable: false),
      };

  ThreadDetailResponse copyWith({
    ThreadMeta? thread,
    int? page,
    int? pageSize,
    int? totalPosts,
    int? totalPages,
    List<PostItem>? posts,
  }) {
    return ThreadDetailResponse(
      thread: thread ?? this.thread,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      totalPosts: totalPosts ?? this.totalPosts,
      totalPages: totalPages ?? this.totalPages,
      posts: posts ?? this.posts,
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
            _listEq.equals(other.posts, posts));
  }

  @override
  int get hashCode => Object.hash(
        thread,
        page,
        pageSize,
        totalPosts,
        totalPages,
        _listEq.hash(posts),
      );
}

/// Authoritative status code returned by Qingshuihepan `POST /_/post/review`.
enum ReviewStatus {
  added(0, 'added'),
  cancelled(1, 'cancelled'),
  updated(2, 'updated'),
  locked(3, 'locked');

  const ReviewStatus(this.code, this.wireName);

  final int code;
  final String wireName;

  static ReviewStatus? fromCode(int? code) {
    for (final s in ReviewStatus.values) {
      if (s.code == code) return s;
    }
    return null;
  }

  static ReviewStatus? fromWireName(String? name) {
    for (final s in ReviewStatus.values) {
      if (s.wireName == name) return s;
    }
    return null;
  }
}

/// Outcome of a direct `POST https://bbs.uestc.edu.cn/_/post/review` request.
@immutable
class ReviewOutcome {
  const ReviewOutcome({
    required this.ok,
    required this.threadId,
    required this.postId,
    required this.support,
    required this.status,
    this.upstreamCode = 0,
    this.errorMessage,
  });

  final bool ok;
  final int threadId;
  final int postId;
  final bool support;
  final ReviewStatus status;
  final int? upstreamCode;
  final String? errorMessage;

  /// Canonical user reaction string (`'support'`, `'against'`, or `null`)
  /// implied by this authoritative review status.
  ///
  /// For [ReviewStatus.locked], callers must preserve the previously known
  /// reaction (if any) and MUST NOT fabricate a new reaction.
  String? resolveReaction({String? previousReaction}) {
    switch (status) {
      case ReviewStatus.added:
      case ReviewStatus.updated:
        return support ? 'support' : 'against';
      case ReviewStatus.cancelled:
        return null;
      case ReviewStatus.locked:
        return (previousReaction == 'support' || previousReaction == 'against')
            ? previousReaction
            : null;
    }
  }

  factory ReviewOutcome.fromJson(Map<String, dynamic> json) {
    final statusRaw = json['status'];
    final status = (statusRaw is int
            ? ReviewStatus.fromCode(statusRaw)
            : ReviewStatus.fromWireName(jsonString(statusRaw))) ??
        ReviewStatus.added;
    return ReviewOutcome(
      ok: jsonBool(json['ok'], fallback: true),
      threadId: jsonIntOr(json['thread_id'], 0),
      postId: jsonIntOr(json['post_id'], 0),
      support: jsonBool(json['support']),
      status: status,
      upstreamCode: jsonInt(json['upstream_code']),
      errorMessage: jsonString(json['error_message']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'thread_id': threadId,
        'post_id': postId,
        'support': support,
        'status': status.wireName,
        'upstream_code': upstreamCode,
        if (errorMessage != null) 'error_message': errorMessage,
      };

  ReviewOutcome copyWith({
    bool? ok,
    int? threadId,
    int? postId,
    bool? support,
    ReviewStatus? status,
    int? upstreamCode,
    String? errorMessage,
  }) {
    return ReviewOutcome(
      ok: ok ?? this.ok,
      threadId: threadId ?? this.threadId,
      postId: postId ?? this.postId,
      support: support ?? this.support,
      status: status ?? this.status,
      upstreamCode: upstreamCode ?? this.upstreamCode,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReviewOutcome &&
            other.ok == ok &&
            other.threadId == threadId &&
            other.postId == postId &&
            other.support == support &&
            other.status == status &&
            other.upstreamCode == upstreamCode &&
            other.errorMessage == errorMessage);
  }

  @override
  int get hashCode => Object.hash(
        ok,
        threadId,
        postId,
        support,
        status,
        upstreamCode,
        errorMessage,
      );
}

/// Outcome of a direct `POST https://bbs.uestc.edu.cn/_/thread/reply` request.
@immutable
class ReplySubmitResult {
  const ReplySubmitResult({
    required this.ok,
    required this.threadId,
    this.postId,
    this.position,
    this.upstreamCode = 0,
    this.errorMessage,
  });

  final bool ok;
  final int threadId;
  final int? postId;
  final int? position;
  final int? upstreamCode;
  final String? errorMessage;

  factory ReplySubmitResult.fromJson(Map<String, dynamic> json) {
    return ReplySubmitResult(
      ok: jsonBool(json['ok'], fallback: true),
      threadId: jsonIntOr(json['thread_id'], 0),
      postId: jsonInt(json['post_id'] ?? json['pid']),
      position: jsonInt(json['position']),
      upstreamCode: jsonInt(json['upstream_code']),
      errorMessage: jsonString(json['error_message']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        'thread_id': threadId,
        'post_id': postId,
        'position': position,
        'upstream_code': upstreamCode,
        if (errorMessage != null) 'error_message': errorMessage,
      };

  ReplySubmitResult copyWith({
    bool? ok,
    int? threadId,
    int? postId,
    int? position,
    int? upstreamCode,
    String? errorMessage,
  }) {
    return ReplySubmitResult(
      ok: ok ?? this.ok,
      threadId: threadId ?? this.threadId,
      postId: postId ?? this.postId,
      position: position ?? this.position,
      upstreamCode: upstreamCode ?? this.upstreamCode,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReplySubmitResult &&
            other.ok == ok &&
            other.threadId == threadId &&
            other.postId == postId &&
            other.position == position &&
            other.upstreamCode == upstreamCode &&
            other.errorMessage == errorMessage);
  }

  @override
  int get hashCode => Object.hash(
        ok,
        threadId,
        postId,
        position,
        upstreamCode,
        errorMessage,
      );
}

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
