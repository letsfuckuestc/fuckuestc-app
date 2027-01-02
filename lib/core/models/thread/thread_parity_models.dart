import 'package:meta/meta.dart';

import '../json_helpers.dart';

/// Sort order options for thread replies (combinable with all floor filters).
enum ThreadSortOrder {
  asc('asc', '正序'),
  hot('hot', '热门'),
  desc('desc', '倒序');

  const ThreadSortOrder(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static ThreadSortOrder fromWire(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final v in ThreadSortOrder.values) {
      if (v.wireValue == norm) return v;
    }
    return ThreadSortOrder.asc;
  }
}

/// Combinable filter & sort configuration for a thread view, locate API, and
/// Markdown export API.
@immutable
class ThreadFilterState {
  const ThreadFilterState({
    this.order = ThreadSortOrder.asc,
    this.onlyOp = false,
    this.authorId,
    this.authorName,
    this.hasImages = false,
    this.summary = false,
  });

  final ThreadSortOrder order;
  final bool onlyOp;
  final int? authorId;
  final String? authorName;
  final bool hasImages;
  final bool summary;

  bool get hasActiveFilters =>
      onlyOp || authorId != null || hasImages || summary;

  bool get isDefault => order == ThreadSortOrder.asc && !hasActiveFilters;

  /// Builds query parameters shared across `/api/threads/<tid>`,
  /// `/api/thread/<tid>/locate`, and `/api/threads/<tid>/export`.
  Map<String, dynamic> toQueryParameters({int? page, int? pageSize}) {
    final params = <String, dynamic>{
      if (page != null && page > 0) 'page': page,
      if (pageSize != null && pageSize > 0) 'page_size': pageSize.clamp(1, 50),
      'order': order.wireValue,
      if (onlyOp && authorId == null) 'only_op': 1,
      if (authorId != null && authorId! > 0) 'author_id': authorId,
      if (hasImages) 'has_images': 1,
      if (summary) 'summary': 1,
    };
    return params;
  }

  ThreadFilterState copyWith({
    ThreadSortOrder? order,
    bool? onlyOp,
    int? authorId,
    String? authorName,
    bool clearAuthorFilter = false,
    bool? hasImages,
    bool? summary,
  }) {
    final nextAuthorId = clearAuthorFilter ? null : (authorId ?? this.authorId);
    final nextAuthorName =
        clearAuthorFilter ? null : (authorName ?? this.authorName);
    return ThreadFilterState(
      order: order ?? this.order,
      onlyOp: onlyOp ?? this.onlyOp,
      authorId: nextAuthorId,
      authorName: nextAuthorName,
      hasImages: hasImages ?? this.hasImages,
      summary: summary ?? this.summary,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ThreadFilterState &&
            other.order == order &&
            other.onlyOp == onlyOp &&
            other.authorId == authorId &&
            other.authorName == authorName &&
            other.hasImages == hasImages &&
            other.summary == summary);
  }

  @override
  int get hashCode =>
      Object.hash(order, onlyOp, authorId, authorName, hasImages, summary);
}

/// Response from B3 `GET /api/thread/<tid>/locate`.
@immutable
class ThreadLocateResult {
  const ThreadLocateResult({
    this.ok = true,
    this.threadId,
    required this.page,
    this.pageSize,
    this.floor,
    this.sourcePostId,
    this.fellBack = false,
  });

  final bool ok;
  final int? threadId;
  final int page;
  final int? pageSize;
  final int? floor;
  final String? sourcePostId;
  /// True when the target post was excluded by the active filter/order and the
  /// server resolved its page against the unfiltered ascending view instead.
  final bool fellBack;

  bool get found => ok && page > 0;

