import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../feed_models.dart';
import '../json_helpers.dart';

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
    this.hasVotes = true,
    this.percent,
  });

  final int id;
  final String label;
  final int votes;
  final bool hasVotes;
  final double? percent;

  factory PollOptionItem.fromJson(Map<String, dynamic> json) {
    final rawVotes = json['votes'] ?? json['count'];
    final parsedVotes = jsonInt(rawVotes);
    return PollOptionItem(
      id: jsonIntOr(json['id'] ?? json['option_id'], 0),
      label: jsonStringOr(json['label'] ?? json['text'] ?? json['option']),
      votes: parsedVotes ?? 0,
      hasVotes: parsedVotes != null,
      percent: jsonDouble(json['percent']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'label': label,
        if (hasVotes) 'votes': votes,
        if (percent != null) 'percent': percent,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PollOptionItem &&
          other.id == id &&
          other.label == label &&
          other.votes == votes &&
          other.hasVotes == hasVotes &&
          other.percent == percent);

  @override
  int get hashCode => Object.hash(id, label, votes, hasVotes, percent);
}

/// Optional thread poll block attached to [ThreadMeta].
@immutable
class PollInfo {
  const PollInfo({
    this.multiple = false,
    this.maxChoices = 1,
    this.totalVoters = 0,
    this.expired = false,
    this.expiration,
    this.hasVotes = true,
    this.options = const <PollOptionItem>[],
  });

  final bool multiple;
  final int maxChoices;
  final int totalVoters;
  final bool expired;
  final int? expiration;
  final bool hasVotes;
  final List<PollOptionItem> options;

  factory PollInfo.fromJson(Map<String, dynamic> json) {
    final parsedOptions = jsonList(json['options'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(PollOptionItem.fromJson)
        .toList(growable: false);
    final expiration = jsonInt(json['expiration']);
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final computedExpired = json['expired'] != null
        ? jsonBool(json['expired'])
        : (expiration != null && expiration > 0 && expiration <= nowSec);
    final hasVotes = json['has_votes'] != null
        ? jsonBool(json['has_votes'])
        : parsedOptions.any((o) => o.hasVotes);
    return PollInfo(
      multiple: jsonBool(json['multiple']),
      maxChoices: jsonIntOr(json['max_choices'], 1),
      totalVoters: jsonIntOr(
        json['voter_count'] ?? json['total_voters'] ?? json['voters'],
        0,
      ),
      expired: computedExpired,
      expiration: expiration,
      hasVotes: hasVotes,
      options: parsedOptions,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'multiple': multiple,
        'max_choices': maxChoices,
        'total_voters': totalVoters,
        'voter_count': totalVoters,
        'expired': expired,
        if (expiration != null) 'expiration': expiration,
        'has_votes': hasVotes,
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
          other.expiration == expiration &&
          other.hasVotes == hasVotes &&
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
