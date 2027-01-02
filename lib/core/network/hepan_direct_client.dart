import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';

import '../auth/hepan_auth_service.dart';
import '../auth/secure_vault.dart';
import '../config/app_config.dart';
import '../models/json_helpers.dart';
import '../models/notifications_uptime_models.dart';
import '../models/thread_models.dart';
import '../models/user_models.dart';
import 'log_redactor.dart';
import 'proxy_router.dart';

/// Raised if any request through [HepanDirectClient] attempts to contact a
/// non-allowlisted host (SSRF / credential leak guard).
class HepanHostPinningException implements Exception {
  const HepanHostPinningException(this.rejectedUri);

  final Uri rejectedUri;

  @override
  String toString() =>
      'HepanHostPinningException: Refused non-pinned host "${rejectedUri.host}"';
}

/// Raised when Qingshuihepan returns 401/403 or an auth-expired payload,
/// signalling the local direct session has been cleared and re-login is needed.
class HepanSessionExpiredException implements Exception {
  const HepanSessionExpiredException([
    this.message = '河畔直连登录态已过期，请重新登录清水河畔账号。',
  ]);

  final String message;

  @override
  String toString() => 'HepanSessionExpiredException: $message';
}

/// Typed upstream error raised by [HepanDirectClient].
class HepanDirectException implements Exception {
  const HepanDirectException(
    this.code,
    this.message, {
    this.isTransient = false,
  });

  final String code;
  final String message;
  final bool isTransient;

  @override
  String toString() => 'HepanDirectException($code): $message';
}

/// Snapshot merged from direct `GET https://bbs.uestc.edu.cn/_/post/list`.
@immutable
class LiveThreadPageSnapshot {
  const LiveThreadPageSnapshot({
    required this.threadId,
    required this.page,
    required this.fetchedAt,
    required this.counts,
    required this.posts,
    this.rawThread,
    this.rawPosts = const <Map<String, dynamic>>[],
    this.fromCache = false,
  });

  final int threadId;
  final int page;
  final DateTime fetchedAt;
  final Map<String, ReactionCounts> counts;
  final List<PostItem> posts;

  /// Sanitized (anonymity-stripped) thread metadata suitable for trusted
  /// client crowdsourced reporting to `POST /api/bbs/thread-report`.
  final Map<String, dynamic>? rawThread;

  /// Sanitized (anonymity-stripped) raw post rows suitable for trusted
  /// client crowdsourced reporting to `POST /api/bbs/thread-report`.
  final List<Map<String, dynamic>> rawPosts;
  final bool fromCache;

  LiveThreadPageSnapshot asCacheHit() => LiveThreadPageSnapshot(
        threadId: threadId,
        page: page,
        fetchedAt: fetchedAt,
        counts: counts,
        posts: posts,
        rawThread: rawThread,
        rawPosts: rawPosts,
        fromCache: true,
      );
}