  factory ThreadLocateResult.fromJson(Map<String, dynamic> json) {
    final page = jsonIntOr(json['page'], 1);
    final spid = jsonString(json['source_post_id'] ?? json['pid']);
    return ThreadLocateResult(
      ok: jsonBool(json['ok'], fallback: page > 0),
      threadId: jsonInt(json['thread_id']),
      page: page > 0 ? page : 1,
      pageSize: jsonInt(json['page_size'] ?? json['per_page']),
      floor: jsonInt(json['floor'] ?? json['sequence_no']),
      sourcePostId:
          (spid != null && spid.trim().isNotEmpty) ? spid.trim() : null,
      fellBack: jsonBool(json['fell_back']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'ok': ok,
        if (threadId != null) 'thread_id': threadId,
        'page': page,
        if (pageSize != null) 'page_size': pageSize,
        if (floor != null) 'floor': floor,
        if (sourcePostId != null) 'source_post_id': sourcePostId,
        'fell_back': fellBack,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ThreadLocateResult &&
          other.ok == ok &&
          other.threadId == threadId &&
          other.page == page &&
          other.pageSize == pageSize &&
          other.floor == floor &&
          other.sourcePostId == sourcePostId &&
          other.fellBack == fellBack);

  @override
  int get hashCode =>
      Object.hash(ok, threadId, page, pageSize, floor, sourcePostId, fellBack);
}

/// Single revision entry returned by `GET /api/thread/<tid>/revisions`.
@immutable
class PostRevisionItem {
  const PostRevisionItem({
    this.revisionId,
    required this.key,
    this.author = '',
    this.supersededAt,
    this.supersededAtDisplay = '',
    this.changeKind = 'updated',
    this.changeKindLabel = '历史版本',
    this.optionLabel = '',
    this.metaText = '',
    this.bodyText = '',
    this.diffText = '',
    this.isCurrent = false,
  });

  final int? revisionId;
  final String key;
  final String author;
  final int? supersededAt;
  final String supersededAtDisplay;
  final String changeKind;
  final String changeKindLabel;
  final String optionLabel;
  final String metaText;
  final String bodyText;
  final String diffText;
  final bool isCurrent;

  static String _stripHtml(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|li|tr|blockquote)>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  factory PostRevisionItem.fromJson(Map<String, dynamic> json) {
    final rid = jsonInt(json['revision_id']);
    final rawContent = jsonString(json['content']) ??
        jsonString(json['body_text']) ??
        _stripHtml(jsonStringOr(json['body_html']));
    final rawDiff = jsonString(json['diff_text']) ??
        _stripHtml(jsonStringOr(json['diff_html']));
    return PostRevisionItem(
      revisionId: rid,
      key: jsonStringOr(json['key'], rid != null ? 'rev-$rid' : 'current'),
      author: jsonStringOr(json['author']),
      supersededAt: jsonInt(json['superseded_at']),
      supersededAtDisplay: jsonStringOr(json['superseded_at_display']),
      changeKind: jsonStringOr(json['change_kind'], 'updated'),
      changeKindLabel: jsonStringOr(json['change_kind_label'], '历史版本'),
      optionLabel: jsonStringOr(json['option_label']),
      metaText: jsonStringOr(json['meta_text']),
      bodyText: rawContent.trim(),
      diffText: rawDiff.trim(),
      isCurrent: jsonBool(json['is_current']) || jsonString(json['key']) == 'current',
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PostRevisionItem &&
            other.revisionId == revisionId &&
            other.key == key &&
            other.author == author &&
            other.supersededAt == supersededAt &&
            other.changeKind == changeKind &&
            other.bodyText == bodyText &&
            other.isCurrent == isCurrent);
  }

  @override
  int get hashCode => Object.hash(
        revisionId,
        key,
        author,
        supersededAt,
        changeKind,
        bodyText,
        isCurrent,
      );
}

/// Response from `GET /api/thread/<tid>/revisions`.
@immutable
class PostRevisionsResponse {
  const PostRevisionsResponse({
    required this.threadId,
    required this.sourcePostId,
    this.total = 0,
    this.hasMasked = false,
    this.hasMore = false,
    this.currentMetaText = '',
    this.revisions = const <PostRevisionItem>[],
    this.activeRevision,
  });

  final int threadId;
  final String sourcePostId;
  final int total;
  final bool hasMasked;
  final bool hasMore;
  final String currentMetaText;
  final List<PostRevisionItem> revisions;
  final PostRevisionItem? activeRevision;

  factory PostRevisionsResponse.fromJson(Map<String, dynamic> json) {
    final currentMap = jsonMap(json['current']);
    final activeMap = jsonMap(json['active_revision']);
    final revs = jsonList(json['revisions'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(PostRevisionItem.fromJson)
        .toList(growable: false);
    return PostRevisionsResponse(
      threadId: jsonIntOr(json['thread_id'], 0),
      sourcePostId: jsonStringOr(json['source_post_id']),
      total: jsonIntOr(json['total'], revs.length),
      hasMasked: jsonBool(json['has_masked']),
      hasMore: jsonBool(json['has_more']),
      currentMetaText: jsonStringOr(currentMap?['meta_text']),
      revisions: revs,
      activeRevision:
          activeMap != null ? PostRevisionItem.fromJson(activeMap) : null,
    );
  }
}

/// Emoji descriptor returned by B6 `GET /api/emojis` or built-in fallback.
@immutable
class EmojiItem {
  const EmojiItem({
    required this.key,
    required this.kind,
    required this.id,
    required this.code,
    this.label = '',
    this.url,
    this.group = '常用',
  });

  final String key;
  /// `'a'` (alu classic), `'s'` (smiley newbbs), or `'unicode'`.
  final String kind;
  final String id;
  /// Text inserted into the reply composer (e.g. `[a:1]`, `[s:3]`, `😂`).
  final String code;
  final String label;
  final String? url;
  final String group;

  bool get isUnicode => kind == 'unicode';

  factory EmojiItem.fromJson(Map<String, dynamic> json) {
    final rawKey = jsonStringOr(json['emoji_key'] ?? json['key']).trim();
    var kind = jsonStringOr(
      json['prefix'] ?? json['kind'] ?? json['type'],
    ).trim().toLowerCase();
    final rawToken = jsonString(json['token'] ?? json['bbcode'])?.trim();
    final rawCode = jsonString(json['code'])?.trim();
    var id = jsonStringOr(json['id'] ?? json['emoji_id']).trim();
    if (id.isEmpty && rawToken != null && rawToken.isNotEmpty && rawCode != null) {
      // Backend B6 contract: {prefix: "a", code: "12", token: "[a:12]"}.
      id = rawCode;
    }
    if ((kind.isEmpty || id.isEmpty) && rawKey.contains('-')) {
      final parts = rawKey.split('-');
      if (parts.length >= 2) {
        if (kind.isEmpty) kind = parts.first.toLowerCase();
        if (id.isEmpty) id = parts.sublist(1).join('-');
      }
    }
    final resolvedKind = kind.isEmpty ? 'a' : kind;
    String insertCode;
    if (rawToken != null && rawToken.isNotEmpty) {
      insertCode = rawToken;
    } else if (rawCode != null &&
        rawCode.isNotEmpty &&
        (resolvedKind == 'unicode' || rawCode.startsWith('['))) {
      insertCode = rawCode;
    } else {
      insertCode = resolvedKind == 'unicode' ? id : '[$resolvedKind:$id]';
    }
    final key = rawKey.isNotEmpty ? rawKey : '$resolvedKind-$id';
    return EmojiItem(
      key: key,
      kind: resolvedKind,
      id: id,
      code: insertCode,
      label: jsonStringOr(
        json['label'] ?? json['name'] ?? json['alt'],
        insertCode,
      ),
      url: jsonString(json['url'] ?? json['image_url']),
      group: jsonStringOr(
        json['category_label'] ?? json['group'] ?? json['category'],
        resolvedKind == 's' ? '新版表情' : '阿鲁经典',
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EmojiItem &&
          other.key == key &&
          other.kind == kind &&
          other.id == id &&
          other.code == code);

  @override
  int get hashCode => Object.hash(key, kind, id, code);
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
