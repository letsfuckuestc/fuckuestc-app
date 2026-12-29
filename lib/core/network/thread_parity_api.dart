import 'dart:convert';
import 'dart:typed_data';

import '../models/feed_models.dart';
import '../models/json_helpers.dart';
import '../models/thread_models.dart';
import 'fuckuestc_client.dart';

/// Web-parity thread APIs extending [FuckUestcClient] via its locked public
/// request helpers (`getJsonMap`, `getRawJson`, `postJsonMap`, `getRawBytes`).
extension ThreadParityApi on FuckUestcClient {
  /// Fetches a thread detail page using a combinable [ThreadFilterState].
  Future<ThreadDetailResponse> fetchThreadDetailFiltered(
    int threadId, {
    ThreadFilterState filter = const ThreadFilterState(),
    int page = 1,
    int pageSize = 20,
  }) async {
    final json = await getJsonMap(
      '/api/threads/$threadId',
      queryParameters: <String, dynamic>{
        'rich': 1,
        ...filter.toQueryParameters(page: page, pageSize: pageSize),
      },
    );
    return ThreadDetailResponse.fromJson(json);
  }

  /// B3 `GET /api/thread/<tid>/locate` — resolves exact target page & floor
  /// for cross-page `?floor=`, `?pid=`, or `YYYY-MM-DD` jumps under the active
  /// combinable [filter].
  Future<ThreadLocateResult> locateThreadFloor(
    int threadId, {
    int? floor,
    String? date,
    String? pid,
    ThreadFilterState filter = const ThreadFilterState(),
    int? pageSize,
  }) async {
    final query = <String, dynamic>{
      if (floor != null && floor > 0) 'floor': floor,
      if (date != null && date.trim().isNotEmpty) 'date': date.trim(),
      if (pid != null && pid.trim().isNotEmpty) 'pid': pid.trim(),
      ...filter.toQueryParameters(pageSize: pageSize),
    };
    final json = await getJsonMap(
      '/api/thread/$threadId/locate',
      queryParameters: query,
    );
    return ThreadLocateResult.fromJson(json);
  }