/// Client 2 (`DirectHepanClient`): strictly isolated HTTP stack pinned to
/// `https://bbs.uestc.edu.cn` with `followRedirects: false` on authenticated
/// requests and independent proxy routing.
///
/// All like/dislike (`/_/post/review`), reply (`/_/thread/reply`), and live
/// thread page refresh (`/_/post/list`) traffic is dispatched directly from the
/// user's own device IP — zero server proxying.
class HepanDirectClient {
  HepanDirectClient({
    required this.config,
    required this.vault,
    HepanAuthService? authService,
    ProxyEndpointConfig proxyConfig = ProxyEndpointConfig.direct,
    Dio? dio,
    DateTime Function()? clock,
    void Function(String line)? logSink,
  })  : _authService = authService,
        _proxyConfig = proxyConfig,
        _usingCustomDio = dio != null,
        _clock = clock ?? _defaultUtcClock,
        _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: config.normalizedHepanOrigin,
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                followRedirects: false,
                headers: <String, String>{
                  'User-Agent': config.userAgent,
                },
                validateStatus: (status) => status != null && status < 600,
              ),
            ) {
    if (dio == null) {
      ProxyRouter.applyToDio(_dio, proxyConfig);
    }
    _dio.interceptors.add(_createHostPinningInterceptor());
    if (logSink != null) {
      _dio.interceptors.add(RedactingLogInterceptor(sink: logSink));
    }
  }

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  static final RegExp _headerUnsafeRe = RegExp(r'[\x00-\x1f\x7f]');
  static final RegExp _discuzUidRe = RegExp(r'''\bdiscuz_uid\s*=\s*['"]?(\d+)['"]?''');
  static final RegExp _htmlTagRe = RegExp(r'<[^>]+>');
  static final RegExp _wsRe = RegExp(r'\s+');
  static final RegExp _authExpiredEnRe = RegExp(
    r'\b(?:auth|unauth|unauthorized|unauthenticated|login|logged\s*in|expired|token)\b',
    caseSensitive: false,
  );
  static const List<String> _authExpiredZhTokens = <String>[
    '登录',
    '登陆',
    '未授权',
    '会话已过期',
    '登录态',
    '令牌',
  ];

  final AppConfig config;
  final SecureVault vault;
  final HepanAuthService? _authService;
  final Dio _dio;
  final bool _usingCustomDio;
  final DateTime Function() _clock;
  ProxyEndpointConfig _proxyConfig;
  Dio? _ipv4KeepaliveDio;
  static const int _maxLivePageCacheEntries = 60;

  final Map<int, Future<({HepanDirectSession? session, bool transientFailure})>>
      _inflightRelogins =
      <int, Future<({HepanDirectSession? session, bool transientFailure})>>{};

  final Map<String, LiveThreadPageSnapshot> _livePageCache =
      <String, LiveThreadPageSnapshot>{};

  void _putLivePageCache(String key, LiveThreadPageSnapshot snap) {
    final now = _clock();
    _livePageCache.removeWhere(
      (_, v) => now.difference(v.fetchedAt) >= AppConfig.liveThreadRefreshTtl,
    );
    _livePageCache.remove(key);
    _livePageCache[key] = snap;
    while (_livePageCache.length > _maxLivePageCacheEntries) {
      _livePageCache.remove(_livePageCache.keys.first);
    }
  }

  /// Updates Client 2's proxy routing independently of Client 1.
  void updateProxyConfig(ProxyEndpointConfig proxyConfig) {
    _proxyConfig = proxyConfig;
    ProxyRouter.applyToDio(_dio, proxyConfig);
  }

  /// Clears all cached 60s live thread page snapshots.
  void clearLiveCache() => _livePageCache.clear();

  /// Invalidates a single `(threadId, page)` live cache entry across all accounts.
  void invalidateLivePage(int threadId, int page) {
    final suffix = ':$threadId:$page';
    _livePageCache.removeWhere((k, _) => k == '$threadId:$page' || k.endsWith(suffix));
  }

  /// Creates an IPv4-only `HttpClient` for Discuz legacy online-time keepalive
  /// so IPv6 on 5G / campus Wi-Fi never triggers `pre_common_session` `sid` resets.
  @visibleForTesting
  static HttpClient createIPv4DirectHttpClient() {
    final client = HttpClient();
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory =
        (Uri uri, String? proxyHost, int? proxyPort) async {
      final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      Object targetHost = uri.host;
      try {
        final addrs = await InternetAddress.lookup(
          uri.host,
          type: InternetAddressType.IPv4,
        );
        if (addrs.isNotEmpty) {
          targetHost = addrs.first;
        }
      } catch (_) {
        // Fallback to standard hostname lookup on IPv6-only NAT64 networks.
      }
      if (uri.scheme == 'https') {
        return SecureSocket.startConnect(targetHost, port);
      }
      return Socket.startConnect(targetHost, port);
    };
    return client;
  }

  Dio _resolveKeepaliveDio() {
    // P2-04: Only bypass proxies with the IPv4-direct keepalive client when
    // proxy mode is explicitly direct; respect system and custom proxies.
    if (_usingCustomDio || kIsWeb || _proxyConfig.mode != ProxyMode.direct) {
      return _dio;
    }
    final existing = _ipv4KeepaliveDio;
    if (existing != null) return existing;
    final kaDio = Dio(
      BaseOptions(
        baseUrl: config.normalizedHepanOrigin,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        followRedirects: false,
        headers: <String, String>{
          'User-Agent': config.userAgent,
        },
        validateStatus: (status) => status != null && status < 600,
      ),
    );
    kaDio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: createIPv4DirectHttpClient,
    );
    kaDio.interceptors.add(_createHostPinningInterceptor());
    _ipv4KeepaliveDio = kaDio;
    return kaDio;
  }

  Future<({HepanDirectSession? session, bool transientFailure})> _tryAutoRelogin(
    HepanDirectSession expired,
  ) {
    final uid = expired.bbsUid;
    final existing = _inflightRelogins[uid];
    if (existing != null) return existing;
    late final Future<({HepanDirectSession? session, bool transientFailure})>
        future;
    future = _performAutoRelogin(expired).whenComplete(() {
      if (identical(_inflightRelogins[uid], future)) {
        _inflightRelogins.remove(uid);
      }
    });
    _inflightRelogins[uid] = future;
    return future;
  }

  Future<({HepanDirectSession? session, bool transientFailure})>
      _performAutoRelogin(
    HepanDirectSession expired,
  ) async {
    final authSvc = _authService;
    if (authSvc == null) {
      return (session: null, transientFailure: false);
    }
    final vaultState = await vault.readHepanVaultState();
    final entry = vaultState.accounts[expired.bbsUid];
    if (entry == null) {
      return (session: null, transientFailure: false);
    }
    // If another concurrent request already rotated this account's session, reuse it!
    if (entry.session.isValid &&
        entry.session.authorization != expired.authorization) {
      return (session: entry.session, transientFailure: false);
    }
    if (!entry.hasSavedPassword) {
      return (session: null, transientFailure: false);
    }
    final savedUser = entry.savedLoginUsername!;
    final savedPass = entry.savedPassword!;
    try {
      // Perform the network login WITHOUT writing to the vault first so a
      // concurrent disconnect, sign-out, account switch, or unexpected UID
      // can NEVER revive deleted credentials or corrupt the active identity.
      final refreshed = await authSvc.loginWithPassword(
        username: savedUser,
        password: savedPass,
        makeActive: false,
        persistToVault: false,
      );
      final latestVault = await vault.readHepanVaultState();
      final liveEntry = latestVault.accounts[expired.bbsUid];
      if (liveEntry == null) {
        // Account was disconnected or user signed out while relogin ran.
        return (session: null, transientFailure: false);
      }
      if (liveEntry.session.isValid &&
          liveEntry.session.authorization != expired.authorization) {
        // A newer manual login already replaced this account's session.
        return (session: liveEntry.session, transientFailure: false);
      }
      if (refreshed.bbsUid != expired.bbsUid) {
        await vault.clearHepanSavedPassword(expired.bbsUid);
        return (session: null, transientFailure: false);
      }
      if (!liveEntry.hasSavedPassword) {
        // User cleared saved password while relogin was in flight.
        return (session: null, transientFailure: false);
      }
      await vault.writeHepanSession(
        refreshed,
        makeActive: false,
      );
      return (session: refreshed, transientFailure: false);
    } on HepanAuthException catch (err) {
      // P1-04: Only wipe saved password on confirmed wrong credentials.
      // Preserve saved password and account entry on transient rate-limit,
      // captcha, or network glitches so the user doesn't lose stored accounts.
      if (err.code == 'INVALID_CREDENTIALS') {
        final latestVault = await vault.readHepanVaultState();
        if (latestVault.accounts.containsKey(expired.bbsUid)) {
          await vault.clearHepanSavedPassword(expired.bbsUid);
        }
        return (session: null, transientFailure: false);
      }
      return (session: null, transientFailure: true);
    } catch (_) {
      return (session: null, transientFailure: true);
    }
  }

  Future<T> _withSessionRetry<T>({
    int? targetBbsUid,
    required Future<T> Function(HepanDirectSession session) run,
  }) async {
    final session = await _requireValidSession(bbsUid: targetBbsUid);
    try {
      return await run(session);
    } on HepanSessionExpiredException {
      final relogin = await _tryAutoRelogin(session);
      if (relogin.session == null) {
        if (!relogin.transientFailure) {
          await _clearSessionIfMatches(session);
        }
        rethrow;
      }
      try {
        return await run(relogin.session!);
      } on HepanSessionExpiredException {
        await _clearSessionIfMatches(relogin.session!);
        rethrow;
      }
    }
  }

  /// Sends a direct support/oppose review to Qingshuihepan:
  /// `POST https://bbs.uestc.edu.cn/_/post/review?tid={tid}&pid={pid}&support={true|false}`
  Future<ReviewOutcome> reviewPost({
    required int threadId,
    required int postId,
    required bool support,
  }) async {
    if (threadId <= 0 || postId <= 0) {
      throw const HepanDirectException('INVALID_INPUT', '无效的帖子或楼层标识。');
    }
    return _withSessionRetry(
      run: (session) async {
        final response = await _sendDirect(
          () => _dio.post<dynamic>(
            '${config.normalizedHepanOrigin}/_/post/review',
            queryParameters: <String, dynamic>{
              'tid': threadId,
              'pid': postId,
              'support': support ? 'true' : 'false',
            },
            options: Options(
              followRedirects: false,
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Origin': config.normalizedHepanOrigin,
                'Referer': config.hepanThreadUrl(threadId),
                'X-UESTC-BBS': '1',
              },
            ),
          ),
        );

        final payload = await _parseAndCheckAuth(response);
        final status = response.statusCode ?? 0;
        final upstreamCode = jsonInt(payload['code']);
        final upstreamMsg = jsonStringOr(payload['message']).trim();

        if (status >= 400 || (upstreamCode != null && upstreamCode != 0)) {
          throw _classifyReviewFailure(upstreamMsg);
        }

        var rawData = payload['data'];
        if (rawData is Map) {
          final dm = jsonMap(rawData);
          rawData = dm?['status'] ?? dm?['result'];
        }
        final reviewStatus = ReviewStatus.fromCode(jsonInt(rawData));
        if (reviewStatus == null) {
          throw const HepanDirectException(
            'UPSTREAM_INVALID_RESPONSE',
            '清水河畔返回了无法识别的评价状态，请稍后再试。',
            isTransient: true,
          );
        }

        return ReviewOutcome(
          ok: true,
          threadId: threadId,
          postId: postId,
          support: support,
          status: reviewStatus,
          upstreamCode: upstreamCode ?? 0,
        );
      },
    );
  }

  /// Sends a direct thread/floor reply to Qingshuihepan:
  /// `POST https://bbs.uestc.edu.cn/_/thread/reply`
  Future<ReplySubmitResult> postReply({
    required int threadId,
    required String message,
    int? replyToPostId,
    bool isAnonymous = false,
    int format = 2,
    int usesig = 1,
  }) async {
    if (threadId <= 0) {
      throw const HepanDirectException('INVALID_INPUT', '无效的主题 ID。');
    }
    final trimmed = message.trim();
    if (trimmed.isEmpty ||
        message.length > 10000 ||
        message.contains('\x00')) {
      throw const HepanDirectException(
        'INVALID_INPUT',
        '回复内容须为 1–10000 个有效字符。',
      );
    }
    if (replyToPostId != null && replyToPostId <= 0) {
      throw const HepanDirectException('INVALID_INPUT', '无效的引用楼层 ID。');
    }

    final body = <String, dynamic>{
      'thread_id': threadId,
      'message': message,
      'format': format,
      'usesig': usesig,
      if (replyToPostId != null) 'post_id': replyToPostId,
      if (isAnonymous) 'is_anonymous': true,
    };

    return _withSessionRetry(
      run: (session) async {
        final response = await _sendDirect(
          () => _dio.post<dynamic>(
            '${config.normalizedHepanOrigin}/_/thread/reply',
            data: body,
            options: Options(
              contentType: Headers.jsonContentType,
              followRedirects: false,
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Origin': config.normalizedHepanOrigin,
                'Referer': config.hepanThreadUrl(threadId),
                'X-UESTC-BBS': '1',
              },
            ),
          ),
        );

        final payload = await _parseAndCheckAuth(response);
        final status = response.statusCode ?? 0;
        final upstreamCode = jsonInt(payload['code']);
        final upstreamMsg = jsonStringOr(payload['message']).trim();

        if (status >= 400 || (upstreamCode != null && upstreamCode != 0)) {
          throw _classifyReplyFailure(upstreamMsg);
        }

        int? postId;
        int? position;
        final data = jsonMap(payload['data']);
        if (data != null) {
          postId = jsonInt(data['post_id'] ?? data['pid']);
          position = jsonInt(data['position']);
          final nested = jsonMap(data['post']);
          if (nested != null) {
            postId ??= jsonInt(nested['post_id'] ?? nested['pid']);
            position ??= jsonInt(nested['position']);
          }
        }

        return ReplySubmitResult(
          ok: true,
          threadId: threadId,
          postId: postId,
          position: position,
          upstreamCode: upstreamCode ?? 0,
        );
      },
    );
  }

  /// Fetches live support/oppose counts and newly posted floors directly from
  /// `GET https://bbs.uestc.edu.cn/_/post/list` with a strict per-`(uid, tid, page)`
  /// 60-second local TTL cache to avoid hitting upstream repeatedly.
  Future<LiveThreadPageSnapshot> fetchLiveThreadPage({
    required int threadId,
    int page = 1,
    bool forceRefresh = false,
  }) async {
    if (threadId <= 0 || page <= 0) {
      throw const HepanDirectException('INVALID_INPUT', '无效的帖子或页码参数。');
    }
    return _withSessionRetry(
      run: (session) async {
        final cacheKey = '${session.bbsUid}:$threadId:$page';
        final now = _clock();
        final cached = _livePageCache[cacheKey];
        if (!forceRefresh &&
            cached != null &&
            now.difference(cached.fetchedAt) < AppConfig.liveThreadRefreshTtl) {
          return cached.asCacheHit();
        }

        final response = await _sendDirect(
          () => _dio.get<dynamic>(
            '${config.normalizedHepanOrigin}/_/post/list',
            queryParameters: <String, dynamic>{
              'thread_id': threadId,
              'page': page,
              'thread_details': 1,
              'forum_details': 1,
            },
            options: Options(
              followRedirects: false,
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Referer': config.hepanThreadUrl(threadId),
              },
            ),
          ),
        );

        final payload = await _parseAndCheckAuth(response);
        final status = response.statusCode ?? 0;
        final upstreamCode = jsonInt(payload['code']);
        if (status >= 400 || (upstreamCode != null && upstreamCode != 0)) {
          throw HepanDirectException(
            'UPSTREAM_POST_LIST_FAILED',
            jsonString(payload['message']) ?? '获取河畔实时楼层失败，请稍后再试。',
            isTransient: true,
          );
        }

        return _buildLiveSnapshot(
          payload: payload,
          threadId: threadId,
          page: page,
          cacheKey: cacheKey,
          now: now,
        );
      },
    );
  }

  LiveThreadPageSnapshot _buildLiveSnapshot({
    required Map<String, dynamic> payload,
    required int threadId,
    required int page,
    required String cacheKey,
    required DateTime now,
  }) {
    final data = jsonMap(payload['data']) ?? payload;
    final rawThreadSource = jsonMap(data['thread']);
    final rawForumSource = jsonMap(data['forum']);
    final rawRows = jsonList(
      data['rows'] ??
          data['posts'] ??
          data['list'] ??
          data['post_list'] ??
          data['postlist'] ??
          data['post_data'],
    );

    bool isRowAnon(Map<String, dynamic> map) =>
        jsonBool(map['is_anonymous']) ||
        jsonBool(map['anonymous']) ||
        jsonIntOr(map['is_anonymous'], 0) == 1 ||
        jsonIntOr(map['anonymous'], 0) == 1;

    // P1 security reconciliation: upstream `/_/post/list` may flag anonymity on
    // only `data.thread` OR only the first post (`position == 1` / `is_first`).
    // Unify both before serializing either UI PostItem or crowdsourced report.
    var opIsAnonymous =
        rawThreadSource != null && isRowAnon(rawThreadSource);
    if (!opIsAnonymous) {
      for (final raw in rawRows) {
        final outer = jsonMap(raw);
        if (outer == null) continue;
        final row = jsonMap(outer['post']) ?? outer;
        final pos = jsonInt(
          row['position'] ?? row['sequence_no'] ?? row['floor'] ?? row['number'],
        );
        final isFirst = jsonBool(row['is_first']) || pos == 1;
        if (isFirst && isRowAnon(row)) {
          opIsAnonymous = true;
          break;
        }
      }
    }

    Map<String, dynamic>? reportThread;
    if (rawThreadSource != null) {
      final fid = jsonInt(
        rawThreadSource['forum_id'] ??
            rawThreadSource['fid'] ??
            rawForumSource?['forum_id'] ??
            rawForumSource?['fid'],
      );
      final subject = jsonString(
        rawThreadSource['subject'] ?? rawThreadSource['title'],
      )?.trim();
      final forumName = jsonString(
        rawThreadSource['forum_name'] ?? rawForumSource?['name'],
      )?.trim();
      final dateline = jsonInt(
        rawThreadSource['dateline'] ?? rawThreadSource['created_at'],
      );
      final lastPost = jsonInt(
        rawThreadSource['last_post'] ??
            rawThreadSource['lastpost_time'] ??
            rawThreadSource['lastpost'],
      );
      final replies = jsonInt(
        rawThreadSource['replies'] ??
            rawThreadSource['replies_count'] ??
            rawThreadSource['reply_count'],
      );
      final views = jsonInt(rawThreadSource['views']);
      final maxPos = jsonInt(rawThreadSource['max_position']);
      final typeId = jsonInt(rawThreadSource['type_id']);
      reportThread = Map<String, dynamic>.unmodifiable(<String, dynamic>{
        'thread_id': threadId,
        if (fid != null && fid > 0) 'forum_id': fid,
        if (typeId != null && typeId >= 0) 'type_id': typeId,
        if (subject != null && subject.isNotEmpty) 'subject': subject,
        if (forumName != null && forumName.isNotEmpty) 'forum_name': forumName,
        if (dateline != null && dateline > 0) 'dateline': dateline,
        if (lastPost != null && lastPost > 0) 'last_post': lastPost,
        if (replies != null && replies >= 0) 'replies': replies,
        if (views != null && views >= 0) 'views': views,
        if (maxPos != null && maxPos > 0) 'max_position': maxPos,
        if (opIsAnonymous) ...<String, dynamic>{
          'is_anonymous': 1,
          'author': '匿名',
          'author_id': 0,
        } else ...<String, dynamic>{
          if (jsonString(rawThreadSource['author'] ?? rawThreadSource['username'])
                  ?.trim()
                  .isNotEmpty ==
              true)
            'author': jsonString(
              rawThreadSource['author'] ?? rawThreadSource['username'],
            )!
                .trim(),
          if (jsonInt(rawThreadSource['author_id'] ??
                  rawThreadSource['authorid'] ??
                  rawThreadSource['uid']) !=
              null)
            'author_id': jsonInt(rawThreadSource['author_id'] ??
                rawThreadSource['authorid'] ??
                rawThreadSource['uid']),
        },
      });
    }

    final counts = <String, ReactionCounts>{};
    final posts = <PostItem>[];
    final reportPosts = <Map<String, dynamic>>[];

    for (final raw in rawRows) {
      final outer = jsonMap(raw);
      if (outer == null) continue;
      final row = jsonMap(outer['post']) ?? outer;
      final pidStr = jsonStringOr(
        row['post_id'] ?? row['pid'] ?? row['source_post_id'],
      ).trim();
      if (pidStr.isEmpty) continue;
      final sup = jsonIntOr(row['support'] ?? row['support_count'], 0);
      final opp = jsonIntOr(row['oppose'] ?? row['oppose_count'], 0);
      counts[pidStr] = ReactionCounts(
        support: sup < 0 ? 0 : sup,
        oppose: opp < 0 ? 0 : opp,
      );

      final posInt = jsonInt(
        row['position'] ?? row['sequence_no'] ?? row['floor'] ?? row['number'],
      );
      final isFirstPost = jsonBool(row['is_first']) || posInt == 1;

      // P0-1 / P1 security sanitization: Qingshuihepan `/_/post/list` returns
      // the logged-in user's own real `author` & `author_id` alongside
      // `is_anonymous: 1` / `anonymous: 1` (and may flag only thread or only OP).
      // Strip all identity fields before constructing [PostItem] or report payload.
      final isAnon = isRowAnon(row) || (isFirstPost && opIsAnonymous);
      final sanitizedRow = <String, dynamic>{
        ...row,
        'source_post_id': pidStr,
        'support_count': sup < 0 ? 0 : sup,
        'oppose_count': opp < 0 ? 0 : opp,
        'is_live_realtime': true,
      };
      if (isAnon) {
        sanitizedRow['is_anonymous'] = true;
        sanitizedRow['anonymous'] = 1;
        sanitizedRow['author'] = '匿名';
        sanitizedRow['author_id'] = null;
        sanitizedRow['avatar_url'] = null;
        sanitizedRow.remove('avatar');
        sanitizedRow.remove('username');
        sanitizedRow.remove('user_id');
        sanitizedRow.remove('editor');
        sanitizedRow.remove('editor_id');
      }
      posts.add(PostItem.fromJson(sanitizedRow));

      final pidInt = int.tryParse(pidStr);
      if (pidInt != null && pidInt > 0 && posInt != null && posInt > 0) {
        final rawMsg = jsonString(
          row['message'] ?? row['content'] ?? row['text'],
        );
        final rawDateline = jsonInt(
          row['dateline'] ?? row['posted_at'] ?? row['timestamp'],
        );
        final rawAuthor =
            jsonString(row['author'] ?? row['username'] ?? row['author_name'])
                ?.trim();
        final rawAuthorId =
            jsonInt(row['author_id'] ?? row['authorid'] ?? row['uid']);
        final hasSupportField =
            row.containsKey('support') || row.containsKey('support_count');
        final hasOpposeField =
            row.containsKey('oppose') || row.containsKey('oppose_count');
        reportPosts.add(
          Map<String, dynamic>.unmodifiable(<String, dynamic>{
            'post_id': pidInt,
            'position': posInt,
            'message': rawMsg ?? '',
            if (rawDateline != null && rawDateline > 0) 'dateline': rawDateline,
            if (isFirstPost) 'is_first': 1,
            if (hasSupportField) 'support': sup < 0 ? 0 : sup,
            if (hasOpposeField) 'oppose': opp < 0 ? 0 : opp,
            if (isAnon) ...<String, dynamic>{
              'is_anonymous': 1,
              'author': '匿名',
              'author_id': 0,
            } else ...<String, dynamic>{
              if (rawAuthor != null && rawAuthor.isNotEmpty)
                'author': rawAuthor,
              if (rawAuthorId != null && rawAuthorId >= 0)
                'author_id': rawAuthorId,
            },
          }),
        );
      }
    }

    final snapshot = LiveThreadPageSnapshot(
      threadId: threadId,
      page: page,
      fetchedAt: now,
      counts: Map<String, ReactionCounts>.unmodifiable(counts),
      posts: List<PostItem>.unmodifiable(posts),
      rawThread: reportThread,
      rawPosts: List<Map<String, dynamic>>.unmodifiable(reportPosts),
    );
    _putLivePageCache(cacheKey, snapshot);
    return snapshot;
  }

  /// Resolves `(threadId, position)` for a post ID via direct NewBBS
  /// `GET https://bbs.uestc.edu.cn/_/post/find?pid=<pid>[&tid=<tid>]`.
  ///
  /// Used as a direct-mode / unarchived fallback when cloud `/api/goto/<pid>`
  /// is unavailable or cannot reach login-restricted boards.
  Future<({int threadId, int? position})?> findPostLocation(
    int pid, {
    int? tid,
  }) async {
    if (pid <= 0) return null;
    return _withSessionRetry(
      run: (session) async {
        final response = await _sendDirect(
          () => _dio.get<dynamic>(
            '${config.normalizedHepanOrigin}/_/post/find',
            queryParameters: <String, dynamic>{
              'pid': pid,
              if (tid != null && tid > 0) 'tid': tid,
            },
            options: Options(
              followRedirects: false,
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Referer': '${config.normalizedHepanOrigin}/goto/$pid',
                'X-UESTC-BBS': '1',
              },
              responseType: ResponseType.plain,
            ),
          ),
        );
        if (response.statusCode == 404) return null;
        final payload = await _parseAndCheckAuth(response);
        final status = response.statusCode ?? 0;
        final upstreamCode = jsonInt(payload['code']);
        if (status >= 400 || (upstreamCode != null && upstreamCode != 0)) {
          return null;
        }
        final data = jsonMap(payload['data']);
        if (data == null) return null;
        final resolvedTid = jsonInt(data['thread_id'] ?? data['tid']);
        if (resolvedTid == null || resolvedTid <= 0) return null;
        final pos = jsonInt(
          data['position'] ?? data['sequence_no'] ?? data['floor'],
        );
        return (
          threadId: resolvedTid,
          position: (pos != null && pos > 0) ? pos : null,
        );
      },
    );
  }

  /// Exposes a request guard check for any arbitrary [Uri] against the pinned
  /// Qingshuihepan origin (`https://bbs.uestc.edu.cn` by default).
  void assertPinnedUri(Uri uri) {
    final expected = config.hepanUri;
    final expectedPort = expected.hasPort
        ? expected.port
        : (expected.scheme.toLowerCase() == 'https' ? 443 : 80);
    final actualPort =
        uri.hasPort ? uri.port : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);
    final valid = uri.userInfo.isEmpty &&
        uri.scheme.toLowerCase() == expected.scheme.toLowerCase() &&
        uri.host.toLowerCase() == expected.host.toLowerCase() &&
        actualPort == expectedPort;
    if (!valid) {
      throw HepanHostPinningException(uri);
    }
  }

  /// `GET https://bbs.uestc.edu.cn/_/messages/summary` directly from device IP.
  Future<HepanNotificationsSummary> fetchMessagesSummary() {
    return _withSessionRetry(
      run: (session) async {
        final resp = await _sendDirect(
          () => _dio.get<dynamic>(
            '/_/messages/summary',
            options: Options(
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Referer': '${config.normalizedHepanOrigin}/messages/posts',
                'X-UESTC-BBS': '1',
              },
              responseType: ResponseType.plain,
            ),
          ),
        );
        final payload = await _parseAndCheckAuth(resp);
        final data = jsonMap(payload['data']) ?? const <String, dynamic>{};
        final counts = HepanNotificationCounts.fromUpstreamNewMessages(
          jsonMap(data['new_messages']),
        );
        final notifs = jsonList(data['new_notifications'])
            .map(jsonMap)
            .whereType<Map<String, dynamic>>()
            .map(
              (m) => HepanNotificationItem.fromUpstreamJson(
                m,
                sourceOrigin: config.normalizedHepanOrigin,
              ),
            )
            .toList(growable: false);
        final chats = jsonList(data['new_chats'])
            .map(jsonMap)
            .whereType<Map<String, dynamic>>()
            .map(
              (m) => HepanChatPreview.fromJson(
                m,
                sourceOrigin: config.normalizedHepanOrigin,
              ),
            )
            .toList(growable: false);
        var totalUnread = counts.total;
        if (totalUnread == 0) {
          totalUnread = notifs.where((n) => n.unread).length +
              chats.where((c) => c.unread).length;
        }
        return HepanNotificationsSummary(
          unreadTotal: totalUnread,
          counts: counts,
          newNotifications: notifs,
          newChats: chats,
          viaDirect: true,
        );
      },
    );
  }

  /// `GET https://bbs.uestc.edu.cn/_/messages/notifications?kind=...&page=...`
  /// directly from the user's device. Supports `kind == 'all'` (reply+comment+at)
  /// and `kind == 'chat'` (via summary).
  Future<HepanNotificationsPage> fetchNotifications({
    String kind = 'all',
    int page = 1,
  }) async {
    final cleanKind = kind.trim().toLowerCase();
    final safePage = page.clamp(1, 500);
    if (cleanKind == 'chat') {
      final summary = await fetchMessagesSummary();
      return HepanNotificationsPage(
        kind: 'chat',
        page: 1,
        pageSize: summary.newChats.length < 20 ? 20 : summary.newChats.length,
        total: summary.newChats.length,
        hasMore: false,
        unreadTotal: summary.unreadTotal,
        counts: summary.counts,
        chats: summary.newChats,
        viaDirect: true,
      );
    }

    return _withSessionRetry(
      run: (session) async {
        Future<Map<String, dynamic>> fetchKindRaw(
          String subKind,
          int reqPage,
        ) async {
          final resp = await _sendDirect(
            () => _dio.get<dynamic>(
              '/_/messages/notifications',
              queryParameters: <String, dynamic>{
                'kind': subKind,
                'page': reqPage,
              },
              options: Options(
                headers: <String, String>{
                  'Accept': 'application/json, text/plain, */*',
                  'Authorization': session.authorization,
                  'Cookie': session.cookie,
                  'Referer':
                      '${config.normalizedHepanOrigin}/messages/posts/$subKind',
                  'X-UESTC-BBS': '1',
                },
                responseType: ResponseType.plain,
              ),
            ),
          );
          final payload = await _parseAndCheckAuth(resp);
          return jsonMap(payload['data']) ?? const <String, dynamic>{};
        }

        if (cleanKind == 'all') {
          const pageSize = 20;
          final startIdx = (safePage - 1) * pageSize;
          final endIdx = safePage * pageSize;
          final seenKeys = <String>{};
          final merged = <HepanNotificationItem>[];
          Map<String, dynamic>? latestNewMessages;
          var combinedTotal = 0;
          var anySubHasUnfetched = false;

          final maxSubPages = safePage.clamp(1, 10);
          // Merge `summary.new_notifications` on page 1 so unread `rate`,
          // `post_other`, `thread_collect`, and system sub-kinds are immediately
          // visible and clearable in direct mode too.
          if (safePage == 1) {
            try {
              final sumResp = await _sendDirect(
                () => _dio.get<dynamic>(
                  '/_/messages/summary',
                  options: Options(
                    headers: <String, String>{
                      'Accept': 'application/json, text/plain, */*',
                      'Authorization': session.authorization,
                      'Cookie': session.cookie,
                      'Referer': '${config.normalizedHepanOrigin}/messages/posts',
                      'X-UESTC-BBS': '1',
                    },
                    responseType: ResponseType.plain,
                  ),
                ),
              );
              final sumPayload = await _parseAndCheckAuth(sumResp);
              final sumData =
                  jsonMap(sumPayload['data']) ?? const <String, dynamic>{};
              if (sumData['new_messages'] != null) {
                latestNewMessages = jsonMap(sumData['new_messages']);
              }
              for (final m in jsonList(sumData['new_notifications'])
                  .map(jsonMap)
                  .whereType<Map<String, dynamic>>()) {
                final item = HepanNotificationItem.fromUpstreamJson(
                  m,
                  sourceOrigin: config.normalizedHepanOrigin,
                );
                final dedupKey = item.id > 0
                    ? '${item.kind}:${item.id}'
                    : '${item.kind}:${item.threadId}:${item.postId}:${item.dateline}';
                if (seenKeys.add(dedupKey)) {
                  merged.add(item);
                }
              }
            } catch (_) {
              // Best-effort summary merge; proceed with core kinds below.
            }
          }
          for (final sub in const <String>['reply', 'comment', 'at']) {
            var subFetchedCount = 0;
            var subTotal = 0;
            var subExhausted = false;
            for (var p = 1; p <= maxSubPages; p++) {
              final data = await fetchKindRaw(sub, p);
              if (data['new_messages'] != null) {
                latestNewMessages = jsonMap(data['new_messages']);
              }
              final rows = jsonList(data['rows'])
                  .map(jsonMap)
                  .whereType<Map<String, dynamic>>()
                  .map(
                    (m) => HepanNotificationItem.fromUpstreamJson(
                      m,
                      fallbackKind: sub,
                      sourceOrigin: config.normalizedHepanOrigin,
                    ),
                  )
                  .toList(growable: false);
              final subPs =
                  jsonIntOr(data['page_size'], pageSize).clamp(1, 100);
              final reportedTotal = jsonIntOr(data['total'], rows.length);
              if (p == 1 || reportedTotal > subTotal) {
                subTotal = reportedTotal;
              }
              subFetchedCount += rows.length;
              for (final item in rows) {
                final dedupKey = item.id > 0
                    ? '${item.kind}:${item.id}'
                    : '${item.kind}:${item.threadId}:${item.postId}:${item.dateline}';
                if (seenKeys.add(dedupKey)) {
                  merged.add(item);
                }
              }
              if (rows.isEmpty ||
                  subFetchedCount >= subTotal ||
                  rows.length < subPs) {
                subExhausted = true;
                break;
              }
            }
            combinedTotal +=
                subTotal > subFetchedCount ? subTotal : subFetchedCount;
            if (!subExhausted && subFetchedCount < subTotal) {
              anySubHasUnfetched = true;
            }
          }

          merged.sort((a, b) {
            final cmp = b.dateline.compareTo(a.dateline);
            return cmp != 0 ? cmp : b.id.compareTo(a.id);
          });
          final pageItems = startIdx >= merged.length
              ? const <HepanNotificationItem>[]
              : merged.sublist(
                  startIdx,
                  endIdx > merged.length ? merged.length : endIdx,
                );
          final hasMore = merged.length > endIdx || anySubHasUnfetched;
          final counts = HepanNotificationCounts.fromUpstreamNewMessages(
            latestNewMessages,
          );
          return HepanNotificationsPage(
            kind: 'all',
            page: safePage,
            pageSize: pageSize,
            total:
                combinedTotal > merged.length ? combinedTotal : merged.length,
            hasMore: hasMore,
            unreadTotal: counts.total,
            counts: counts,
            items: pageItems,
            viaDirect: true,
          );
        }

        final data = await fetchKindRaw(cleanKind, safePage);
        final rows = jsonList(data['rows'])
            .map(jsonMap)
            .whereType<Map<String, dynamic>>()
            .map(
              (m) => HepanNotificationItem.fromUpstreamJson(
                m,
                fallbackKind: cleanKind,
                sourceOrigin: config.normalizedHepanOrigin,
              ),
            )
            .toList(growable: false);
        final ps = jsonIntOr(data['page_size'], 20).clamp(1, 100);
        final total = jsonIntOr(data['total'], rows.length);
        final counts = HepanNotificationCounts.fromUpstreamNewMessages(
          jsonMap(data['new_messages']),
        );
        return HepanNotificationsPage(
          kind: cleanKind,
          page: safePage,
          pageSize: ps,
          total: total,
          hasMore: safePage * ps < total,
          unreadTotal: counts.total,
          counts: counts,
          items: rows,
          viaDirect: true,
        );
      },
    );
  }

  /// `POST https://bbs.uestc.edu.cn/_/messages/notifications/read/{id}`.
  Future<void> markNotificationRead({
    required int id,
    String kind = '',
  }) async {
    if (id <= 0) return;
    await _withSessionRetry(
      run: (session) async {
        final resp = await _sendDirect(
          () => _dio.post<dynamic>(
            '/_/messages/notifications/read/$id',
            queryParameters: kind.trim().isNotEmpty
                ? <String, dynamic>{'kind': kind.trim()}
                : null,
            options: Options(
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Origin': config.normalizedHepanOrigin,
                'Referer': '${config.normalizedHepanOrigin}/messages/posts',
                'X-UESTC-BBS': '1',
              },
              responseType: ResponseType.plain,
            ),
          ),
        );
        await _parseAndCheckAuth(resp);
      },
    );
  }

  /// `GET https://bbs.uestc.edu.cn/_/user/me/profile?user_summary=1` -> `online_time` hours.
  Future<int?> fetchSelfOnlineHours({int? bbsUid}) {
    return _withSessionRetry(
      targetBbsUid: bbsUid,
      run: (session) async {
        final resp = await _sendDirect(
          () => _dio.get<dynamic>(
            '/_/user/me/profile',
            queryParameters: const <String, dynamic>{'user_summary': '1'},
            options: Options(
              headers: <String, String>{
                'Accept': 'application/json, text/plain, */*',
                'Authorization': session.authorization,
                'Cookie': session.cookie,
                'Referer': '${config.normalizedHepanOrigin}/user/me',
                'X-UESTC-BBS': '1',
              },
              responseType: ResponseType.plain,
            ),
          ),
        );
        final payload = await _parseAndCheckAuth(resp);
        final data = jsonMap(payload['data']) ?? const <String, dynamic>{};
        final direct = jsonInt(data['online_time']);
        if (direct != null && direct >= 0) return direct;
        final summary = jsonMap(data['user_summary']);
        final nested = jsonInt(summary?['online_time']);
        return (nested != null && nested >= 0) ? nested : null;
      },
    );
  }

  static Map<String, String> _parseCookieHeader(String existing) {
    final map = <String, String>{};
    for (final seg in existing.split(';')) {
      final idx = seg.indexOf('=');
      if (idx <= 0) continue;
      final k = seg.substring(0, idx).trim();
      final v = seg.substring(idx + 1).trim();
      if (k.isNotEmpty &&
          !_headerUnsafeRe.hasMatch(k) &&
          !_headerUnsafeRe.hasMatch(v)) {
        map[k] = v;
      }
    }
    return map;
  }

  static String _resolveUlastactivityCookieName(Map<String, String> pairs) {
    for (final k in pairs.keys) {
      if (k.toLowerCase().endsWith('_ulastactivity')) return k;
    }
    for (final suffix in const <String>['_sid', '_auth', '_lastact', '_saltkey']) {
      for (final k in pairs.keys) {
        if (k.toLowerCase().endsWith(suffix)) {
          return '${k.substring(0, k.length - suffix.length)}_ulastactivity';
        }
      }
    }
    return 'v3hW_2132_ulastactivity';
  }

  static String _mergeSetCookies(
    String existing,
    List<String> setCookies, {
    bool preserveUlastactivity = false,
    bool skipPlaceholderUlastactivity = false,
  }) {
    final orig = _parseCookieHeader(existing);
    final map = Map<String, String>.from(orig);
    for (final raw in setCookies) {
      final firstPart = raw.split(';').first.trim();
      final idx = firstPart.indexOf('=');
      if (idx <= 0) continue;
      final k = firstPart.substring(0, idx).trim();
      final v = firstPart.substring(idx + 1).trim();
      if (k.isEmpty ||
          _headerUnsafeRe.hasMatch(k) ||
          _headerUnsafeRe.hasMatch(v)) {
        continue;
      }
      final isUlast = k.toLowerCase().endsWith('_ulastactivity');
      if (isUlast) {
        if (skipPlaceholderUlastactivity && (v == '1' || v.length < 8)) {
          continue;
        }
        if (preserveUlastactivity &&
            orig.containsKey(k) &&
            orig[k]!.isNotEmpty &&
            orig[k] != '1') {
          continue;
        }
      }
      if (v.toLowerCase() == 'deleted') {
        map.remove(k);
      } else {
        map[k] = v;
      }
    }
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  Future<void> _clearSessionIfMatches(HepanDirectSession expected) async {
    final current = await vault.readHepanSessionByUid(expected.bbsUid);
    if (current != null &&
        current.bbsUid == expected.bbsUid &&
        current.authorization == expected.authorization) {
      // Never silently switch the user's active account to another stored UID
      // when the active session expires unexpectedly.
      await vault.removeHepanSession(expected.bbsUid, promoteFallback: false);
    }
  }

  /// Sends a lightweight legacy Discuz PHP request (`GET /forum.php`) over
  /// IPv4-only TCP from the user's own device IP to accrue `common_onlinetime`.
  ///
  /// Discuz! X `discuz_session::updatesession()` refreshes `*_ulastactivity`
  /// every 6h (>21600s) but ONLY syncs `common_onlinetime.total` into
  /// `common_member_count.oltime` when `>43200s` (12h). Normal heartbeats
  /// preserve existing `*_ulastactivity`, while periodic [syncOltimeFlush]
  /// pings trigger Discuz's `oltime` settlement and store the fresh returned
  /// `*_ulastactivity` (with automatic HTTP 5xx fallback to unmodified cookies).
  Future<void> pingLegacyOnlineKeepalive({
    int? bbsUid,
    bool syncOltimeFlush = false,
  }) {
    final kaDio = _resolveKeepaliveDio();
    return _withSessionRetry(
      targetBbsUid: bbsUid,
      run: (session) async {
        Future<Response<dynamic>> sendOnce(bool doFlush) {
          var cookieHeader = session.cookie;
          if (doFlush) {
            final pairs = _parseCookieHeader(session.cookie);
            final ulastKey = _resolveUlastactivityCookieName(pairs);
            pairs[ulastKey] = '1';
            cookieHeader =
                pairs.entries.map((e) => '${e.key}=${e.value}').join('; ');
          }
          return _sendDirect(
            () => kaDio.get<dynamic>(
              '/forum.php',
              options: Options(
                headers: <String, String>{
                  'Accept':
                      'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
                  'Cookie': cookieHeader,
                  'Referer': '${config.normalizedHepanOrigin}/forum.php',
                },
                responseType: ResponseType.plain,
              ),
            ),
          );
        }

        var usedFlush = syncOltimeFlush;
        var resp = await sendOnce(usedFlush);
        var status = resp.statusCode ?? 0;
        if (usedFlush && status >= 500) {
          usedFlush = false;
          resp = await sendOnce(false);
          status = resp.statusCode ?? 0;
        }
        if (status == 401 || status == 403 || (status >= 300 && status < 400)) {
          throw const HepanSessionExpiredException();
        }
        if (status == 429) {
          throw const HepanDirectException(
            'UPSTREAM_RATE_LIMITED',
            '清水河畔请求过于频繁，本机挂时长已自动退避。',
            isTransient: true,
          );
        }
        if (status >= 500 || status >= 400) {
          throw HepanDirectException(
            'UPSTREAM_SERVER_ERROR',
            '清水河畔服务暂不可用 (HTTP $status)。',
            isTransient: true,
          );
        }
        final html = resp.data?.toString() ?? '';
        final uidMatch = _discuzUidRe.firstMatch(html);
        if (uidMatch != null) {
          final parsedUid = int.tryParse(uidMatch.group(1) ?? '') ?? 0;
          if (parsedUid <= 0) {
            throw const HepanSessionExpiredException();
          }
        } else if (_isGuestHtmlBody(html) ||
            !(html.contains('action=logout') ||
                html.contains('mod=spacecp') ||
                html.contains('退出'))) {
          throw const HepanSessionExpiredException();
        }

        final setCookies = resp.headers['set-cookie'] ?? const <String>[];
        if (setCookies.isNotEmpty) {
          final merged = _mergeSetCookies(
            session.cookie,
            setCookies,
            preserveUlastactivity: !usedFlush,
            skipPlaceholderUlastactivity: usedFlush,
          );
          if (merged.isNotEmpty && merged != session.cookie) {
            final current = await vault.readHepanSessionByUid(session.bbsUid);
            if (current != null &&
                current.bbsUid == session.bbsUid &&
                current.authorization == session.authorization) {
              await vault.writeHepanSession(
                current.copyWith(cookie: merged),
                makeActive: false,
              );
            }
          }
        }
      },
    );
  }

  Interceptor _createHostPinningInterceptor() {
    return InterceptorsWrapper(
      onRequest: (options, handler) {
        try {
          assertPinnedUri(options.uri);
          // Enforce followRedirects = false on every direct Hepan call so
          // Authorization/Cookie can never be forwarded to a redirect target.
          options.followRedirects = false;
          handler.next(options);
        } on HepanHostPinningException catch (err) {
          handler.reject(
            DioException(
              requestOptions: options,
              error: err,
              type: DioExceptionType.cancel,
              message: err.toString(),
            ),
          );
        }
      },
    );
  }

  Future<HepanDirectSession> _requireValidSession({int? bbsUid}) async {
    final session = (bbsUid != null && bbsUid > 0)
        ? await vault.readHepanSessionByUid(bbsUid)
        : await vault.readHepanSession();
    if (session == null ||
        !session.isValid ||
        _headerUnsafeRe.hasMatch(session.authorization) ||
        _headerUnsafeRe.hasMatch(session.cookie)) {
      throw const HepanSessionExpiredException();
    }
    return session;
  }

  Future<Response<dynamic>> _sendDirect(
    Future<Response<dynamic>> Function() send,
  ) async {
    try {
      return await send();
    } on DioException catch (err) {
      if (err.error is HepanHostPinningException) {
        throw err.error! as HepanHostPinningException;
      }
      throw const HepanDirectException(
        'UPSTREAM_NETWORK_ERROR',
        '无法直连清水河畔，请检查网络或河畔直连代理设置。',
        isTransient: true,
      );
    }
  }

  Future<Map<String, dynamic>> _parseAndCheckAuth(
    Response<dynamic> response,
  ) async {
    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403) {
      throw const HepanSessionExpiredException();
    }
    if (status >= 300 && status < 400) {
      // Unexpected redirect (e.g. to IDAS login) means session expired.
      throw const HepanSessionExpiredException();
    }
    if (status == 429) {
      throw const HepanDirectException(
        'UPSTREAM_RATE_LIMITED',
        '清水河畔操作过于频繁，请稍后再试。',
        isTransient: true,
      );
    }
    if (status >= 500) {
      throw const HepanDirectException(
        'UPSTREAM_SERVER_ERROR',
        '清水河畔服务暂不可用，请稍后再试。',
        isTransient: true,
      );
    }

    final raw = response.data;
    Map<String, dynamic>? payload;
    if (raw is Map) {
      payload = jsonMap(raw);
    } else if (raw is String) {
      try {
        payload = jsonMap(jsonDecode(raw));
      } catch (_) {
        if (_isGuestHtmlBody(raw)) {
          throw const HepanSessionExpiredException();
        }
      }
    }

    if (payload == null) {
      throw const HepanDirectException(
        'UPSTREAM_INVALID_RESPONSE',
        '清水河畔返回了异常响应，请稍后再试。',
        isTransient: true,
      );
    }

    final upstreamCode = jsonInt(payload['code']);
    final upstreamMsg = jsonStringOr(payload['message']).trim();
    if (_isAuthExpiredJson(upstreamCode, upstreamMsg)) {
      throw const HepanSessionExpiredException();
    }

    return payload;
  }

  static bool _isAuthExpiredJson(int? code, String message) {
    if (code == 401 || code == 403 || code == -100) return true;
    if (code == null || code == 0) return false;
    final plain = message
        .replaceAll(_htmlTagRe, ' ')
        .replaceAll(_wsRe, ' ')
        .trim();
    if (plain.isEmpty) return false;
    for (final tok in _authExpiredZhTokens) {
      if (plain.contains(tok)) return true;
    }
    return _authExpiredEnRe.hasMatch(plain);
  }

  static bool _isGuestHtmlBody(String body) {
    return body.contains("discuz_uid = '0'") ||
        body.contains("discuz_uid='0'") ||
        body.contains('您尚未登录') ||
        body.contains('您需要先登录');
  }

  static HepanDirectException _classifyReviewFailure(String message) {
    final plain = message
        .replaceAll(_htmlTagRe, ' ')
        .replaceAll(_wsRe, ' ')
        .trim()
        .toLowerCase();
    if (plain.contains('频繁') ||
        plain.contains('太快') ||
        plain.contains('稍后') ||
        plain.contains('rate') ||
        plain.contains('flood')) {
      return const HepanDirectException(
        'UPSTREAM_RATE_LIMITED',
        '清水河畔操作过于频繁，请稍后再试。',
        isTransient: true,
      );
    }
    if (plain.contains('自己') ||
        plain.contains('本人') ||
        plain.contains('own post') ||
        plain.contains('self')) {
      return const HepanDirectException(
        'UPSTREAM_SELF_REVIEW_DENIED',
        '河畔不支持评价自己发布的帖子。',
      );
    }
    if (plain.contains('已评价') ||
        plain.contains('锁定') ||
        plain.contains('locked')) {
      return const HepanDirectException(
        'UPSTREAM_REVIEW_LOCKED',
        '该楼层当前无法继续评价。',
      );
    }
    if (plain.contains('权限') ||
        plain.contains('禁言') ||
        plain.contains('permission')) {
      return const HepanDirectException(
        'UPSTREAM_PERMISSION_DENIED',
        '当前河畔账号暂无此评价权限。',
      );
    }
    if (plain.contains('不存在') ||
        plain.contains('已删除') ||
        plain.contains('not found')) {
      return const HepanDirectException(
        'UPSTREAM_TARGET_NOT_FOUND',
        '对应帖子或楼层在清水河畔已不存在。',
      );
    }
    return const HepanDirectException(
      'UPSTREAM_REVIEW_REJECTED',
      '清水河畔拒绝了本次评价请求，请稍后再试。',
    );
  }

  static HepanDirectException _classifyReplyFailure(String message) {
    final plain = message
        .replaceAll(_htmlTagRe, ' ')
        .replaceAll(_wsRe, ' ')
        .trim()
        .toLowerCase();
    if (plain.contains('seccode') ||
        plain.contains('验证码') ||
        plain.contains('captcha')) {
      return const HepanDirectException(
        'UPSTREAM_CAPTCHA_REQUIRED',
        '清水河畔当前触发验证码校验，请稍后重试或前往原站回复。',
      );
    }
    if (plain.contains('频繁') ||
        plain.contains('间隔') ||
        plain.contains('太快') ||
        plain.contains('两次发表') ||
        plain.contains('flood') ||
        plain.contains('rate')) {
      return const HepanDirectException(
        'UPSTREAM_RATE_LIMITED',
        '河畔回帖过于频繁，请稍后再试。',
        isTransient: true,
      );
    }
    if (plain.contains('关闭') ||
        plain.contains('锁定') ||
        plain.contains('禁止回复') ||
        plain.contains('locked')) {
      return const HepanDirectException(
        'UPSTREAM_THREAD_LOCKED',
        '该主题已关闭或锁定，暂无法回复。',
      );
    }
    if (plain.contains('权限') ||
        plain.contains('禁言') ||
        plain.contains('permission')) {
      return const HepanDirectException(
        'UPSTREAM_PERMISSION_DENIED',
        '当前河畔账号在该版块暂无回帖权限。',
      );
    }
    if (plain.contains('匿名')) {
      return const HepanDirectException(
        'UPSTREAM_ANONYMOUS_NOT_ALLOWED',
        '该版块或主题不支持匿名回复。',
      );
    }
    if (plain.contains('过短') ||
        plain.contains('过长') ||
        plain.contains('敏感') ||
        plain.contains('审核')) {
      return const HepanDirectException(
        'UPSTREAM_CONTENT_REJECTED',
        '回复内容不符合清水河畔发帖规范，请调整后重试。',
      );
    }
    return const HepanDirectException(
      'UPSTREAM_REPLY_REJECTED',
      '清水河畔拒绝了本次回帖请求，请稍后再试。',
    );
  }
}
