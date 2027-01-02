import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

import '../auth/oauth_service.dart';
import '../config/app_build_info.dart';
import '../config/app_config.dart';
import '../models/feed_models.dart';
import '../models/json_helpers.dart';
import '../models/notifications_uptime_models.dart';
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
  bool get isUpgradeRequired => statusCode == 426;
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

/// Response from `GET /api/goto/<pid>`.
@immutable
class GotoPostResolution {
  const GotoPostResolution({
    required this.threadId,
    required this.postId,
    this.sequenceNo,
    this.page,
    this.archived = false,
    this.localUrl = '',
    this.sourceUrl = '',
  });

  final int threadId;
  final String postId;
  final int? sequenceNo;
  final int? page;
  final bool archived;
  final String localUrl;
  final String sourceUrl;

  factory GotoPostResolution.fromJson(
    Map<String, dynamic> json, {
    String fallbackPid = '',
  }) {
    final pid =
        jsonStringOr(json['post_id'] ?? json['pid'], fallbackPid).trim();
    return GotoPostResolution(
      threadId: jsonIntOr(json['thread_id'] ?? json['tid'], 0),
      postId: pid,
      sequenceNo: jsonInt(json['sequence_no'] ?? json['position']),
      page: jsonInt(json['page']),
      archived: jsonBool(json['archived']),
      localUrl: jsonStringOr(json['local_url']),
      sourceUrl: jsonStringOr(json['source_url']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is GotoPostResolution &&
            other.threadId == threadId &&
            other.postId == postId &&
            other.sequenceNo == sequenceNo &&
            other.page == page &&
            other.archived == archived &&
            other.localUrl == localUrl &&
            other.sourceUrl == sourceUrl);
  }

  @override
  int get hashCode => Object.hash(
        threadId,
        postId,
        sequenceNo,
        page,
        archived,
        localUrl,
        sourceUrl,
      );

  @override
  String toString() =>
      'GotoPostResolution(threadId: $threadId, postId: $postId, sequenceNo: $sequenceNo, page: $page, archived: $archived)';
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
    this.appBuildDate = kAppReleaseDate,
    void Function(AppUpdatePolicy policy)? onForceUpdateRequired,
  })  : _onForceUpdateRequired = onForceUpdateRequired,
        _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: config.normalizedBbsOrigin,
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 25),
                headers: <String, String>{
                  'Accept': 'application/json',
                  'User-Agent': config.userAgent,
                  'X-Fuckuestc-App-Version': config.appVersion,
                  'X-Fuckuestc-App-Build-Date': appBuildDate,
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
          options.headers['X-Fuckuestc-App-Version'] = config.appVersion;
          options.headers['X-Fuckuestc-App-Build-Date'] = appBuildDate;
          if (options.extra['skipAuth'] != true) {
            options.extra['_sessionGen'] = oauthService.sessionGeneration;
            try {
              final token = await oauthService.getValidAccessToken();
              if (token != null && token.isNotEmpty) {
                options.headers['Authorization'] = 'Bearer $token';
              }
            } on OAuthRefreshExpiredException {
              // Proceed unauthenticated so caller observes 401 / re-login prompt.
            } on OAuthException catch (err) {
              if (err.isTransient) {
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.connectionError,
                    error: err,
                    message: err.message,
                  ),
                );
                return;
              }
            }
          }
          handler.next(options);
        },
        onResponse: (response, handler) async {
          final isUnauthorized = response.statusCode == 401;
          final alreadyRetried =
              response.requestOptions.extra['_retried401'] == true;
          final skipAuth = response.requestOptions.extra['skipAuth'] == true;
          if (isUnauthorized && !alreadyRetried && !skipAuth) {
            final reqGen = response.requestOptions.extra['_sessionGen'] as int?;
            // P1-01: Never replay a previous account's 401 request under a
            // newly signed-in account's Bearer token.
            if (reqGen != null && oauthService.sessionGeneration != reqGen) {
              handler.reject(
                DioException(
                  requestOptions: response.requestOptions,
                  type: DioExceptionType.cancel,
                  message: '登录会话已变更，已取消旧会话重试。',
                ),
              );
              return;
            }
            try {
              final rawAuth =
                  response.requestOptions.headers['Authorization']?.toString() ??
                      '';
              final sentBearer = rawAuth.startsWith('Bearer ')
                  ? rawAuth.substring(7).trim()
                  : null;
              final fresh = await oauthService.getValidAccessToken(
                forceRefresh: true,
                failedAccessToken: sentBearer,
                expectedGeneration: reqGen,
              );
              if (reqGen != null && oauthService.sessionGeneration != reqGen) {
                handler.reject(
                  DioException(
                    requestOptions: response.requestOptions,
                    type: DioExceptionType.cancel,
                    message: '登录会话已变更，已取消旧会话重试。',
                  ),
                );
                return;
              }
              if (fresh != null && fresh.isNotEmpty) {
                final retryOpts = response.requestOptions;
                retryOpts.extra['_retried401'] = true;
                retryOpts.headers['Authorization'] = 'Bearer $fresh';
                if (retryOpts.data is FormData) {
                  retryOpts.data = (retryOpts.data as FormData).clone();
                }
                final retryResp = await _dio.fetch<dynamic>(retryOpts);
                handler.resolve(retryResp);
                return;
              }
            } on OAuthRefreshExpiredException {
              // Confirmed terminal auth failure: fall through to return 401.
            } on DioException catch (err) {
              // P1-02: Preserve transient network/timeout failures instead of
              // collapsing them back into HTTP 401 (which would wipe sessions).
              handler.reject(err);
              return;
            } on OAuthException catch (err) {
              if (err.isTransient) {
                handler.reject(
                  DioException(
                    requestOptions: response.requestOptions,
                    type: DioExceptionType.connectionError,
                    error: err,
                    message: err.message,
                  ),
                );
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
  final String appBuildDate;
  final Dio _dio;
  void Function(AppUpdatePolicy policy)? _onForceUpdateRequired;

  /// Registers or clears the callback triggered immediately when any API call
  /// receives HTTP `426 APP_UPDATE_REQUIRED`.
  void setOnForceUpdateRequired(
    void Function(AppUpdatePolicy policy)? callback,
  ) {
    _onForceUpdateRequired = callback;
  }

  /// Updates Client 1's proxy routing independently of Client 2.
  void updateProxyConfig(ProxyEndpointConfig proxyConfig) {
    ProxyRouter.applyToDio(_dio, proxyConfig);
  }

  /// Builds Bearer headers for authenticated media requests (`/avatar/*`,
  /// `/attachment-preview/*`, `/attachment/*`).
  Future<Map<String, String>> buildMediaAuthHeaders() async {
    final headers = <String, String>{
      'User-Agent': config.userAgent,
      'X-Fuckuestc-App-Version': config.appVersion,
      'X-Fuckuestc-App-Build-Date': appBuildDate,
    };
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

  static const Set<String> _validSearchScopes = <String>{
    'all',
    'title',
    'body',
    'author',
    'forum',
  };

  static const Set<String> _validSearchSorts = <String>{
    'newest',
    'oldest',
    'relevance',
    'hot',
  };

  static const Set<String> _validBookmarkSorts = <String>{
    'pinned_newest',
    'newest',
    'oldest',
    'updated',
  };

  static const Set<String> _validBookmarkTypes = <String>{
    'all',
    'thread',
    'floor',
  };

  static const Set<String> _validFeedStages = <String>{
    'auto',
    'h1',
    'h2',
    'h3',
  };

  /// Normalizes client/legacy search scope values to backend-legal values:
  /// `all | title | body | author | forum` (eliminates legacy `subject`/`content`).
  static String normalizeSearchScope(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'subject') return 'title';
    if (lower == 'content') return 'body';
    if (_validSearchScopes.contains(lower)) return lower;
    return 'all';
  }

  /// Normalizes bookmark sort values to backend-legal values:
  /// `pinned_newest | newest | oldest | updated`.
  static String normalizeBookmarkSort(String raw) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'recent' || lower.isEmpty) return 'pinned_newest';
    if (_validBookmarkSorts.contains(lower)) return lower;
    return 'pinned_newest';
  }

  /// Public `GET /api/app/update-policy` (no login required).
  Future<AppUpdatePolicy> fetchAppUpdatePolicy() async {
    try {
      final response = await _dio.get<dynamic>(
        '/api/app/update-policy',
        options: Options(
          extra: const <String, dynamic>{'skipAuth': true},
        ),
      );
      final raw = _unwrapResponse(response);
      final map = jsonMap(raw);
      if (map == null) {
        throw const FuckUestcApiException(
          statusCode: 502,
          code: 'INVALID_JSON',
          message: '服务端返回了非预期的更新策略数据。',
        );
      }
      return AppUpdatePolicy.fromJson(map);
    } on DioException catch (err) {
      throw _fromDioException(err);
    }
  }

  /// `GET /api/app/bootstrap`
  Future<AppBootstrap> fetchBootstrap() async {
    final json = await getJsonMap('/api/app/bootstrap');
    return AppBootstrap.fromJson(json);
  }

  /// Fetches static feed taxonomy from `GET /api/app/bootstrap` (`taxonomy`
  /// field from backend B6), seamlessly falling back to [FeedTaxonomy.defaults].
  Future<FeedTaxonomy> fetchTaxonomy() async {
    try {
      final json = await getJsonMap('/api/app/bootstrap');
      return FeedTaxonomy.fromJson(jsonMap(json['taxonomy']));
    } catch (_) {
      return FeedTaxonomy.defaults;
    }
  }

  /// `GET /api/feed/for-you`
  Future<FeedPageResponse> fetchForYouFeed({
    int page = 1,
    int limit = 20,
    String? topic,
    int? hideMask,
    int? guardMask,
    String? lens,
    bool? showRead,
    bool? relaxSkips,
    String? stage,
    String? window,
    int? refreshEpoch,
  }) async {
    final cleanStage =
        stage != null && _validFeedStages.contains(stage.trim().toLowerCase())
            ? stage.trim().toLowerCase()
            : null;
    final json = await getJsonMap(
      '/api/feed/for-you',
      queryParameters: _cleanQuery(<String, dynamic>{
        'page': page,
        'limit': limit.clamp(1, 50),
        'topic': topic,
        'hide_mask': hideMask,
        'guard_mask': guardMask,
        'lens': lens,
        if (showRead == true) 'show_read': 1,
        if (relaxSkips == true) 'relax_skips': 1,
        'stage': cleanStage,
        'window': window,
        if (refreshEpoch != null && refreshEpoch > 0)
          'refresh_epoch': refreshEpoch,
      }),
    );
    return FeedPageResponse.fromJson(json);
  }

  /// `GET /api/feed/quality`
  Future<FeedPageResponse> fetchQualityFeed({
    int page = 1,
    int limit = 20,
    String? topic,
    String? window,
    int? hideMask,
    int? guardMask,
    String? lens,
    bool? showRead,
    bool? relaxSkips,
    String? stage,
  }) async {
    final cleanStage =
        stage != null && _validFeedStages.contains(stage.trim().toLowerCase())
            ? stage.trim().toLowerCase()
            : null;
    final json = await getJsonMap(
      '/api/feed/quality',
      queryParameters: _cleanQuery(<String, dynamic>{
        'page': page,
        'limit': limit.clamp(1, 50),
        'topic': topic,
        'window': window,
        'hide_mask': hideMask,
        'guard_mask': guardMask,
        'lens': lens,
        if (showRead == true) 'show_read': 1,
        if (relaxSkips == true) 'relax_skips': 1,
        'stage': cleanStage,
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
    int? guardMask,
    String? lens,
  }) async {
    final cleanSort = sort.trim().toLowerCase() == 'created' ? 'created' : 'latest';
    final json = await getJsonMap(
      '/api/latest',
      queryParameters: _cleanQuery(<String, dynamic>{
        'rich': 1,
        'page': page,
        'limit': limit.clamp(1, 50),
        'forum_id': forumId,
        'sort': cleanSort,
        'scope': scope,
        'topic': topic,
        if (unreadOnly == true) 'unread': 1,
        'hide_mask': hideMask,
        'guard_mask': guardMask,
        'lens': lens,
      }),
    );
    return FeedPageResponse.fromJson(json);
  }

  /// Convenience shortcut for the "Following" tab (`GET /api/latest?rich=1&scope=following`).
  Future<FeedPageResponse> fetchFollowingFeed({
    int page = 1,
    int limit = 20,
    String sort = 'latest',
    String? topic,
    bool? unreadOnly,
    int? hideMask,
    int? guardMask,
    String? lens,
  }) {
    return fetchLatestFeed(
      page: page,
      limit: limit,
      sort: sort,
      scope: 'following',
      topic: topic,
      unreadOnly: unreadOnly,
      hideMask: hideMask,
      guardMask: guardMask,
      lens: lens,
    );
  }

  /// `GET /api/hot?window=now|24h|7d`
  Future<List<HotThreadItem>> fetchHotlist({String window = 'now'}) async {
    final raw = await getRawJson(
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

  /// `GET /api/forum-preferences/state`
  Future<ForumPreferencesState> fetchForumPreferences() async {
    final json = await getJsonMap('/api/forum-preferences/state');
    return ForumPreferencesState.fromJson(json);
  }

  /// `GET /api/forums` concurrently merged with `GET /api/forum-preferences/state`
  /// so `isFavorite` and `isMuted` reflect true user preferences (BUG-7).
  Future<List<ForumItem>> fetchForums({
    int limit = 100,
    int offset = 0,
    bool mergePreferences = true,
  }) async {
    final forumsFuture = getRawJson(
      '/api/forums',
      queryParameters: <String, dynamic>{'limit': limit, 'offset': offset},
    );
    Future<ForumPreferencesState?> prefsFuture;
    if (mergePreferences) {
      prefsFuture = fetchForumPreferences().then<ForumPreferencesState?>(
        (value) => value,
        onError: (_, __) => null,
      );
    } else {
      prefsFuture = Future<ForumPreferencesState?>.value();
    }

    final raw = await forumsFuture;
    final prefs = await prefsFuture;
    final list = raw is List
        ? raw
        : jsonList(jsonMap(raw)?['forums'] ?? jsonMap(raw)?['items']);
    final favs = prefs?.favoriteSet ?? const <int>{};
    final muted = prefs?.mutedSet ?? const <int>{};
    return list
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(ForumItem.fromJson)
        .map(
          (f) => prefs == null
              ? f
              : f.copyWith(
                  isFavorite: favs.contains(f.forumId),
                  isMuted: muted.contains(f.forumId),
                ),
        )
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
    final json = await getJsonMap(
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
    final json = await getJsonMap(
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
    final json = await getJsonMap(
      '/api/thread/$threadId/post',
      queryParameters: <String, dynamic>{'pid': sourcePostId},
    );
    final postMap = jsonMap(json['post']) ?? json;
    if (jsonStringOr(postMap['source_post_id'] ?? postMap['pid']).isEmpty) {
      return null;
    }
    return PostItem.fromJson(postMap);
  }

  /// `GET /api/goto/<pid>` — resolves a Hepan post ID (`pid`) to its parent
  /// thread and archive location. Returns `null` on 404 or invalid `pid`.
  Future<GotoPostResolution?> resolveGotoPost(String pid) async {
    final cleanPid = pid.trim();
    if (cleanPid.isEmpty || !RegExp(r'^[1-9]\d{0,17}$').hasMatch(cleanPid)) {
      return null;
    }
    try {
      final json = await getJsonMap('/api/goto/$cleanPid');
      if (json['ok'] == false) return null;
      final res = GotoPostResolution.fromJson(json, fallbackPid: cleanPid);
      if (res.threadId <= 0) return null;
      return res;
    } on FuckUestcApiException catch (err) {
      if (err.isNotFound || err.statusCode == 400) {
        return null;
      }
      rethrow;
    }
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
    final cleanScope = normalizeSearchScope(scope);
    final lowerSort = sort.trim().toLowerCase();
    final cleanSort =
        _validSearchSorts.contains(lowerSort) ? lowerSort : 'newest';
    final cleanGroupBy =
        groupBy.trim().toLowerCase() == 'thread' ? 'thread' : 'none';
    final json = await getJsonMap(
      '/api/search',
      queryParameters: _cleanQuery(<String, dynamic>{
        'q': query,
        'scope': cleanScope,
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
        'sort': cleanSort,
        'group_by': cleanGroupBy,
        'limit': limit.clamp(1, 50),
        'offset': offset,
      }),
    );
    return SearchResponse.fromJson(json);
  }

  /// `GET /api/search/suggest` — parses both backend `{authors, forums}`
  /// payloads and flat `{suggestions|items|results}` lists.
  Future<List<SearchSuggestItem>> fetchSearchSuggest(
    String q, {
    String kind = 'all',
    int limit = 8,
  }) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) return const <SearchSuggestItem>[];
    final cleanKind =
        const <String>{'all', 'author', 'forum'}.contains(kind) ? kind : 'all';
    final raw = await getRawJson(
      '/api/search/suggest',
      queryParameters: <String, dynamic>{
        'q': trimmed,
        'kind': cleanKind,
        'limit': limit.clamp(1, 10),
      },
    );

    if (raw is List) {
      return raw
          .map(jsonMap)
          .whereType<Map<String, dynamic>>()
          .map(SearchSuggestItem.fromJson)
          .where((s) => s.text.isNotEmpty)
          .toList(growable: false);
    }

    final map = jsonMap(raw);
    if (map == null) return const <SearchSuggestItem>[];

    final out = <SearchSuggestItem>[];
    for (final rawForum in jsonList(map['forums'])) {
      final fm = jsonMap(rawForum);
      if (fm == null) continue;
      final name = jsonStringOr(fm['forum_name'] ?? fm['name'] ?? fm['label']);
      if (name.isEmpty) continue;
      final count = jsonInt(fm['thread_count'] ?? fm['count']);
      out.add(
        SearchSuggestItem(
          text: name,
          kind: 'forum',
          forumId: jsonInt(fm['forum_id'] ?? fm['id']),
          subtitle: count != null ? '版面 · $count 帖' : '版面',
        ),
      );
    }
    for (final rawAuthor in jsonList(map['authors'])) {
      final am = jsonMap(rawAuthor);
      if (am == null) continue;
      final name =
          jsonStringOr(am['author'] ?? am['username'] ?? am['name']);
      if (name.isEmpty) continue;
      final posts = jsonInt(am['post_count'] ?? am['count']);
      out.add(
        SearchSuggestItem(
          text: name,
          kind: 'author',
          authorId: jsonInt(am['author_id'] ?? am['uid']),
          subtitle: posts != null ? '作者 · $posts 帖' : '作者',
        ),
      );
    }
    if (out.isNotEmpty) return out;

    final flat = jsonList(
      map['suggestions'] ?? map['items'] ?? map['results'],
    );
    return flat
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(SearchSuggestItem.fromJson)
        .where((s) => s.text.isNotEmpty)
        .toList(growable: false);
  }

  /// Backward-compatible alias for [fetchSearchSuggest].
  Future<List<SearchSuggestItem>> searchSuggest(String query) =>
      fetchSearchSuggest(query);

  /// `GET /api/saved-searches/state`
  Future<List<SavedSearchItem>> fetchSavedSearches() async {
    final json = await getJsonMap('/api/saved-searches/state');
    return jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(SavedSearchItem.fromJson)
        .toList(growable: false);
  }

  /// `POST /api/saved-searches/item` (`action: "save"`)
  Future<List<SavedSearchItem>> saveSearch({
    required String query,
    String? name,
    String scope = 'all',
    String sort = 'newest',
    int? forumId,
    String? forumLabel,
    int? threadId,
    String? author,
    int? authorId,
    String? after,
    String? before,
    bool hasImages = false,
    bool hasAttachments = false,
  }) async {
    final cleanScope = normalizeSearchScope(scope);
    final lowerSort = sort.trim().toLowerCase();
    final cleanSort =
        _validSearchSorts.contains(lowerSort) ? lowerSort : 'newest';
    final json = await postJsonMap(
      '/api/saved-searches/item',
      body: <String, dynamic>{
        'action': 'save',
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        'q': query.trim(),
        'scope': cleanScope,
        'sort': cleanSort,
        if (forumId != null && forumId > 0) 'forum_id': forumId,
        if (forumLabel != null && forumLabel.trim().isNotEmpty)
          'forum_label': forumLabel.trim(),
        if (threadId != null && threadId > 0) 'thread_id': threadId,
        if (author != null && author.trim().isNotEmpty)
          'author': author.trim(),
        if (authorId != null && authorId > 0) 'author_id': authorId,
        if (after != null && after.trim().isNotEmpty)
          'after_date': after.trim(),
        if (before != null && before.trim().isNotEmpty)
          'before_date': before.trim(),
        'has_images': hasImages,
        'has_attachments': hasAttachments,
      },
    );
    return jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(SavedSearchItem.fromJson)
        .toList(growable: false);
  }

  /// `POST /api/saved-searches/item` (`action: "delete"`)
  Future<List<SavedSearchItem>> deleteSavedSearch({
    int? id,
    String? canonicalKey,
  }) async {
    final json = await postJsonMap(
      '/api/saved-searches/item',
      body: <String, dynamic>{
        'action': 'delete',
        if (id != null && id > 0) 'id': id,
        if (canonicalKey != null && canonicalKey.trim().isNotEmpty)
          'canonical_key': canonicalKey.trim(),
      },
    );
    return jsonList(json['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(SavedSearchItem.fromJson)
        .toList(growable: false);
  }

  /// `GET /api/bookmarks/list` (BUG-7 fixed: default `pinned_newest` + `type`)
  Future<BookmarksListResponse> fetchBookmarks({
    String? tag,
    String? query,
    String sort = 'pinned_newest',
    String type = 'all',
    bool? pinned,
    int page = 1,
    int perPage = 20,
  }) async {
    final cleanSort = normalizeBookmarkSort(sort);
    final lowerType = type.trim().toLowerCase();
    final cleanType =
        _validBookmarkTypes.contains(lowerType) ? lowerType : 'all';
    final json = await getJsonMap(
      '/api/bookmarks/list',
      queryParameters: _cleanQuery(<String, dynamic>{
        'tag': tag,
        'q': query,
        'sort': cleanSort,
        'type': cleanType,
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
    final json = await postJsonMap(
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
    await postJsonMap(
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
    final json = await getJsonMap(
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

  /// `POST /api/read-progress/sync` (wraps payload in `entries` with full
  /// Web-parity fields: `last_read_ts`, `total_posts`, `last_read_reply_count`,
  /// and `updated_at` so threads opened in the App never stay stuck on
  /// "有新回复" / false unread reply counts).
  ///
  /// Returns the server-reported `accepted` entry count.
  Future<int> syncReadProgress({
    required int threadId,
    required int lastFloor,
    int? lastPage,
    int? lastReadTs,
    int? totalPosts,
    int? lastReadReplyCount,
    int? updatedAt,
  }) async {
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final effectiveUpdatedAt =
        (updatedAt != null && updatedAt > 0) ? updatedAt : nowSec;
    final effectiveLastReadTs =
        (lastReadTs != null && lastReadTs > 0) ? lastReadTs : effectiveUpdatedAt;
    final resp = await postJsonMap(
      '/api/read-progress/sync',
      body: <String, dynamic>{
        'entries': <Map<String, dynamic>>[
          <String, dynamic>{
            'thread_id': threadId,
            'last_floor': lastFloor,
            if (lastPage != null && lastPage > 0) 'last_page': lastPage,
            'last_read_ts': effectiveLastReadTs,
            if (totalPosts != null && totalPosts > 0) 'total_posts': totalPosts,
            if (lastReadReplyCount != null && lastReadReplyCount >= 0)
              'last_read_reply_count': lastReadReplyCount,
            'updated_at': effectiveUpdatedAt,
          },
        ],
      },
    );
    return jsonIntOr(resp['accepted'], 0);
  }

  /// `POST /api/read-progress/dismiss` — mark all threads (or one forum) as read
  /// or undo using `undo: true` (and optional `beforeTs` watermark).
  Future<ReadProgressDismissResult> dismissReadProgress({
    int? forumId,
    bool undo = false,
    int? beforeTs,
  }) async {
    final scope = (forumId != null && forumId > 0) ? 'forum:$forumId' : 'all';
    final json = await postJsonMap(
      '/api/read-progress/dismiss',
      body: <String, dynamic>{
        'scope': scope,
        if (beforeTs != null) 'before_ts': beforeTs,
        if (undo) 'undo': true,
      },
    );
    return ReadProgressDismissResult.fromJson(json);
  }

  /// `POST /api/feed/impressions` — batch-reports viewed feed cards (max 50).
  Future<void> sendFeedImpressions(List<Map<String, dynamic>> items) async {
    if (items.isEmpty) return;
    await postJsonMap(
      '/api/feed/impressions',
      body: <String, dynamic>{
        'items': items.take(50).toList(growable: false),
      },
    );
  }

  /// `POST /api/bbs/thread-report` — uploads a sanitized live thread page
  /// fetched via the user's own IP so trusted users keep the archive fresh.
  /// Never carries Qingshuihepan cookies or Authorization headers.
  Future<bool> reportLiveThreadPage({
    required int threadId,
    required int page,
    Map<String, dynamic>? thread,
    required List<Map<String, dynamic>> posts,
  }) async {
    if (threadId <= 0 || page <= 0 || posts.isEmpty) return false;
    final resp = await postJsonMap(
      '/api/bbs/thread-report',
      body: <String, dynamic>{
        'thread_id': threadId,
        'page': page,
        if (thread != null && thread.isNotEmpty) 'thread': thread,
        'posts': posts.take(40).toList(growable: false),
      },
    );
    return jsonBool(resp['accepted']);
  }

  /// `GET /api/bbs/likes`
  Future<PaginatedList<LikedPostItem>> fetchLikes({
    int page = 1,
    int perPage = 20,
  }) async {
    final json = await getJsonMap(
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
    final json = await getJsonMap(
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

  /// `POST /api/author-preferences/item` (BUG-1 fixed)
  Future<void> updateAuthorPreference({
    required int authorId,
    required String action,
    String? authorName,
  }) async {
    await postJsonMap(
      '/api/author-preferences/item',
      body: <String, dynamic>{
        'author_id': authorId,
        'action': action,
        if (authorName != null && authorName.trim().isNotEmpty)
          'author_name': authorName.trim(),
      },
    );
  }

  /// `POST /api/forum-preferences/item` (BUG-1 fixed)
  Future<void> updateForumPreference({
    required int forumId,
    required String action,
  }) async {
    await postJsonMap(
      '/api/forum-preferences/item',
      body: <String, dynamic>{
        'forum_id': forumId,
        'action': action,
      },
    );
  }

  /// `POST /api/feed/not-interested`
  Future<void> markNotInterested({
    required int threadId,
    int? replyCount,
    String? reason,
  }) async {
    await postJsonMap(
      '/api/feed/not-interested',
      body: <String, dynamic>{
        'thread_id': threadId,
        if (replyCount != null && replyCount >= 0) 'reply_count': replyCount,
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      },
    );
  }

  /// `POST /api/preferences/icon` — sync chosen site icon style to Web account.
  Future<void> syncSiteIconPreference(String iconStyle) async {
    await postJsonMap(
      '/api/preferences/icon',
      body: <String, dynamic>{'icon_style': iconStyle},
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
    await postJsonMap('/api/bbs/reactions/sync', body: body);
  }

  /// `POST /api/bbs/react` — server-side reaction fallback using the user's
  /// bound & saved Qingshuihepan credentials when local direct session isn't
  /// connected on this device yet (first-party OAuth `write` scope only).
  Future<Map<String, dynamic>> reactViaServer({
    required int threadId,
    required String sourcePostId,
    required bool support,
    int? bindingId,
  }) async {
    return postJsonMap(
      '/api/bbs/react',
      body: <String, dynamic>{
        'thread_id': threadId,
        'source_post_id': sourcePostId,
        'action': support ? 'support' : 'against',
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
      },
    );
  }

  /// `POST /api/bbs/reply` — server-side reply fallback using the user's
  /// bound & saved Qingshuihepan credentials when local direct session isn't
  /// connected on this device yet (first-party OAuth `write` scope only).
  Future<Map<String, dynamic>> postReplyViaServer({
    required int threadId,
    required String message,
    int? replyToPostId,
    bool isAnonymous = false,
    String? idempotencyKey,
    int? bindingId,
  }) async {
    final key = (idempotencyKey != null && idempotencyKey.trim().isNotEmpty)
        ? idempotencyKey.trim()
        : 'app-${DateTime.now().toUtc().millisecondsSinceEpoch}-${Object.hash(threadId, message).toRadixString(36)}';
    final resp = await postJsonMap(
      '/api/bbs/reply',
      body: <String, dynamic>{
        'thread_id': threadId,
        'message': message,
        'idempotency_key': key,
        if (replyToPostId != null && replyToPostId > 0)
          'reply_to_post_id': replyToPostId,
        if (isAnonymous) 'is_anonymous': true,
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
      },
    );
    if (resp['ok'] == false) {
      throw FuckUestcApiException(
        statusCode: 400,
        code: jsonString(resp['code']) ?? 'REPLY_FAILED',
        message: jsonString(resp['message']) ??
            jsonString(resp['error']) ??
            '云端回帖未确认成功，请稍后核对后再试。',
      );
    }
    return resp;
  }

  /// `GET /api/bbs/notifications/summary` — cloud fallback for unread counts.
  Future<HepanNotificationsSummary> fetchNotificationsSummary({
    bool refresh = false,
  }) async {
    final data = await getJsonMap(
      '/api/bbs/notifications/summary',
      queryParameters: refresh ? const <String, dynamic>{'refresh': '1'} : null,
    );
    final counts = HepanNotificationCounts.fromServerJson(
      jsonMap(data['counts']),
    );
    final notifs = jsonList(data['new_notifications'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HepanNotificationItem.fromServerJson)
        .toList(growable: false);
    final chats = jsonList(data['new_chats'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HepanChatPreview.fromJson)
        .toList(growable: false);
    final byBinding = jsonList(data['by_binding_unread'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HepanBindingUnreadItem.fromJson)
        .toList(growable: false);
    return HepanNotificationsSummary(
      unreadTotal: jsonIntOr(data['unread_total'], counts.total),
      counts: counts,
      newNotifications: notifs,
      newChats: chats,
      byBindingUnread: byBinding,
      otherBindingsUnreadTotal:
          jsonIntOr(data['other_bindings_unread_total'], 0).clamp(0, 99999),
      bbsBound: jsonBool(data['bbs_bound']),
      credValid: jsonBool(data['cred_valid']),
      syncedAt: jsonIntOr(data['synced_at'], 0),
      fromDb: jsonBool(data['from_db']),
    );
  }

  /// `GET /api/bbs/notifications` — DB-backed server snapshot by default
  /// (`refresh: false`), or explicit upstream pull when `refresh: true`.
  Future<HepanNotificationsPage> fetchNotifications({
    String kind = 'all',
    int page = 1,
    bool refresh = false,
  }) async {
    final data = await getJsonMap(
      '/api/bbs/notifications',
      queryParameters: <String, dynamic>{
        'kind': kind,
        'page': page.clamp(1, 500),
        if (refresh) 'refresh': '1',
      },
    );
    final counts = HepanNotificationCounts.fromServerJson(
      jsonMap(data['counts']),
    );
    final items = jsonList(data['items'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HepanNotificationItem.fromServerJson)
        .toList(growable: false);
    final chats = jsonList(data['chats'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HepanChatPreview.fromJson)
        .toList(growable: false);
    return HepanNotificationsPage(
      kind: jsonStringOr(data['kind'], kind),
      page: jsonIntOr(data['page'], page),
      pageSize: jsonIntOr(data['page_size'], 20),
      total: jsonIntOr(data['total'], items.length),
      hasMore: jsonBool(data['has_more']),
      unreadTotal: jsonIntOr(data['unread_total'], counts.total),
      counts: counts,
      items: items,
      chats: chats,
      syncedAt: jsonIntOr(data['synced_at'], 0),
      fromDb: jsonBool(data['from_db']),
    );
  }

  /// `POST /api/bbs/notifications/read` — mark one or more notifications (or all
  /// unread in a tab via [markAll]) read via cloud relay.
  Future<int> markNotificationsRead(
    List<({int id, String kind})> items, {
    bool markAll = false,
    String kind = '',
  }) async {
    if (items.isEmpty && !markAll) return 0;
    final cleanKind = kind.trim().toLowerCase();
    final data = await postJsonMap(
      '/api/bbs/notifications/read',
      body: <String, dynamic>{
        if (markAll) 'mark_all': true,
        if (markAll && cleanKind.isNotEmpty) 'kind': cleanKind,
        if (items.isNotEmpty)
          'items': items
              .take(50)
              .map((e) => <String, dynamic>{'id': e.id, 'kind': e.kind})
              .toList(growable: false),
      },
    );
    return jsonIntOr(data['marked'], 0);
  }

  /// `GET /api/bbs/keepalive` — read server-hosted whitelist keepalive status.
  Future<CloudKeepaliveStatus> fetchCloudKeepalive({int? bindingId}) async {
    final data = await getJsonMap(
      '/api/bbs/keepalive',
      queryParameters: (bindingId != null && bindingId > 0)
          ? <String, dynamic>{'binding_id': bindingId}
          : null,
    );
    return CloudKeepaliveStatus.fromJson(data);
  }

  /// `POST /api/bbs/keepalive` — toggle server-hosted whitelist keepalive.
  Future<CloudKeepaliveStatus> updateCloudKeepalive({
    required bool enabled,
    int? intervalSeconds,
    int? bindingId,
  }) async {
    final data = await postJsonMap(
      '/api/bbs/keepalive',
      body: <String, dynamic>{
        'enabled': enabled,
        if (intervalSeconds != null) 'interval_seconds': intervalSeconds,
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
      },
    );
    return CloudKeepaliveStatus.fromJson(data);
  }

  /// `POST /api/bbs/keepalive/ping` — trigger immediate server keepalive ping & profile sync.
  Future<CloudKeepaliveStatus> pingCloudKeepalive({int? bindingId}) async {
    final data = await postJsonMap(
      '/api/bbs/keepalive/ping',
      body: <String, dynamic>{
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
      },
    );
    return CloudKeepaliveStatus.fromJson(data);
  }

  /// `GET /api/bbs/water` — read whitelist 大红楼 auto-water config, allowed threads & status.
  Future<CloudWaterStatus> fetchCloudWater({int? bindingId}) async {
    final data = await getJsonMap(
      '/api/bbs/water',
      queryParameters: (bindingId != null && bindingId > 0)
          ? <String, dynamic>{'binding_id': bindingId}
          : null,
    );
    return CloudWaterStatus.fromJson(data);
  }

  /// `POST /api/bbs/water` — update 大红楼 auto-water settings & enabled switch.
  Future<CloudWaterStatus> updateCloudWater({
    bool? enabled,
    int? threadId,
    int? burstCount,
    int? burstCountMin,
    int? burstCountMax,
    int? intervalSeconds,
    int? intervalMinSeconds,
    int? intervalMaxSeconds,
    int? dailyLimit,
    int? dailyLimitMin,
    int? dailyLimitMax,
    String? messageTemplate,
    bool? randomizeMessage,
    int? bindingId,
  }) async {
    final resolvedBurstMax = burstCountMax ?? burstCount;
    final resolvedBurstMin = burstCountMin ?? burstCount;
    final resolvedIntvMin = intervalMinSeconds ?? intervalSeconds;
    final resolvedIntvMax = intervalMaxSeconds ?? intervalSeconds;
    final resolvedDailyMax = dailyLimitMax ?? dailyLimit;
    final resolvedDailyMin = dailyLimitMin ?? dailyLimit;
    final data = await postJsonMap(
      '/api/bbs/water',
      body: <String, dynamic>{
        if (enabled != null) 'enabled': enabled,
        if (threadId != null) 'thread_id': threadId,
        if (resolvedBurstMax != null) 'burst_count': resolvedBurstMax,
        if (resolvedBurstMin != null) 'burst_count_min': resolvedBurstMin,
        if (resolvedBurstMax != null) 'burst_count_max': resolvedBurstMax,
        if (resolvedIntvMin != null) 'interval_seconds': resolvedIntvMin,
        if (resolvedIntvMin != null) 'interval_min_seconds': resolvedIntvMin,
        if (resolvedIntvMax != null) 'interval_max_seconds': resolvedIntvMax,
        if (resolvedDailyMax != null) 'daily_limit': resolvedDailyMax,
        if (resolvedDailyMin != null) 'daily_limit_min': resolvedDailyMin,
        if (resolvedDailyMax != null) 'daily_limit_max': resolvedDailyMax,
        if (messageTemplate != null) 'message_template': messageTemplate,
        if (randomizeMessage != null) 'randomize_message': randomizeMessage,
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
      },
    );
    return CloudWaterStatus.fromJson(data);
  }

  /// `POST /api/bbs/water/run` — trigger a single 9-streak-guarded water reply immediately.
  Future<CloudWaterStatus> runCloudWaterOnce({
    int? threadId,
    int? bindingId,
  }) async {
    final data = await postJsonMap(
      '/api/bbs/water/run',
      body: <String, dynamic>{
        if (threadId != null && threadId > 0) 'thread_id': threadId,
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
      },
    );
    return CloudWaterStatus.fromJson(data);
  }

  /// `GET /api/uptime` — live X-style uptime & crawler/AI tagging success-rate telemetry.
  Future<UptimeSnapshot> fetchUptime({bool forceRefresh = false}) async {
    final data = await getJsonMap(
      '/api/uptime',
      queryParameters: forceRefresh ? const <String, dynamic>{'refresh': '1'} : null,
    );
    return UptimeSnapshot.fromJson(data);
  }

  // -------------------------------------------------------------------------
  // Public authenticated HTTP helpers (used directly and by parity extensions)
  // -------------------------------------------------------------------------

  Future<Map<String, dynamic>> getJsonMap(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    final raw = await getRawJson(path, queryParameters: queryParameters);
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

  Future<dynamic> getRawJson(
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

  Future<Map<String, dynamic>> postJsonMap(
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

  Future<Uint8List> getRawBytes(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      final response = await _dio.get<List<int>>(
        path,
        queryParameters: queryParameters,
        options: Options(
          responseType: ResponseType.bytes,
          headers: const <String, String>{'Accept': '*/*'},
        ),
      );
      final status = response.statusCode ?? 0;
      final rawBytes = response.data ?? const <int>[];
      if (status >= 200 && status < 300) {
        return rawBytes is Uint8List
            ? rawBytes
            : Uint8List.fromList(rawBytes);
      }
      String decodedText = '';
      if (rawBytes.isNotEmpty) {
        try {
          decodedText = utf8.decode(rawBytes, allowMalformed: true);
        } catch (_) {
          decodedText = '';
        }
      }
      _unwrapResponse(
        Response<dynamic>(
          requestOptions: response.requestOptions,
          statusCode: status,
          headers: response.headers,
          data: decodedText,
        ),
      );
      return Uint8List(0);
    } on DioException catch (err) {
      throw _fromDioException(err);
    }
  }

  Future<Map<String, dynamic>> postMultipart(
    String path, {
    required String fieldName,
    required Uint8List bytes,
    required String filename,
    String? contentType,
    Map<String, String>? fields,
  }) async {
    try {
      final parsedMediaType =
          (contentType != null && contentType.trim().isNotEmpty)
              ? DioMediaType.parse(contentType.trim())
              : null;
      final formMap = <String, dynamic>{
        if (fields != null) ...fields,
        fieldName: MultipartFile.fromBytes(
          bytes,
          filename: filename,
          contentType: parsedMediaType,
        ),
      };
      final response = await _dio.post<dynamic>(
        path,
        data: FormData.fromMap(formMap),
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
    final normalizedCode = code.toUpperCase();

    if (status == 426 &&
        (normalizedCode == 'APP_UPDATE_REQUIRED' ||
            normalizedCode == 'HTTP_426' ||
            (map != null && map.containsKey('policy')))) {
      final policy = AppUpdatePolicy.fromJson(
        map ?? const <String, dynamic>{},
        forceBlockedHint: true,
      );
      _onForceUpdateRequired?.call(policy);
    }

    throw FuckUestcApiException(
      statusCode: status,
      code: normalizedCode,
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
      message: '无法连接到清水河畔归档服务，请检查网络或代理设置。',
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