  /// B4 `GET /api/threads/<tid>/export` — exports full Markdown respecting the
  /// active combinable [filter] via authenticated Bearer request.
  Future<String> exportThreadMarkdown(
    int threadId, {
    ThreadFilterState filter = const ThreadFilterState(),
  }) async {
    final bytes = await getRawBytes(
      '/api/threads/$threadId/export',
      queryParameters: <String, dynamic>{
        'format': 'markdown',
        ...filter.toQueryParameters(),
      },
    );
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// BUG-5 fix: downloads a thread attachment via Client 1 (`bbs.fuckuestc.com`)
  /// with Bearer auth & automatic 401 refresh instead of unauthenticated
  /// `launchUrl`.
  Future<Uint8List> downloadAttachmentBytes(
    int attachmentId, {
    String? originalUrl,
  }) async {
    final path = _resolveSameOriginAttachmentPath(
      attachmentId: attachmentId,
      originalUrl: originalUrl,
    );
    return getRawBytes(path);
  }

  String _resolveSameOriginAttachmentPath({
    required int attachmentId,
    String? originalUrl,
  }) {
    final raw = (originalUrl ?? '').trim();
    if (raw.startsWith('/')) {
      return raw;
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      final target = Uri.tryParse(raw);
      final expected = Uri.tryParse(config.normalizedBbsOrigin);
      if (target != null &&
          expected != null &&
          target.scheme.toLowerCase() == expected.scheme.toLowerCase() &&
          target.host.toLowerCase() == expected.host.toLowerCase() &&
          target.userInfo.isEmpty) {
        final queryPart = target.hasQuery ? '?${target.query}' : '';
        return '${target.path}$queryPart';
      }
    }
    return '/attachment/$attachmentId';
  }

  /// B6 `GET /api/emojis` — fetches cached server emoji catalog, normalizing
  /// both flat lists and grouped maps.
  Future<List<EmojiItem>> fetchEmojis() async {
    final raw = await getRawJson('/api/emojis');
    return parseEmojiCatalog(raw);
  }

  /// `GET /api/thread/<tid>/revisions?pid=...` — loads revision history & diff
  /// snapshots for a single floor.
  Future<PostRevisionsResponse> fetchPostRevisions(
    int threadId, {
    required String pid,
    String? revId,
    int limit = 20,
    int offset = 0,
  }) async {
    final json = await getJsonMap(
      '/api/thread/$threadId/revisions',
      queryParameters: <String, dynamic>{
        'pid': pid.trim(),
        if (revId != null && revId.trim().isNotEmpty) 'rev_id': revId.trim(),
        'limit': limit.clamp(1, 50),
        if (offset > 0) 'offset': offset,
      },
    );
    return PostRevisionsResponse.fromJson(json);
  }

  /// Full-thread search backed by `GET /api/search?thread_id=<tid>`,
  /// matching Web's `scope=body&sort=oldest` and active author/image filters.
  Future<SearchResponse> searchInThread(
    int threadId, {
    required String query,
    ThreadFilterState? filter,
    int? opAuthorId,
    int limit = 30,
    int offset = 0,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const SearchResponse(query: '');
    }
    final int? effectiveAuthorId = filter == null
        ? null
        : (filter.onlyOp
            ? (opAuthorId != null && opAuthorId > 0 ? opAuthorId : null)
            : (filter.authorId != null && filter.authorId! > 0
                ? filter.authorId
                : null));
    final json = await getJsonMap(
      '/api/search',
      queryParameters: <String, dynamic>{
        'q': trimmed,
        'thread_id': threadId,
        'scope': 'body',
        'sort': 'oldest',
        if (effectiveAuthorId != null) 'author_id': effectiveAuthorId,
        if (filter?.hasImages == true) 'has_images': 1,
        'limit': limit.clamp(1, 50),
        if (offset > 0) 'offset': offset,
      },
    );
    return SearchResponse.fromJson(json);
  }

  /// Mutes/follows/clears an author via the authoritative
  /// `POST /api/author-preferences/item` endpoint (BUG-1 safe).
  Future<void> setAuthorPreferenceInThread({
    required int authorId,
    required String action,
  }) async {
    await postJsonMap(
      '/api/author-preferences/item',
      body: <String, dynamic>{
        'author_id': authorId,
        'action': action,
      },
    );
  }
}

/// Parses diverse `/api/emojis` payload formats into [EmojiItem] entries.
List<EmojiItem> parseEmojiCatalog(dynamic raw) {
  final out = <EmojiItem>[];
  final seen = <String>{};

  void addItem(EmojiItem item) {
    if (item.id.isEmpty && item.code.isEmpty) return;
    if (seen.add(item.key)) {
      out.add(item);
    }
  }

  void consumeList(List<dynamic> list, {String? groupOverride}) {
    for (final entry in list) {
      if (entry is String && entry.trim().isNotEmpty) {
        final key = entry.trim();
        addItem(
          EmojiItem.fromJson(<String, dynamic>{
            'key': key,
            if (groupOverride != null) 'group': groupOverride,
          }),
        );
      } else {
        final map = jsonMap(entry);
        if (map != null) {
          final merged = groupOverride != null && map['group'] == null
              ? <String, dynamic>{...map, 'group': groupOverride}
              : map;
          addItem(EmojiItem.fromJson(merged));
        }
      }
    }
  }

  if (raw is List) {
    consumeList(raw);
    return List<EmojiItem>.unmodifiable(out);
  }

  final map = jsonMap(raw);
  if (map == null) return const <EmojiItem>[];

  final directList = map['emojis'] ?? map['items'] ?? map['list'];
  if (directList is List) {
    consumeList(directList);
  }

  final groups = map['groups'] ?? map['categories'];
  if (groups is List) {
    for (final g in groups) {
      final gm = jsonMap(g);
      if (gm == null) continue;
      final groupLabel = jsonString(gm['label'] ?? gm['name'] ?? gm['title']);
      final items = jsonList(gm['items'] ?? gm['emojis']);
      consumeList(items, groupOverride: groupLabel);
    }
  } else if (groups is Map) {
    for (final entry in groups.entries) {
      final label = entry.key.toString();
      consumeList(jsonList(entry.value), groupOverride: label);
    }
  }

  return List<EmojiItem>.unmodifiable(out);
}
