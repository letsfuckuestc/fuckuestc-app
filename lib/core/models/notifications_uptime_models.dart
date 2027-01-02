import 'package:meta/meta.dart';

import 'json_helpers.dart';

/// Valid NewBBS notification categories supported in direct & cloud modes.
const List<String> kHepanNotificationPostKinds = <String>[
  'reply',
  'comment',
  'at',
  'rate',
  'post_other',
];

const List<String> kHepanNotificationSystemKinds = <String>[
  'friend',
  'space',
  'task',
  'report',
  'system',
  'admin',
  'app',
];

String hepanNotificationKindLabel(String kind) {
  return switch (kind.trim().toLowerCase()) {
    'all' => '全部',
    'reply' => '回复',
    'comment' => '点评',
    'at' => '提到我',
    'rate' => '评分',
    'post_other' => '其他互动',
    'thread_collect' => '淘专辑',
    'friend' => '好友',
    'space' => '空间',
    'task' => '任务',
    'report' => '举报',
    'system' => '系统提醒',
    'admin' => '公共消息',
    'app' => '应用提醒',
    'chat' => '站内信',
    _ => '通知',
  };
}

String hepanNotificationActionText(String kind, {String collectionName = ''}) {
  return switch (kind.trim().toLowerCase()) {
    'reply' => '回复了你的帖子',
    'comment' => '点评了你的帖子',
    'at' => '在帖子中提到了你',
    'rate' => '为你的帖子评分',
    'thread_collect' => collectionName.isNotEmpty
        ? '将你的主题收录至淘专辑「$collectionName」'
        : '将你的主题收录至淘专辑',
    _ => hepanNotificationKindLabel(kind),
  };
}

final RegExp _kHtmlTagRe = RegExp(r'<[^>]+>');
final RegExp _kWsRe = RegExp(r'\s+');
final RegExp _kHrefGotoPairRe = RegExp(
  r'/goto/(\d+)/(\d+)(?:[/?#"\x27]|$)',
  caseSensitive: false,
);
final RegExp _kHrefTidRe = RegExp(
  r'(?:(?:[?&]|&amp;)(?:p?tid)=|/thread/)(\d+)',
  caseSensitive: false,
);
final RegExp _kHrefPidRe = RegExp(
  r'(?:(?:[?&]|&amp;)pid=|/goto/(?!\d+/\d))(\d+)',
  caseSensitive: false,
);

({int threadId, int postId}) _reconcileNotificationIds({
  required String kind,
  required int threadId,
  required int postId,
  required String rawHtml,
}) {
  var tid = threadId;
  var pid = postId;
  if (rawHtml.isEmpty) {
    return (threadId: tid, postId: pid);
  }
  var htmlTid = 0;
  var htmlPid = 0;
  final gotoPair = _kHrefGotoPairRe.firstMatch(rawHtml);
  if (gotoPair != null) {
    htmlTid = int.tryParse(gotoPair.group(1) ?? '') ?? 0;
    htmlPid = int.tryParse(gotoPair.group(2) ?? '') ?? 0;
  }
  if (htmlTid <= 0) {
    htmlTid =
        int.tryParse(_kHrefTidRe.firstMatch(rawHtml)?.group(1) ?? '') ?? 0;
  }
  if (htmlPid <= 0) {
    htmlPid =
        int.tryParse(_kHrefPidRe.firstMatch(rawHtml)?.group(1) ?? '') ?? 0;
  }
  // Upstream NewBBS `kind="rate"` notifications swap `thread_id` and `post_id`
  // relative to `html_message`'s `findpost&pid=<P>&ptid=<T>` or `/goto/<T>/<P>`.
  if (htmlTid > 0 &&
      htmlPid > 0 &&
      ((tid == htmlPid && pid == htmlTid) ||
          (kind == 'rate' && tid != htmlTid))) {
    tid = htmlTid;
    pid = htmlPid;
  } else {
    if (tid <= 0 && htmlTid > 0) tid = htmlTid;
    if (pid <= 0 && htmlPid > 0) pid = htmlPid;
  }
  return (threadId: tid, postId: pid);
}

