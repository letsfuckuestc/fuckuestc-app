import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

import '../auth/oauth_service.dart';
import '../config/app_config.dart';
import '../models/feed_models.dart';
import '../models/json_helpers.dart';
import '../models/thread_models.dart';
import '../models/user_models.dart';
import 'log_redactor.dart';
import 'proxy_router.dart';

/// Structured error raised by [FuckUestcClient] (Client 1).
class FuckUestcApiException implements Exception {
  const FuckUestcApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.retryAfterSeconds,
    this.isTransient = false,
  });

  final int statusCode;
  final String code;
  final String message;
  final int? retryAfterSeconds;
  final bool isTransient;

  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;
  bool get isNotFound => statusCode == 404;
  bool get isRateLimited => statusCode == 429;

  @override
  String toString() => 'FuckUestcApiException($statusCode $code): $message';
}

/// Paginated response from `GET /api/bookmarks/list`.
@immutable
class BookmarksListResponse {
  const BookmarksListResponse({
    required this.page,
    required this.perPage,
    required this.total,
    required this.totalPages,
    required this.hasMore,
    required this.allBookmarksTotal,
    required this.userTags,
    required this.items,
  });

  final int page;
  final int perPage;
  final int total;
  final int totalPages;
  final bool hasMore;
  final int allBookmarksTotal;
  final List<BookmarkTagCount> userTags;
  final List<BookmarkItem> items;

  factory BookmarksListResponse.fromJson(Map<String, dynamic> json) {
    final items = jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(BookmarkItem.fromJson)
        .toList(growable: false);
    final tags = jsonList(json['user_tags'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(BookmarkTagCount.fromJson)
        .toList(growable: false);
    return BookmarksListResponse(
      page: jsonIntOr(json['page'], 1),
      perPage: jsonIntOr(json['per_page'], 20),
      total: jsonIntOr(json['total'], items.length),
      totalPages: jsonIntOr(json['total_pages'], 1),
      hasMore: jsonBool(json['has_more']),
      allBookmarksTotal: jsonIntOr(
        json['all_bookmarks_total'],
        jsonIntOr(json['total'], items.length),
      ),
      userTags: tags,
      items: items,
    );
  }
}

/// Paginated response from `GET /api/history/list`.
@immutable
class HistoryListResponse {
  const HistoryListResponse({
    required this.filter,
    required this.sort,
    required this.page,
    required this.perPage,
    required this.total,
    required this.totalPages,
    required this.hasMore,
    required this.allHistoryTotal,
    required this.updatedHistoryTotal,
    required this.items,
  });

  final String filter;
  final String sort;
  final int page;
  final int perPage;
  final int total;
  final int totalPages;
  final bool hasMore;
  final int allHistoryTotal;
  final int updatedHistoryTotal;
  final List<HistoryItem> items;

  factory HistoryListResponse.fromJson(Map<String, dynamic> json) {
    final items = jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HistoryItem.fromJson)
        .toList(growable: false);
    return HistoryListResponse(
      filter: jsonStringOr(json['filter'], 'all'),
      sort: jsonStringOr(json['sort'], 'recent'),
      page: jsonIntOr(json['page'], 1),
      perPage: jsonIntOr(json['per_page'], 20),
      total: jsonIntOr(json['total'], items.length),
      totalPages: jsonIntOr(json['total_pages'], 1),
      hasMore: jsonBool(json['has_more']),
      allHistoryTotal: jsonIntOr(
        json['all_history_total'],
        jsonIntOr(json['total'], items.length),
      ),
      updatedHistoryTotal: jsonIntOr(json['updated_history_total'], 0),
      items: items,
    );
  }
}

/// Response from `GET /api/authors/<uid>`.
@immutable
class AuthorDetailResponse {
  const AuthorDetailResponse({
    required this.tab,
    required this.author,
    required this.page,
    required this.perPage,
    required this.total,
    required this.totalPages,
    required this.hasMore,
    this.threads = const <FeedCardItem>[],
    this.posts = const <AuthorPostItem>[],
  });

  final String tab;
  final AuthorProfile author;
  final int page;
  final int perPage;
  final int total;
  final int totalPages;
  final bool hasMore;
  final List<FeedCardItem> threads;
  final List<AuthorPostItem> posts;