String stripUpstreamHtml(String raw, {int maxLen = 280}) {
  if (raw.isEmpty) return '';
  final s = raw
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(?:p|div|blockquote|li|tr)>', caseSensitive: false), '\n')
      .replaceAll(_kHtmlTagRe, '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  final lines = s
      .split('\n')
      .map((l) => l.replaceAll(_kWsRe, ' ').trim())
      .where((l) => l.isNotEmpty)
      .toList(growable: false);
  var cleaned = lines.join('\n').trim();
  if (cleaned.length > maxLen) {
    cleaned = '${cleaned.substring(0, maxLen - 1).trimRight()}…';
  }
  return cleaned;
}

@immutable
class HepanNotificationCounts {
  const HepanNotificationCounts({
    this.total = 0,
    this.posts = 0,
    this.system = 0,
    this.chat = 0,
    this.byKind = const <String, int>{},
  });

  final int total;
  final int posts;
  final int system;
  final int chat;
  final Map<String, int> byKind;

  /// Returns a copy with [kind] decremented by 1 (clamped at 0) so tab badges
  /// and shell badges stay synchronized immediately after opening an item.
  HepanNotificationCounts decrementKind(String kind) {
    final k = kind.trim().toLowerCase();
    final nextByKind = Map<String, int>.from(byKind);
    var nextPosts = posts;
    var nextSystem = system;
    var nextChat = chat;
    if (k == 'chat') {
      if ((nextByKind['chat'] ?? 0) > 0) nextByKind['chat'] = nextByKind['chat']! - 1;
      if (nextChat > 0) nextChat -= 1;
    } else if (kHepanNotificationSystemKinds.contains(k)) {
      if ((nextByKind[k] ?? 0) > 0) nextByKind[k] = nextByKind[k]! - 1;
      if (nextSystem > 0) nextSystem -= 1;
    } else if (k == 'thread_collect') {
      if ((nextByKind['post_other'] ?? 0) > 0) {
        nextByKind['post_other'] = nextByKind['post_other']! - 1;
        if (nextPosts > 0) nextPosts -= 1;
      } else if ((nextByKind['system'] ?? 0) > 0) {
        nextByKind['system'] = nextByKind['system']! - 1;
        if (nextSystem > 0) nextSystem -= 1;
      } else if (nextPosts > 0) {
        nextPosts -= 1;
      } else if (nextSystem > 0) {
        nextSystem -= 1;
      }
    } else {
      if ((nextByKind[k] ?? 0) > 0) nextByKind[k] = nextByKind[k]! - 1;
      if (nextPosts > 0) nextPosts -= 1;
    }
    final nextTotal = total > 0 ? total - 1 : 0;
    return HepanNotificationCounts(
      total: nextTotal,
      posts: nextPosts,
      system: nextSystem,
      chat: nextChat,
      byKind: Map<String, int>.unmodifiable(nextByKind),
    );
  }

  factory HepanNotificationCounts.fromServerJson(Map<String, dynamic>? json) {
    if (json == null) return const HepanNotificationCounts();
    final rawByKind = jsonMap(json['by_kind']) ?? const <String, dynamic>{};
    final byKind = <String, int>{};
    for (final entry in rawByKind.entries) {
      byKind[entry.key] = jsonIntOr(entry.value, 0);
    }
    return HepanNotificationCounts(
      total: jsonIntOr(json['total'], 0),
      posts: jsonIntOr(json['posts'], 0),
      system: jsonIntOr(json['system'], 0),
      chat: jsonIntOr(json['chat'], 0),
      byKind: Map<String, int>.unmodifiable(byKind),
    );
  }

  factory HepanNotificationCounts.fromUpstreamNewMessages(
    Map<String, dynamic>? raw,
  ) {
    if (raw == null) return const HepanNotificationCounts();
    final chat = jsonIntOr(raw['chat'], 0).clamp(0, 99999);
    final rawPosts = jsonMap(raw['posts']) ?? const <String, dynamic>{};
    final rawSys = jsonMap(raw['system']) ?? const <String, dynamic>{};
    final byKind = <String, int>{};
    var postsTotal = 0;
    for (final k in kHepanNotificationPostKinds) {
      var v = jsonIntOr(rawPosts[k], 0).clamp(0, 99999);
      if (k == 'post_other') {
        final otherV = jsonIntOr(rawPosts['other'], 0).clamp(0, 99999);
        if (otherV > v) v = otherV;
      }
      byKind[k] = v;
      postsTotal += v;
    }
    var sysTotal = 0;
    for (final k in kHepanNotificationSystemKinds) {
      final v = jsonIntOr(rawSys[k], 0).clamp(0, 99999);
      byKind[k] = v;
      sysTotal += v;
    }
    byKind['chat'] = chat;
    return HepanNotificationCounts(
      total: postsTotal + sysTotal + chat,
      posts: postsTotal,
      system: sysTotal,
      chat: chat,
      byKind: Map<String, int>.unmodifiable(byKind),
    );
  }
}

@immutable
class HepanNotificationItem {
  const HepanNotificationItem({
    required this.id,
    required this.kind,
    required this.kindLabel,
    required this.actionText,
    required this.unread,
    required this.author,
    required this.authorId,
    required this.dateline,
    required this.threadId,
    required this.postId,
    required this.subject,
    required this.summary,
    this.sequenceNo,
    this.archived = false,
    this.localUrl = '',
    this.sourceUrl = '',
  });

  final int id;
  final String kind;
  final String kindLabel;
  final String actionText;
  final bool unread;
  final String author;
  final int authorId;
  final int dateline;
  final int threadId;
  final int postId;
  final String subject;
  final String summary;
  final int? sequenceNo;
  final bool archived;
  final String localUrl;
  final String sourceUrl;

  /// Builds the in-app GoRouter destination for this notification:
  /// - `/thread/:tid` (preserving optional `page`, `floor`, `pid`) when
  ///   [threadId] > 0
  /// - `/goto/:postId` when only [postId] > 0 (e.g. pid-only reminders)
  /// - `null` when neither ID is available
  String? get inAppRoute {
    if (threadId > 0) {
      final params = <String, String>{};
      final localUri = Uri.tryParse(localUrl);
      final pageStr = localUri?.queryParameters['page'];
      if (pageStr != null && int.tryParse(pageStr) != null) {
        params['page'] = pageStr;
      }
      if (sequenceNo != null && sequenceNo! > 0) {
        params['floor'] = '$sequenceNo';
      }
      if (postId > 0) {
        params['pid'] = '$postId';
      }
      return Uri(
        path: '/thread/$threadId',
        queryParameters: params.isEmpty ? null : params,
      ).toString();
    }
    if (postId > 0) {
      return '/goto/$postId';
    }
    return null;
  }

  HepanNotificationItem copyWith({bool? unread}) => HepanNotificationItem(
        id: id,
        kind: kind,
        kindLabel: kindLabel,
        actionText: actionText,
        unread: unread ?? this.unread,
        author: author,
        authorId: authorId,
        dateline: dateline,
        threadId: threadId,
        postId: postId,
        subject: subject,
        summary: summary,
        sequenceNo: sequenceNo,
        archived: archived,
        localUrl: localUrl,
        sourceUrl: sourceUrl,
      );

  factory HepanNotificationItem.fromServerJson(Map<String, dynamic> json) {
    final kind = jsonStringOr(json['kind'], 'system').toLowerCase();
    final rawTid = jsonIntOr(json['thread_id'], 0);
    final rawPid = jsonIntOr(json['post_id'], 0);
    final rawHtml = jsonStringOr(json['html_message'] ?? json['htmlMessage']);
    final fixed = _reconcileNotificationIds(
      kind: kind,
      threadId: rawTid,
      postId: rawPid,
      rawHtml: rawHtml,
    );
    final tid = fixed.threadId;
    final pid = fixed.postId;
    final idsRepaired = tid != rawTid || pid != rawPid;
    var localUrl = jsonStringOr(json['local_url']);
    if (idsRepaired && tid > 0) {
      localUrl = pid > 0 ? '/thread/$tid?pid=$pid' : '/thread/$tid';
    } else if (localUrl.isEmpty && tid <= 0 && pid > 0) {
      localUrl = '/goto/$pid';
    }
    return HepanNotificationItem(
      id: jsonIntOr(json['id'], 0),
      kind: kind,
      kindLabel: jsonStringOr(
        json['kind_label'],
        hepanNotificationKindLabel(kind),
      ),
      actionText: jsonStringOr(
        json['action_text'],
        hepanNotificationActionText(kind),
      ),
      unread: jsonBool(json['unread']),
      author: jsonStringOr(json['author']),
      authorId: jsonIntOr(json['author_id'], 0),
      dateline: jsonIntOr(json['dateline'], 0),
      threadId: tid,
      postId: pid,
      subject: jsonStringOr(json['subject']),
      summary: jsonStringOr(json['summary']),
      sequenceNo: jsonInt(json['sequence_no']),
      archived: jsonBool(json['archived']),
      localUrl: localUrl,
      sourceUrl: jsonStringOr(json['source_url']),
    );
  }

  factory HepanNotificationItem.fromUpstreamJson(
    Map<String, dynamic> json, {
    String fallbackKind = 'system',
    String sourceOrigin = 'https://bbs.uestc.edu.cn',
  }) {
    final kind = jsonStringOr(json['kind'], fallbackKind).trim().toLowerCase();
    final rawHtml = jsonStringOr(json['html_message'] ?? json['htmlMessage']);
    final fixed = _reconcileNotificationIds(
      kind: kind,
      threadId: jsonIntOr(json['thread_id'], 0),
      postId: jsonIntOr(json['post_id'], 0),
      rawHtml: rawHtml,
    );
    final tid = fixed.threadId;
    final pid = fixed.postId;
    final summary = stripUpstreamHtml(jsonStringOr(json['summary']));
    final plainHtml = stripUpstreamHtml(rawHtml);
    final base = sourceOrigin.replaceAll(RegExp(r'/+$'), '');
    final localUrl = tid > 0
        ? (pid > 0 ? '/thread/$tid?pid=$pid' : '/thread/$tid')
        : (pid > 0 ? '/goto/$pid' : '');
    final sourceUrl = pid > 0
        ? '$base/goto/$pid'
        : (tid > 0 ? '$base/thread/$tid' : '$base/messages/posts');
    final colName = jsonStringOr(json['collection_name']);
    return HepanNotificationItem(
      id: jsonIntOr(json['id'], 0),
      kind: kind,
      kindLabel: hepanNotificationKindLabel(kind),
      actionText: hepanNotificationActionText(kind, collectionName: colName),
      unread: jsonBool(json['unread']),
      author: jsonStringOr(json['author']),
      authorId: jsonIntOr(json['author_id'], 0),
      dateline: jsonIntOr(json['dateline'], 0),
      threadId: tid,
      postId: pid,
      subject: jsonStringOr(json['subject']),
      summary: summary.isNotEmpty ? summary : plainHtml,
      archived: tid > 0,
      localUrl: localUrl,
      sourceUrl: sourceUrl,
    );
  }
}

@immutable
class HepanChatPreview {
  const HepanChatPreview({
    required this.conversationId,
    required this.type,
    required this.toUid,
    required this.toUsername,
    required this.subject,
    required this.lastAuthor,
    required this.lastSummary,
    required this.lastDateline,
    required this.unread,
    required this.sourceUrl,
  });

  final int conversationId;
  final String type;
  final int toUid;
  final String toUsername;
  final String subject;
  final String lastAuthor;
  final String lastSummary;
  final int lastDateline;
  final bool unread;
  final String sourceUrl;

  factory HepanChatPreview.fromJson(
    Map<String, dynamic> json, {
    String sourceOrigin = 'https://bbs.uestc.edu.cn',
  }) {
    final convId = jsonIntOr(json['conversation_id'], 0);
    final toUid = jsonIntOr(json['to_uid'], 0);
    final toUser = jsonStringOr(json['to_username']);
    final base = sourceOrigin.replaceAll(RegExp(r'/+$'), '');
    final fallbackUrl = toUid > 0
        ? '$base/home.php?mod=space&do=pm&subop=view&touid=$toUid'
        : (convId > 0
            ? '$base/home.php?mod=space&do=pm&subop=view&plid=$convId&type=1'
            : '$base/home.php?mod=space&do=pm');
    final subj = jsonStringOr(json['subject']);
    return HepanChatPreview(
      conversationId: convId,
      type: jsonStringOr(json['type'], 'private'),
      toUid: toUid,
      toUsername: toUser,
      subject: subj.isNotEmpty ? subj : (toUser.isNotEmpty ? toUser : '站内信'),
      lastAuthor: jsonStringOr(json['last_author']),
      lastSummary: stripUpstreamHtml(jsonStringOr(json['last_summary']), maxLen: 220),
      lastDateline: jsonIntOr(json['last_dateline'], 0),
      unread: jsonBool(json['unread']),
      sourceUrl: jsonStringOr(json['source_url'], fallbackUrl),
    );
  }
}

@immutable
class HepanBindingUnreadItem {
  const HepanBindingUnreadItem({
    required this.bindingId,
    required this.bbsUid,
    required this.bbsUsername,
    this.isPrimary = false,
    this.unreadTotal = 0,
    this.syncedAt = 0,
  });

  final int bindingId;
  final int bbsUid;
  final String bbsUsername;
  final bool isPrimary;
  final int unreadTotal;
  final int syncedAt;

  factory HepanBindingUnreadItem.fromJson(Map<String, dynamic> json) {
    return HepanBindingUnreadItem(
      bindingId: jsonIntOr(json['binding_id'], 0),
      bbsUid: jsonIntOr(json['bbs_uid'], 0),
      bbsUsername: jsonStringOr(json['bbs_username']),
      isPrimary: jsonBool(json['is_primary']),
      unreadTotal: jsonIntOr(json['unread_total'], 0).clamp(0, 99999),
      syncedAt: jsonIntOr(json['synced_at'], 0),
    );
  }
}

@immutable
class HepanNotificationsSummary {
  const HepanNotificationsSummary({
    required this.unreadTotal,
    required this.counts,
    this.newNotifications = const <HepanNotificationItem>[],
    this.newChats = const <HepanChatPreview>[],
    this.byBindingUnread = const <HepanBindingUnreadItem>[],
    this.otherBindingsUnreadTotal = 0,
    this.viaDirect = false,
    this.bbsBound = true,
    this.credValid = true,
    this.syncedAt = 0,
    this.fromDb = false,
  });

  final int unreadTotal;
  final HepanNotificationCounts counts;
  final List<HepanNotificationItem> newNotifications;
  final List<HepanChatPreview> newChats;
  final List<HepanBindingUnreadItem> byBindingUnread;
  final int otherBindingsUnreadTotal;
  final bool viaDirect;
  final bool bbsBound;
  final bool credValid;
  final int syncedAt;
  final bool fromDb;
}

@immutable
class HepanNotificationsPage {
  const HepanNotificationsPage({
    required this.kind,
    required this.page,
    required this.pageSize,
    required this.total,
    required this.hasMore,
    required this.unreadTotal,
    required this.counts,
    this.items = const <HepanNotificationItem>[],
    this.chats = const <HepanChatPreview>[],
    this.viaDirect = false,
    this.syncedAt = 0,
    this.fromDb = false,
  });

  final String kind;
  final int page;
  final int pageSize;
  final int total;
  final bool hasMore;
  final int unreadTotal;
  final HepanNotificationCounts counts;
  final List<HepanNotificationItem> items;
  final List<HepanChatPreview> chats;
  final bool viaDirect;
  final int syncedAt;
  final bool fromDb;
}

@immutable
class CloudKeepaliveAccountItem {
  const CloudKeepaliveAccountItem({
    required this.bindingId,
    required this.bbsUid,
    required this.bbsUsername,
    this.isPrimary = false,
    this.credValid = false,
    this.savedPasswordEnabled = false,
    this.enabled = false,
    this.intervalSeconds = 135,
    this.lastPingAt = 0,
    this.nextPingAt = 0,
    this.lastStatus = 'idle',
    this.lastError = '',
    this.consecutiveFailures = 0,
    this.pingSuccessCount = 0,
    this.estimatedMinutes = 0,
    this.lastOnlineHours,
    this.lastOnlineCheckedAt = 0,
  });

  final int bindingId;
  final int bbsUid;
  final String bbsUsername;
  final bool isPrimary;
  final bool credValid;
  final bool savedPasswordEnabled;
  final bool enabled;
  final int intervalSeconds;
  final int lastPingAt;
  final int nextPingAt;
  final String lastStatus;
  final String lastError;
  final int consecutiveFailures;
  final int pingSuccessCount;
  final int estimatedMinutes;
  final int? lastOnlineHours;
  final int lastOnlineCheckedAt;

  bool get hasUsableSession => bbsUid > 0 && (credValid || savedPasswordEnabled);

  factory CloudKeepaliveAccountItem.fromJson(Map<String, dynamic> json) {
    return CloudKeepaliveAccountItem(
      bindingId: jsonIntOr(json['binding_id'] ?? json['id'], 0),
      bbsUid: jsonIntOr(json['bbs_uid'], 0),
      bbsUsername: jsonStringOr(json['bbs_username']),
      isPrimary: jsonBool(json['is_primary']),
      credValid: jsonBool(json['cred_valid']),
      savedPasswordEnabled: jsonBool(json['saved_password_enabled']),
      enabled: jsonBool(json['enabled']),
      intervalSeconds: jsonIntOr(json['interval_seconds'], 135),
      lastPingAt: jsonIntOr(json['last_ping_at'], 0),
      nextPingAt: jsonIntOr(json['next_ping_at'], 0),
      lastStatus: jsonStringOr(json['last_status'], 'idle'),
      lastError: jsonStringOr(json['last_error']),
      consecutiveFailures: jsonIntOr(json['consecutive_failures'], 0),
      pingSuccessCount: jsonIntOr(json['ping_success_count'], 0),
      estimatedMinutes: jsonIntOr(json['estimated_minutes'], 0),
      lastOnlineHours: jsonInt(json['last_online_hours']),
      lastOnlineCheckedAt: jsonIntOr(json['last_online_checked_at'], 0),
    );
  }
}

@immutable
class CloudKeepaliveStatus {
  const CloudKeepaliveStatus({
    this.featureEnabled = true,
    this.whitelisted = false,
    this.bbsBound = false,
    this.credValid = false,
    this.savedPasswordEnabled = false,
    this.bindingId = 0,
    this.bbsUid = 0,
    this.bbsUsername = '',
    this.enabled = false,
    this.intervalSeconds = 135,
    this.lastPingAt = 0,
    this.nextPingAt = 0,
    this.lastStatus = 'idle',
    this.lastError = '',
    this.consecutiveFailures = 0,
    this.pingSuccessCount = 0,
    this.estimatedMinutes = 0,
    this.lastOnlineHours,
    this.lastOnlineCheckedAt = 0,
    this.circuitBreakerRemaining = 0,
    this.accounts = const <CloudKeepaliveAccountItem>[],
  });

  final bool featureEnabled;
  final bool whitelisted;
  final bool bbsBound;
  final bool credValid;
  final bool savedPasswordEnabled;
  final int bindingId;
  final int bbsUid;
  final String bbsUsername;
  final bool enabled;
  final int intervalSeconds;
  final int lastPingAt;
  final int nextPingAt;
  final String lastStatus;
  final String lastError;
  final int consecutiveFailures;
  final int pingSuccessCount;
  final int estimatedMinutes;
  final int? lastOnlineHours;
  final int lastOnlineCheckedAt;
  final int circuitBreakerRemaining;
  final List<CloudKeepaliveAccountItem> accounts;

  bool get hasUsableSession => bbsBound && (credValid || savedPasswordEnabled);

  factory CloudKeepaliveStatus.fromJson(Map<String, dynamic> json) {
    final ka = jsonMap(json['keepalive']) ?? const <String, dynamic>{};
    final bindingMap = jsonMap(json['binding']);
    final accts = jsonList(json['accounts'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(CloudKeepaliveAccountItem.fromJson)
        .where((e) => e.bindingId > 0 || e.bbsUid > 0)
        .toList(growable: false);
    return CloudKeepaliveStatus(
      featureEnabled: jsonBool(json['feature_enabled'], fallback: true),
      whitelisted: jsonBool(json['whitelisted']),
      bbsBound: jsonBool(json['bbs_bound']),
      credValid: jsonBool(json['cred_valid']),
      savedPasswordEnabled: jsonBool(json['saved_password_enabled']),
      bindingId: jsonIntOr(
        ka['binding_id'] ?? bindingMap?['id'] ?? bindingMap?['binding_id'],
        0,
      ),
      bbsUid: jsonIntOr(ka['bbs_uid'] ?? bindingMap?['bbs_uid'], 0),
      bbsUsername: jsonStringOr(
        ka['bbs_username'] ?? bindingMap?['bbs_username'],
      ),
      enabled: jsonBool(ka['enabled']),
      intervalSeconds: jsonIntOr(ka['interval_seconds'], 135),
      lastPingAt: jsonIntOr(ka['last_ping_at'], 0),
      nextPingAt: jsonIntOr(ka['next_ping_at'], 0),
      lastStatus: jsonStringOr(ka['last_status'], 'idle'),
      lastError: jsonStringOr(ka['last_error']),
      consecutiveFailures: jsonIntOr(ka['consecutive_failures'], 0),
      pingSuccessCount: jsonIntOr(ka['ping_success_count'], 0),
      estimatedMinutes: jsonIntOr(ka['estimated_minutes'], 0),
      lastOnlineHours: jsonInt(ka['last_online_hours']),
      lastOnlineCheckedAt: jsonIntOr(ka['last_online_checked_at'], 0),
      circuitBreakerRemaining: jsonIntOr(json['circuit_breaker_remaining'], 0),
      accounts: accts,
    );
  }
}

@immutable
class WaterAllowedThread {
  const WaterAllowedThread({
    required this.threadId,
    required this.label,
  });

  final int threadId;
  final String label;

  factory WaterAllowedThread.fromJson(Map<String, dynamic> json) {
    final tid = jsonIntOr(json['thread_id'] ?? json['tid'], 0);
    final lbl = jsonStringOr(json['label'] ?? json['title']);
    return WaterAllowedThread(
      threadId: tid,
      label: lbl.isNotEmpty ? lbl : '指定水楼 #$tid',
    );
  }
}

@immutable
class CloudWaterAccountItem {
  const CloudWaterAccountItem({
    required this.bindingId,
    required this.bbsUid,
    required this.bbsUsername,
    this.isPrimary = false,
    this.credValid = false,
    this.savedPasswordEnabled = false,
    this.enabled = false,
    this.threadId = 0,
    this.burstCount = 1,
    int? burstCountMin,
    int? burstCountMax,
    this.intervalSeconds = 300,
    int? intervalMinSeconds,
    int? intervalMaxSeconds,
    this.dailyLimit = 50,
    int? dailyLimitMin,
    int? dailyLimitMax,
    this.todayDailyLimit = 0,
    this.messageTemplate = '水水',
    this.randomizeMessage = true,
    this.nextRunAt = 0,
    this.lastRunAt = 0,
    this.lastPostAt = 0,
    this.lastPostId = 0,
    this.lastPostPosition = 0,
    this.lastStreakSeen = 0,
    this.lastStatus = 'idle',
    this.lastError = '',
    this.consecutiveFailures = 0,
    this.todaySentCount = 0,
    this.totalSentCount = 0,
  })  : burstCountMin = burstCountMin ?? burstCount,
        burstCountMax = burstCountMax ?? burstCount,
        intervalMinSeconds = intervalMinSeconds ?? intervalSeconds,
        intervalMaxSeconds = intervalMaxSeconds ?? intervalSeconds,
        dailyLimitMin = dailyLimitMin ?? dailyLimit,
        dailyLimitMax = dailyLimitMax ?? dailyLimit;

  final int bindingId;
  final int bbsUid;
  final String bbsUsername;
  final bool isPrimary;
  final bool credValid;
  final bool savedPasswordEnabled;
  final bool enabled;
  final int threadId;
  final int burstCount;
  final int burstCountMin;
  final int burstCountMax;
  final int intervalSeconds;
  final int intervalMinSeconds;
  final int intervalMaxSeconds;
  final int dailyLimit;
  final int dailyLimitMin;
  final int dailyLimitMax;
  final int todayDailyLimit;
  final String messageTemplate;
  final bool randomizeMessage;
  final int nextRunAt;
  final int lastRunAt;
  final int lastPostAt;
  final int lastPostId;
  final int lastPostPosition;
  final int lastStreakSeen;
  final String lastStatus;
  final String lastError;
  final int consecutiveFailures;
  final int todaySentCount;
  final int totalSentCount;

  int get effectiveDailyLimit =>
      dailyLimitMax == 0 ? 0 : (todayDailyLimit > 0 ? todayDailyLimit : dailyLimitMax);

  bool get hasUsableSession => bbsUid > 0 && (credValid || savedPasswordEnabled);

  factory CloudWaterAccountItem.fromJson(
    Map<String, dynamic> json, {
    int defaultThreadId = 0,
    int? maxDailyLimit,
  }) {
    final rawTid = jsonIntOr(json['thread_id'], 0);
    final rawBurst = jsonIntOr(json['burst_count'], 1).clamp(1, 9);
    var burstMin = jsonIntOr(json['burst_count_min'], rawBurst).clamp(1, 9);
    var burstMax = jsonIntOr(json['burst_count_max'], rawBurst).clamp(1, 9);
    if (burstMin > burstMax) {
      final tmp = burstMin;
      burstMin = burstMax;
      burstMax = tmp;
    }
    final rawIntv = jsonIntOr(json['interval_seconds'], 300).clamp(30, 86400);
    var intvMin =
        jsonIntOr(json['interval_min_seconds'], rawIntv).clamp(30, 86400);
    var intvMax =
        jsonIntOr(json['interval_max_seconds'], rawIntv).clamp(30, 86400);
    if (intvMin > intvMax) {
      final tmp = intvMin;
      intvMin = intvMax;
      intvMax = tmp;
    }
    final rawDaily = jsonInt(json['daily_limit']);
    var resolvedDaily = (rawDaily == null || rawDaily < 0) ? 50 : rawDaily;
    final rawDailyMin = jsonInt(json['daily_limit_min']);
    final rawDailyMax = jsonInt(json['daily_limit_max']);
    var dailyMin =
        (rawDailyMin == null || rawDailyMin < 0) ? resolvedDaily : rawDailyMin;
    var dailyMax =
        (rawDailyMax == null || rawDailyMax < 0) ? resolvedDaily : rawDailyMax;
    if (dailyMin == 0 && dailyMax == 0) {
      resolvedDaily = 0;
    } else {
      if (dailyMin <= 0) dailyMin = dailyMax > 0 ? dailyMax : 1;
      if (dailyMax < dailyMin) dailyMax = dailyMin;
      resolvedDaily = dailyMax;
    }
    if (maxDailyLimit != null && maxDailyLimit > 0) {
      if (dailyMax == 0 || dailyMax > maxDailyLimit) dailyMax = maxDailyLimit;
      if (dailyMin == 0 || dailyMin > dailyMax) dailyMin = dailyMax;
      resolvedDaily = dailyMax;
    }
    final rawTodayDaily = jsonIntOr(json['today_daily_limit'], 0);
    return CloudWaterAccountItem(
      bindingId: jsonIntOr(json['binding_id'] ?? json['id'], 0),
      bbsUid: jsonIntOr(json['bbs_uid'], 0),
      bbsUsername: jsonStringOr(json['bbs_username']),
      isPrimary: jsonBool(json['is_primary']),
      credValid: jsonBool(json['cred_valid']),
      savedPasswordEnabled: jsonBool(json['saved_password_enabled']),
      enabled: jsonBool(json['enabled']),
      threadId: rawTid > 0 ? rawTid : defaultThreadId,
      burstCount: burstMax,
      burstCountMin: burstMin,
      burstCountMax: burstMax,
      intervalSeconds: intvMin,
      intervalMinSeconds: intvMin,
      intervalMaxSeconds: intvMax,
      dailyLimit: resolvedDaily,
      dailyLimitMin: dailyMin,
      dailyLimitMax: dailyMax,
      todayDailyLimit: rawTodayDaily >= 0 ? rawTodayDaily : 0,
      messageTemplate: jsonStringOr(json['message_template'], '水水'),
      randomizeMessage: jsonBool(json['randomize_message'], fallback: true),
      nextRunAt: jsonIntOr(json['next_run_at'], 0),
      lastRunAt: jsonIntOr(json['last_run_at'], 0),
      lastPostAt: jsonIntOr(json['last_post_at'], 0),
      lastPostId: jsonIntOr(json['last_post_id'], 0),
      lastPostPosition: jsonIntOr(json['last_post_position'], 0),
      lastStreakSeen: jsonIntOr(json['last_streak_seen'], 0),
      lastStatus: jsonStringOr(json['last_status'], 'idle'),
      lastError: jsonStringOr(json['last_error']),
      consecutiveFailures: jsonIntOr(json['consecutive_failures'], 0),
      todaySentCount: jsonIntOr(json['today_sent_count'], 0),
      totalSentCount: jsonIntOr(json['total_sent_count'], 0),
    );
  }
}

@immutable
class CloudWaterStatus {
  const CloudWaterStatus({
    this.featureEnabled = true,
    this.whitelisted = false,
    this.bbsBound = false,
    this.credValid = false,
    this.savedPasswordEnabled = false,
    this.bindingId = 0,
    this.bbsUid = 0,
    this.bbsUsername = '',
    this.allowedThreads = const <WaterAllowedThread>[],
    this.minIntervalSeconds = 30,
    this.maxIntervalSeconds = 86400,
    this.maxBurstCount = 9,
    this.maxDailyLimit,
    this.hardStreakLimit = 9,
    this.circuitBreakerRemaining = 0,
    this.enabled = false,
    this.threadId = 0,
    this.burstCount = 1,
    int? burstCountMin,
    int? burstCountMax,
    this.intervalSeconds = 300,
    int? intervalMinSeconds,
    int? intervalMaxSeconds,
    this.dailyLimit = 50,
    int? dailyLimitMin,
    int? dailyLimitMax,
    this.todayDailyLimit = 0,
    this.messageTemplate = '水水',
    this.randomizeMessage = true,
    this.nextRunAt = 0,
    this.lastRunAt = 0,
    this.lastPostAt = 0,
    this.lastPostId = 0,
    this.lastPostPosition = 0,
    this.lastStreakSeen = 0,
    this.lastStatus = 'idle',
    this.lastError = '',
    this.consecutiveFailures = 0,
    this.todaySentCount = 0,
    this.totalSentCount = 0,
    this.roundSent = 0,
    this.ok = true,
    this.message = '',
    this.accounts = const <CloudWaterAccountItem>[],
  })  : burstCountMin = burstCountMin ?? burstCount,
        burstCountMax = burstCountMax ?? burstCount,
        intervalMinSeconds = intervalMinSeconds ?? intervalSeconds,
        intervalMaxSeconds = intervalMaxSeconds ?? intervalSeconds,
        dailyLimitMin = dailyLimitMin ?? dailyLimit,
        dailyLimitMax = dailyLimitMax ?? dailyLimit;

  final bool featureEnabled;
  final bool whitelisted;
  final bool bbsBound;
  final bool credValid;
  final bool savedPasswordEnabled;
  final int bindingId;
  final int bbsUid;
  final String bbsUsername;
  final List<WaterAllowedThread> allowedThreads;
  final int minIntervalSeconds;
  final int maxIntervalSeconds;
  final int maxBurstCount;
  final int? maxDailyLimit;
  final int hardStreakLimit;
  final int circuitBreakerRemaining;
  final bool enabled;
  final int threadId;
  final int burstCount;
  final int burstCountMin;
  final int burstCountMax;
  final int intervalSeconds;
  final int intervalMinSeconds;
  final int intervalMaxSeconds;
  final int dailyLimit;
  final int dailyLimitMin;
  final int dailyLimitMax;
  final int todayDailyLimit;
  final String messageTemplate;
  final bool randomizeMessage;
  final int nextRunAt;
  final int lastRunAt;
  final int lastPostAt;
  final int lastPostId;
  final int lastPostPosition;
  final int lastStreakSeen;
  final String lastStatus;
  final String lastError;
  final int consecutiveFailures;
  final int todaySentCount;
  final int totalSentCount;
  final int roundSent;
  final bool ok;
  final String message;
  final List<CloudWaterAccountItem> accounts;

  int get effectiveDailyLimit =>
      dailyLimitMax == 0 ? 0 : (todayDailyLimit > 0 ? todayDailyLimit : dailyLimitMax);

  bool get hasUsableSession => bbsBound && (credValid || savedPasswordEnabled);

  bool get isActiveHealthy =>
      enabled &&
      (lastStatus == 'ok' ||
          lastStatus == 'renewed' ||
          lastStatus == 'scheduled' ||
          lastStatus == 'skipped_streak' ||
          lastStatus == 'daily_limit');

  bool get isWarningStatus =>
      lastStatus == 'expired' ||
      lastStatus == 'captcha' ||
      lastStatus == 'rate_limited' ||
      lastStatus == 'thread_disallowed' ||
      lastStatus == 'thread_locked' ||
      lastStatus == 'error';

  String get statusLabel => switch (lastStatus) {
        'ok' => '运行正常',
        'renewed' => '已自动续期',
        'scheduled' => '等待下轮',
        'skipped_streak' => '9连保护跳过',
        'daily_limit' => '已达今日上限',
        'expired' => '会话已过期',
        'captcha' => '触发验证码已暂停',
        'rate_limited' => '频控退避中',
        'thread_disallowed' => '帖子不在允许列表',
        'thread_locked' => '帖子已锁定',
        'error' => '上次执行异常',
        _ => '未开启',
      };

  factory CloudWaterStatus.fromJson(Map<String, dynamic> json) {
    final wa = jsonMap(json['water']) ?? const <String, dynamic>{};
    final lim = jsonMap(json['limits']) ?? const <String, dynamic>{};
    final threads = jsonList(json['allowed_threads'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(WaterAllowedThread.fromJson)
        .where((e) => e.threadId > 0)
        .toList(growable: false);
    final rawTid = jsonIntOr(wa['thread_id'], 0);
    final resolvedTid = rawTid > 0
        ? rawTid
        : (threads.isNotEmpty ? threads.first.threadId : 0);
    final minIntvLim = jsonIntOr(lim['min_interval_seconds'], 30);
    final maxIntvLim = jsonIntOr(lim['max_interval_seconds'], 86400);
    final maxBurstLim = jsonIntOr(lim['max_burst_count'], 9).clamp(1, 9);
    final rawMaxDaily = jsonInt(lim['max_daily_limit']);
    final resolvedMaxDaily =
        (rawMaxDaily != null && rawMaxDaily > 0) ? rawMaxDaily : null;

    final rawBurst = jsonIntOr(wa['burst_count'], 1).clamp(1, maxBurstLim);
    var burstMin =
        jsonIntOr(wa['burst_count_min'], rawBurst).clamp(1, maxBurstLim);
    var burstMax =
        jsonIntOr(wa['burst_count_max'], rawBurst).clamp(1, maxBurstLim);
    if (burstMin > burstMax) {
      final tmp = burstMin;
      burstMin = burstMax;
      burstMax = tmp;
    }

    final rawIntv =
        jsonIntOr(wa['interval_seconds'], 300).clamp(minIntvLim, maxIntvLim);
    var intvMin = jsonIntOr(wa['interval_min_seconds'], rawIntv)
        .clamp(minIntvLim, maxIntvLim);
    var intvMax = jsonIntOr(wa['interval_max_seconds'], rawIntv)
        .clamp(minIntvLim, maxIntvLim);
    if (intvMin > intvMax) {
      final tmp = intvMin;
      intvMin = intvMax;
      intvMax = tmp;
    }

    final rawDaily = jsonInt(wa['daily_limit']);
    var resolvedDaily = (rawDaily == null || rawDaily < 0) ? 50 : rawDaily;
    final rawDailyMin = jsonInt(wa['daily_limit_min']);
    final rawDailyMax = jsonInt(wa['daily_limit_max']);
    var dailyMin =
        (rawDailyMin == null || rawDailyMin < 0) ? resolvedDaily : rawDailyMin;
    var dailyMax =
        (rawDailyMax == null || rawDailyMax < 0) ? resolvedDaily : rawDailyMax;
    if (dailyMin == 0 && dailyMax == 0) {
      resolvedDaily = 0;
    } else {
      if (dailyMin <= 0) dailyMin = dailyMax > 0 ? dailyMax : 1;
      if (dailyMax < dailyMin) dailyMax = dailyMin;
      resolvedDaily = dailyMax;
    }
    if (resolvedMaxDaily != null) {
      if (dailyMax == 0 || dailyMax > resolvedMaxDaily) {
        dailyMax = resolvedMaxDaily;
      }
      if (dailyMin == 0 || dailyMin > dailyMax) dailyMin = dailyMax;
      resolvedDaily = dailyMax;
    }
    final rawTodayDaily = jsonIntOr(wa['today_daily_limit'], 0);
    final bindingMap = jsonMap(json['binding']);
    final defaultTid = threads.isNotEmpty ? threads.first.threadId : 0;
    final accts = jsonList(json['accounts'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(
          (m) => CloudWaterAccountItem.fromJson(
            m,
            defaultThreadId: defaultTid,
            maxDailyLimit: resolvedMaxDaily,
          ),
        )
        .where((e) => e.bindingId > 0 || e.bbsUid > 0)
        .toList(growable: false);
    return CloudWaterStatus(
      featureEnabled: jsonBool(json['feature_enabled'], fallback: true),
      whitelisted: jsonBool(json['whitelisted']),
      bbsBound: jsonBool(json['bbs_bound']),
      credValid: jsonBool(json['cred_valid']),
      savedPasswordEnabled: jsonBool(json['saved_password_enabled']),
      bindingId: jsonIntOr(
        wa['binding_id'] ?? bindingMap?['id'] ?? bindingMap?['binding_id'],
        0,
      ),
      bbsUid: jsonIntOr(wa['bbs_uid'] ?? bindingMap?['bbs_uid'], 0),
      bbsUsername: jsonStringOr(
        wa['bbs_username'] ?? bindingMap?['bbs_username'],
      ),
      allowedThreads: threads,
      minIntervalSeconds: minIntvLim,
      maxIntervalSeconds: maxIntvLim,
      maxBurstCount: maxBurstLim,
      maxDailyLimit: resolvedMaxDaily,
      hardStreakLimit: jsonIntOr(lim['hard_streak_limit'], 9),
      circuitBreakerRemaining: jsonIntOr(json['circuit_breaker_remaining'], 0),
      enabled: jsonBool(wa['enabled']),
      threadId: resolvedTid,
      burstCount: burstMax,
      burstCountMin: burstMin,
      burstCountMax: burstMax,
      intervalSeconds: intvMin,
      intervalMinSeconds: intvMin,
      intervalMaxSeconds: intvMax,
      dailyLimit: resolvedDaily,
      dailyLimitMin: dailyMin,
      dailyLimitMax: dailyMax,
      todayDailyLimit: rawTodayDaily >= 0 ? rawTodayDaily : 0,
      messageTemplate: jsonStringOr(wa['message_template'], '水水'),
      randomizeMessage: jsonBool(wa['randomize_message'], fallback: true),
      nextRunAt: jsonIntOr(wa['next_run_at'], 0),
      lastRunAt: jsonIntOr(wa['last_run_at'], 0),
      lastPostAt: jsonIntOr(wa['last_post_at'], 0),
      lastPostId: jsonIntOr(wa['last_post_id'], 0),
      lastPostPosition: jsonIntOr(wa['last_post_position'], 0),
      lastStreakSeen: jsonIntOr(wa['last_streak_seen'], 0),
      lastStatus: jsonStringOr(wa['last_status'], 'idle'),
      lastError: jsonStringOr(wa['last_error']),
      consecutiveFailures: jsonIntOr(wa['consecutive_failures'], 0),
      todaySentCount: jsonIntOr(wa['today_sent_count'], 0),
      totalSentCount: jsonIntOr(wa['total_sent_count'], 0),
      roundSent: jsonIntOr(json['round_sent'], 0),
      ok: jsonBool(json['ok'], fallback: true),
      message: jsonStringOr(json['message']),
      accounts: accts,
    );
  }
}

@immutable
class LocalKeepaliveState {
  const LocalKeepaliveState({
    this.enabled = false,
    this.pinging = false,
    this.intervalSeconds = 135,
    this.lastPingAt = 0,
    this.nextPingAt = 0,
    this.lastStatus = 'idle',
    this.lastError = '',
    this.pingSuccessCount = 0,
    this.estimatedMinutes = 0,
    this.onlineHours,
  });

  final bool enabled;
  final bool pinging;
  final int intervalSeconds;
  final int lastPingAt;
  final int nextPingAt;
  final String lastStatus;
  final String lastError;
  final int pingSuccessCount;
  final int estimatedMinutes;
  final int? onlineHours;

  LocalKeepaliveState copyWith({
    bool? enabled,
    bool? pinging,
    int? intervalSeconds,
    int? lastPingAt,
    int? nextPingAt,
    String? lastStatus,
    String? lastError,
    int? pingSuccessCount,
    int? estimatedMinutes,
    int? onlineHours,
  }) =>
      LocalKeepaliveState(
        enabled: enabled ?? this.enabled,
        pinging: pinging ?? this.pinging,
        intervalSeconds: intervalSeconds ?? this.intervalSeconds,
        lastPingAt: lastPingAt ?? this.lastPingAt,
        nextPingAt: nextPingAt ?? this.nextPingAt,
        lastStatus: lastStatus ?? this.lastStatus,
        lastError: lastError ?? this.lastError,
        pingSuccessCount: pingSuccessCount ?? this.pingSuccessCount,
        estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
        onlineHours: onlineHours ?? this.onlineHours,
      );
}

@immutable
class UptimeHourlyBar {
  const UptimeHourlyBar({
    required this.hourTs,
    required this.ok,
    required this.fail,
    required this.state,
    this.rate,
  });

  final int hourTs;
  final int ok;
  final int fail;
  final String state;
  final double? rate;

  factory UptimeHourlyBar.fromJson(Map<String, dynamic> json) {
    final rawRate = json['rate'];
    return UptimeHourlyBar(
      hourTs: jsonIntOr(json['hour_ts'], 0),
      ok: jsonIntOr(json['ok'], 0),
      fail: jsonIntOr(json['fail'], 0),
      state: jsonStringOr(json['state'], 'idle'),
      rate: rawRate is num ? rawRate.toDouble() : null,
    );
  }
}

@immutable
class UptimeComponentItem {
  const UptimeComponentItem({
    required this.id,
    required this.name,
    required this.status,
    required this.rateLabel,
    required this.summary,
    this.ratePct,
    this.bars = const <UptimeHourlyBar>[],
    this.updatedAt = 0,
  });

  final String id;
  final String name;
  final String status;
  final String rateLabel;
  final String summary;
  final double? ratePct;
  final List<UptimeHourlyBar> bars;
  final int updatedAt;

  factory UptimeComponentItem.fromJson(Map<String, dynamic> json) {
    final rawPct = json['rate_pct'];
    final bars = jsonList(json['bars'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(UptimeHourlyBar.fromJson)
        .toList(growable: false);
    return UptimeComponentItem(
      id: jsonStringOr(json['id']),
      name: jsonStringOr(json['name']),
      status: jsonStringOr(json['status'], 'unknown'),
      rateLabel: jsonStringOr(json['rate_label'], '—'),
      summary: jsonStringOr(json['summary']),
      ratePct: rawPct is num ? rawPct.toDouble() : null,
      bars: bars,
      updatedAt: jsonIntOr(json['updated_at'], 0),
    );
  }
}

@immutable
class UptimeGroup {
  const UptimeGroup({
    required this.id,
    required this.title,
    required this.items,
  });

  final String id;
  final String title;
  final List<UptimeComponentItem> items;

  factory UptimeGroup.fromJson(Map<String, dynamic> json) {
    final items = jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(UptimeComponentItem.fromJson)
        .toList(growable: false);
    return UptimeGroup(
      id: jsonStringOr(json['id']),
      title: jsonStringOr(json['title']),
      items: items,
    );
  }
}

@immutable
class UptimeSnapshot {
  const UptimeSnapshot({
    required this.generatedAt,
    required this.overallStatus,
    required this.overallLabel,
    required this.operationalCount,
    required this.totalCount,
    this.crawlerSuccessRate24h,
    this.taggingSuccessRate24h,
    this.attachmentSuccessRate24h,
    this.taggingCoverage200Pct,
    this.tantivySyncLagRows,
    this.syncRuns24h = 0,
    this.taggedThreads24h = 0,
    this.groups = const <UptimeGroup>[],
    this.externalUrl = 'https://uptime.fuckuestc.com/',
  });

  final int generatedAt;
  final String overallStatus;
  final String overallLabel;
  final int operationalCount;
  final int totalCount;
  final double? crawlerSuccessRate24h;
  final double? taggingSuccessRate24h;
  final double? attachmentSuccessRate24h;
  final double? taggingCoverage200Pct;
  final int? tantivySyncLagRows;
  final int syncRuns24h;
  final int taggedThreads24h;
  final List<UptimeGroup> groups;
  final String externalUrl;

  factory UptimeSnapshot.fromJson(Map<String, dynamic> json) {
    final ov = jsonMap(json['overall']) ?? const <String, dynamic>{};
    final kpis = jsonMap(json['kpis']) ?? const <String, dynamic>{};
    final ext = jsonMap(json['external_probe']) ?? const <String, dynamic>{};
    double? numVal(dynamic v) => v is num ? v.toDouble() : null;
    return UptimeSnapshot(
      generatedAt: jsonIntOr(json['generated_at'], 0),
      overallStatus: jsonStringOr(ov['status'], 'operational'),
      overallLabel: jsonStringOr(ov['label'], '全部系统运行正常'),
      operationalCount: jsonIntOr(ov['operational_count'], 0),
      totalCount: jsonIntOr(ov['total_count'], 0),
      crawlerSuccessRate24h: numVal(kpis['crawler_success_rate_24h']),
      taggingSuccessRate24h: numVal(kpis['tagging_success_rate_24h']),
      attachmentSuccessRate24h: numVal(kpis['attachment_success_rate_24h']),
      taggingCoverage200Pct: numVal(kpis['tagging_coverage_200_pct']),
      tantivySyncLagRows: jsonInt(kpis['tantivy_sync_lag_rows']),
      syncRuns24h: jsonIntOr(kpis['sync_runs_24h'], 0),
      taggedThreads24h: jsonIntOr(kpis['tagged_threads_24h'], 0),
      groups: jsonList(json['groups'])
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(UptimeGroup.fromJson)
          .toList(growable: false),
      externalUrl: jsonStringOr(ext['url'], 'https://uptime.fuckuestc.com/'),
    );
  }
}