  factory AuthorDetailResponse.fromJson(Map<String, dynamic> json) {
    final tab = jsonStringOr(json['tab'], 'threads');
    final authorMap = jsonMap(json['author']) ?? const <String, dynamic>{};
    final statsMap = jsonMap(json['stats']);
    final rawItems = jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);
    return AuthorDetailResponse(
      tab: tab,
      author: AuthorProfile.fromJson(authorMap, stats: statsMap),
      page: jsonIntOr(json['page'], 1),
      perPage: jsonIntOr(json['per_page'], 20),
      total: jsonIntOr(json['total'], rawItems.length),
      totalPages: jsonIntOr(json['total_pages'], 1),
      hasMore: jsonBool(json['has_more']),
      threads: tab == 'threads'
          ? rawItems.map(FeedCardItem.fromJson).toList(growable: false)
          : const <FeedCardItem>[],
      posts: tab == 'posts'
          ? rawItems.map(AuthorPostItem.fromJson).toList(growable: false)
          : const <AuthorPostItem>[],
    );
  }
}

/// Client 1 (`FuckUESTCApiClient`): strictly isolated HTTP stack for
/// `bbs.fuckuestc.com` and `account.fuckuestc.com` using OAuth 2.0 Bearer auth
/// with automatic singleflight 401 refresh-once retry.
///
/// NEVER receives or transmits Qingshuihepan cookies or upstream credentials.
class FuckUestcClient {
  FuckUestcClient({
    required this.config,
    required this.oauthService,
    ProxyEndpointConfig proxyConfig = ProxyEndpointConfig.system,
    Dio? dio,
    void Function(String line)? logSink,
  }) : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: config.normalizedBbsOrigin,
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 25),
                headers: <String, String>{
                  'Accept': 'application/json',
                  'User-Agent': config.userAgent,
                },
                validateStatus: (status) => status != null && status < 600,
              ),
            ) {
    if (dio == null) {
      ProxyRouter.applyToDio(_dio, proxyConfig);
    }
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          options.headers['User-Agent'] = config.userAgent;
          if (options.extra['skipAuth'] != true) {
            try {
              final token = await oauthService.getValidAccessToken();
              if (token != null && token.isNotEmpty) {
                options.headers['Authorization'] = 'Bearer $token';
              }
            } on OAuthRefreshExpiredException {
              // Proceed unauthenticated so caller observes 401 / re-login prompt.
            }
          }
          handler.next(options);
        },
        onResponse: (response, handler) async {
          final isUnauthorized = response.statusCode == 401;
          final alreadyRetried = response.requestOptions.extra['_retried401'] == true;
          final skipAuth = response.requestOptions.extra['skipAuth'] == true;
          if (isUnauthorized && !alreadyRetried && !skipAuth) {
            try {
              final fresh =
                  await oauthService.getValidAccessToken(forceRefresh: true);
              if (fresh != null && fresh.isNotEmpty) {
                final retryOpts = response.requestOptions;
                retryOpts.extra['_retried401'] = true;
                retryOpts.headers['Authorization'] = 'Bearer $fresh';
                final retryResp = await _dio.fetch<dynamic>(retryOpts);
                handler.resolve(retryResp);
                return;
              }
            } catch (_) {
              // Fall through to return original 401 response.
            }
          }
          handler.next(response);
        },
      ),
    );
    if (logSink != null) {
      _dio.interceptors.add(RedactingLogInterceptor(sink: logSink));
    }
  }

  final AppConfig config;
  final OAuthService oauthService;
  final Dio _dio;

  /// Updates Client 1's proxy routing independently of Client 2.
  void updateProxyConfig(ProxyEndpointConfig proxyConfig) {
    ProxyRouter.applyToDio(_dio, proxyConfig);
  }

  /// Builds Bearer headers for authenticated media requests (`/avatar/*`,
  /// `/attachment-preview/*`, `/attachment/*`).
  Future<Map<String, String>> buildMediaAuthHeaders() async {
    final headers = <String, String>{'User-Agent': config.userAgent};
    try {
      final token = await oauthService.getValidAccessToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    } catch (_) {
      // Unauthenticated fallback.
    }
    return headers;
  }

  /// `GET /api/app/bootstrap`
  Future<AppBootstrap> fetchBootstrap() async {
    final json = await _getJsonMap('/api/app/bootstrap');
    return AppBootstrap.fromJson(json);
  }

  /// `GET /api/feed/for-you`
  Future<FeedPageResponse> fetchForYouFeed({
    int page = 1,
    int limit = 20,
    String? topic,
    bool? unreadOnly,
    int? hideMask,
    int? styleGuardMask,
    String? styleLens,
  }) async {
    final json = await _getJsonMap(
      '/api/feed/for-you',
      queryParameters: _cleanQuery(<String, dynamic>{
        'page': page,
        'limit': limit.clamp(1, 50),
        'topic': topic,
        'unread_only': unreadOnly == null ? null : (unreadOnly ? 1 : 0),
        'hide_mask': hideMask,
        'style_guard_mask': styleGuardMask,
        'style_lens': styleLens,
      }),
    );
    return FeedPageResponse.fromJson(json);
  }

  /// `GET /api/feed/quality`
  Future<FeedPageResponse> fetchQualityFeed({
    int page = 1,
    int limit = 20,
    String? topic,
  }) async {
    final json = await _getJsonMap(
      '/api/feed/quality',
      queryParameters: _cleanQuery(<String, dynamic>{
        'page': page,
        'limit': limit.clamp(1, 50),
        'topic': topic,
      }),
    );
    return FeedPageResponse.fromJson(json);
  }

  /// `GET /api/latest?rich=1` (also covers `scope=following` and single `forum_id`).
  Future<FeedPageResponse> fetchLatestFeed({
    int page = 1,
    int limit = 20,
    int? forumId,
    String sort = 'latest',
    String scope = 'all',
    String? topic,
    bool? unreadOnly,
    int? hideMask,
    int? styleGuardMask,
    String? styleLens,
  }) async {
    final json = await _getJsonMap(
      '/api/latest',
      queryParameters: _cleanQuery(<String, dynamic>{
        'rich': 1,
        'page': page,
        'limit': limit.clamp(1, 50),
        'forum_id': forumId,
        'sort': sort,
        'scope': scope,
        'topic': topic,
        'unread_only': unreadOnly == null ? null : (unreadOnly ? 1 : 0),
        'hide_mask': hideMask,
        'style_guard_mask': styleGuardMask,
        'style_lens': styleLens,
      }),
    );
    return FeedPageResponse.fromJson(json);
  }

  /// Convenience shortcut for the "Following" tab (`GET /api/latest?rich=1&scope=following`).
  Future<FeedPageResponse> fetchFollowingFeed({
    int page = 1,
    int limit = 20,
    String sort = 'latest',
  }) {
    return fetchLatestFeed(
      page: page,
      limit: limit,
      sort: sort,
      scope: 'following',
    );
  }

  /// `GET /api/hot?window=now|24h|7d`
  Future<List<HotThreadItem>> fetchHotlist({String window = 'now'}) async {
    final raw = await _getRawJson(
      '/api/hot',
      queryParameters: <String, dynamic>{'window': window},
    );
    final list = raw is List ? raw : jsonList(jsonMap(raw)?['items']);
    return list
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HotThreadItem.fromJson)
        .toList(growable: false);
  }

  /// `GET /api/forums`
  Future<List<ForumItem>> fetchForums({int limit = 100, int offset = 0}) async {
    final raw = await _getRawJson(
      '/api/forums',
      queryParameters: <String, dynamic>{'limit': limit, 'offset': offset},
    );
    final list = raw is List
        ? raw
        : jsonList(jsonMap(raw)?['forums'] ?? jsonMap(raw)?['items']);
    return list
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(ForumItem.fromJson)
        .toList(growable: false);
  }

  /// `GET /api/threads/<tid>?rich=1`
  Future<ThreadDetailResponse> fetchThreadDetail(
    int threadId, {
    int page = 1,
    int pageSize = 20,
    bool onlyOp = false,
    int? authorId,
    String order = 'asc',
    bool hasImages = false,
    bool summary = false,
  }) async {
    final json = await _getJsonMap(
      '/api/threads/$threadId',
      queryParameters: _cleanQuery(<String, dynamic>{
        'rich': 1,
        'page': page,
        'page_size': pageSize.clamp(1, 50),
        if (onlyOp) 'only_op': 1,
        'author_id': authorId,
        'order': order,
        if (hasImages) 'has_images': 1,
        if (summary) 'summary': 1,
      }),
    );
    return ThreadDetailResponse.fromJson(json);
  }

  /// `GET /api/bbs/thread/<tid>/reactions`
  Future<ThreadReactionsResponse> fetchThreadReactions(
    int threadId, {
    int page = 1,
    bool refresh = false,
    List<String>? pids,
  }) async {
    final json = await _getJsonMap(
      '/api/bbs/thread/$threadId/reactions',
      queryParameters: _cleanQuery(<String, dynamic>{
        'page': page,
        'refresh': refresh ? 1 : 0,
        if (pids != null && pids.isNotEmpty) 'pids': pids.join(','),
      }),
    );
    return ThreadReactionsResponse.fromJson(json);
  }

  /// `GET /api/thread/<tid>/post?pid=...` — used for cross-page quote expansion.
  Future<PostItem?> fetchThreadPost(int threadId, String sourcePostId) async {
    final json = await _getJsonMap(
      '/api/thread/$threadId/post',
      queryParameters: <String, dynamic>{'pid': sourcePostId},
    );
    final postMap = jsonMap(json['post']) ?? json;
    if (jsonStringOr(postMap['source_post_id'] ?? postMap['pid']).isEmpty) {
      return null;
    }
    return PostItem.fromJson(postMap);
  }

  /// `GET /api/search` (37.9M-post Rust Tantivy search)
  Future<SearchResponse> search({
    String query = '',
    String scope = 'all',
    String? author,
    int? authorId,
    int? forumId,
    List<int>? excludeForumIds,
    int? threadId,
    String? after,
    String? before,
    bool hasImages = false,
    bool hasAttachments = false,
    String sort = 'newest',
    String groupBy = 'none',
    int limit = 20,
    int offset = 0,
  }) async {
    final json = await _getJsonMap(
      '/api/search',
      queryParameters: _cleanQuery(<String, dynamic>{
        'q': query,
        'scope': scope,
        'author': author,
        'author_id': authorId,
        'forum_id': forumId,
        if (excludeForumIds != null && excludeForumIds.isNotEmpty)
          'exclude_forum_ids': excludeForumIds.join(','),
        'thread_id': threadId,
        'after': after,
        'before': before,
        if (hasImages) 'has_images': 1,
        if (hasAttachments) 'has_attachments': 1,
        'sort': sort,
        'group_by': groupBy,
        'limit': limit.clamp(1, 50),
        'offset': offset,
      }),
    );
    return SearchResponse.fromJson(json);
  }

  /// `GET /api/search/suggest`
  Future<List<SearchSuggestItem>> searchSuggest(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <SearchSuggestItem>[];
    final raw = await _getRawJson(
      '/api/search/suggest',
      queryParameters: <String, dynamic>{'q': trimmed},
    );
    final list = raw is List
        ? raw
        : jsonList(
            jsonMap(raw)?['suggestions'] ??
                jsonMap(raw)?['items'] ??
                jsonMap(raw)?['results'],
          );
    return list
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(SearchSuggestItem.fromJson)
        .toList(growable: false);
  }

  /// `GET /api/bookmarks/list`
  Future<BookmarksListResponse> fetchBookmarks({
    String? tag,
    String? query,
    String sort = 'recent',
    bool? pinned,
    int page = 1,
    int perPage = 20,
  }) async {
    final json = await _getJsonMap(
      '/api/bookmarks/list',
      queryParameters: _cleanQuery(<String, dynamic>{
        'tag': tag,
        'q': query,
        'sort': sort,
        if (pinned != null) 'pinned': pinned ? 1 : 0,
        'page': page,
        'per_page': perPage.clamp(1, 50),
      }),
    );
    return BookmarksListResponse.fromJson(json);
  }

  /// `POST /api/bookmarks/toggle`
  Future<bool> toggleBookmark({
    required int threadId,
    String? sourcePostId,
  }) async {
    final json = await _postJsonMap(
      '/api/bookmarks/toggle',
      body: <String, dynamic>{
        'thread_id': threadId,
        if (sourcePostId != null && sourcePostId.isNotEmpty)
          'source_post_id': sourcePostId,
      },
    );
    return jsonBool(json['bookmarked'] ?? json['active']);
  }

  /// `POST /api/bookmarks/meta`
  Future<void> updateBookmarkMeta({
    required int threadId,
    String? sourcePostId,
    String? note,
    bool? pinned,
    List<String>? tags,
  }) async {
    await _postJsonMap(
      '/api/bookmarks/meta',
      body: <String, dynamic>{
        'thread_id': threadId,
        if (sourcePostId != null && sourcePostId.isNotEmpty)
          'source_post_id': sourcePostId,
        if (note != null) 'note': note,
        if (pinned != null) 'pinned': pinned,
        if (tags != null) 'tags': tags,
      },
    );
  }

  /// `GET /api/history/list`
  Future<HistoryListResponse> fetchHistory({
    String filter = 'all',
    String sort = 'recent',
    int page = 1,
    int perPage = 20,
  }) async {
    final json = await _getJsonMap(
      '/api/history/list',
      queryParameters: _cleanQuery(<String, dynamic>{
        'filter': filter,
        'sort': sort,
        'page': page,
        'per_page': perPage.clamp(1, 50),
      }),
    );
    return HistoryListResponse.fromJson(json);
  }

  /// `POST /api/read-progress/sync`
  Future<void> syncReadProgress({
    required int threadId,
    required int lastFloor,
    int? lastPage,
  }) async {
    await _postJsonMap(
      '/api/read-progress/sync',
      body: <String, dynamic>{
        'thread_id': threadId,
        'last_floor': lastFloor,
        if (lastPage != null) 'last_page': lastPage,
      },
    );
  }

  /// `GET /api/bbs/likes`
  Future<PaginatedList<LikedPostItem>> fetchLikes({
    int page = 1,
    int perPage = 20,
  }) async {
    final json = await _getJsonMap(
      '/api/bbs/likes',
      queryParameters: <String, dynamic>{
        'page': page,
        'per_page': perPage.clamp(1, 50),
      },
    );
    final items = jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(LikedPostItem.fromJson)
        .toList(growable: false);
    final total = jsonIntOr(json['total'], items.length);
    final resolvedPerPage = jsonIntOr(json['per_page'], perPage);
    final totalPages = resolvedPerPage > 0
        ? ((total + resolvedPerPage - 1) ~/ resolvedPerPage).clamp(1, 99999)
        : 1;
    return PaginatedList<LikedPostItem>(
      items: items,
      page: jsonIntOr(json['page'], page),
      perPage: resolvedPerPage,
      total: total,
      totalPages: totalPages,
      hasMore: jsonBool(json['has_more']),
    );
  }

  /// `GET /api/authors/<uid>`
  Future<AuthorDetailResponse> fetchAuthorProfile(
    int uid, {
    String tab = 'threads',
    int? forumId,
    String sort = 'latest',
    int page = 1,
    int perPage = 20,
  }) async {
    final json = await _getJsonMap(
      '/api/authors/$uid',
      queryParameters: _cleanQuery(<String, dynamic>{
        'tab': tab,
        'forum_id': forumId,
        'sort': sort,
        'page': page,
        'per_page': perPage.clamp(1, 50),
      }),
    );
    return AuthorDetailResponse.fromJson(json);
  }

  /// `POST /api/author-preferences/state`
  Future<void> updateAuthorPreference({
    required int authorId,
    required String action,
  }) async {
    await _postJsonMap(
      '/api/author-preferences/state',
      body: <String, dynamic>{
        'author_id': authorId,
        'action': action,
      },
    );
  }

  /// `POST /api/forum-preferences/state`
  Future<void> updateForumPreference({
    required int forumId,
    required String action,
  }) async {
    await _postJsonMap(
      '/api/forum-preferences/state',
      body: <String, dynamic>{
        'forum_id': forumId,
        'action': action,
      },
    );
  }

  /// `POST /api/feed/not-interested`
  Future<void> markNotInterested({
    required int threadId,
    String? reason,
  }) async {
    await _postJsonMap(
      '/api/feed/not-interested',
      body: <String, dynamic>{
        'thread_id': threadId,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
  }

  /// `POST /api/bbs/reactions/sync` — silent bookkeeping after a direct Hepan
  /// reaction write succeeds on the user's device. NEVER touches upstream!
  Future<void> syncReaction({
    required int threadId,
    required String sourcePostId,
    required String? reaction,
    int? supportCount,
    int? opposeCount,
  }) async {
    final body = <String, dynamic>{
      'thread_id': threadId,
      'source_post_id': sourcePostId,
      'reaction': reaction,
      if (supportCount != null) 'support_count': supportCount.clamp(0, 1000000),
      if (opposeCount != null) 'oppose_count': opposeCount.clamp(0, 1000000),
    };
    await _postJsonMap('/api/bbs/reactions/sync', body: body);
  }

  Future<Map<String, dynamic>> _getJsonMap(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final raw = await _getRawJson(path, queryParameters: queryParameters);
    final map = jsonMap(raw);
    if (map == null) {
      throw const FuckUestcApiException(
        statusCode: 502,
        code: 'INVALID_JSON',
        message: '服务端返回了非预期的 JSON 对象。',
      );
    }
    return map;
  }

  Future<dynamic> _getRawJson(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        path,
        queryParameters: queryParameters,
      );
      return _unwrapResponse(response);
    } on DioException catch (err) {
      throw _fromDioException(err);
    }
  }

  Future<Map<String, dynamic>> _postJsonMap(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    try {
      final response = await _dio.post<dynamic>(
        path,
        data: body ?? const <String, dynamic>{},
        options: Options(contentType: Headers.jsonContentType),
      );
      final raw = _unwrapResponse(response);
      return jsonMap(raw) ?? const <String, dynamic>{};
    } on DioException catch (err) {
      throw _fromDioException(err);
    }
  }

  dynamic _unwrapResponse(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    final decoded = _decodeBody(response.data);
    if (status >= 200 && status < 300) {
      return decoded;
    }

    final map = jsonMap(decoded);
    String code = 'HTTP_$status';
    String message = '请求失败（HTTP $status）';
    if (map != null) {
      final rawErr = map['error'];
      if (rawErr is Map) {
        final errMap = jsonMap(rawErr);
        code = jsonString(errMap?['code']) ?? code;
        message = jsonString(errMap?['message']) ?? message;
      } else if (rawErr is String && rawErr.isNotEmpty) {
        code = rawErr;
      }
      code = jsonString(map['code']) ?? code;
      message = jsonString(map['message']) ??
          jsonString(map['error_description']) ??
          message;
    }
    final retryAfter =
        int.tryParse(response.headers.value('retry-after') ?? '');

    throw FuckUestcApiException(
      statusCode: status,
      code: code.toUpperCase(),
      message: message,
      retryAfterSeconds: retryAfter,
      isTransient: status >= 500 || status == 429 || status == 408,
    );
  }

  dynamic _decodeBody(Object? raw) {
    if (raw == null) return null;
    if (raw is Map || raw is List) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        return jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    return raw;
  }

  FuckUestcApiException _fromDioException(DioException err) {
    final status = err.response?.statusCode ?? 0;
    if (status > 0 && err.response != null) {
      try {
        _unwrapResponse(err.response!);
      } on FuckUestcApiException catch (apiErr) {
        return apiErr;
      }
    }
    return FuckUestcApiException(
      statusCode: status,
      code: 'NETWORK_ERROR',
      message: '无法连接到 FuckUESTC 服务，请检查网络或代理设置。',
      isTransient: true,
    );
  }

  static Map<String, dynamic> _cleanQuery(Map<String, dynamic> input) {
    final out = <String, dynamic>{};
    for (final entry in input.entries) {
      final value = entry.value;
      if (value == null) continue;
      if (value is String && value.trim().isEmpty) continue;
      out[entry.key] = value;
    }
    return out;
  }
}
