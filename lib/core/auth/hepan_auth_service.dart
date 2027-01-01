import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

import '../config/app_config.dart';
import '../models/json_helpers.dart';
import '../models/user_models.dart';
import '../network/proxy_router.dart';
import 'secure_vault.dart';

/// Result of comparing the device-local direct Hepan UID against the
/// FuckUESTC-bound `bbs_uid` (Account Mismatch Guard).
enum AccountMatchStatus {
  /// Direct Hepan UID matches the FuckUESTC-bound `bbs_uid` -> safe to sync.
  matched,

  /// FuckUESTC account has no bound `bbs_uid` -> allow direct Hepan write,
  /// skip `POST /api/bbs/reactions/sync`.
  unbound,

  /// Direct Hepan UID differs from bound `bbs_uid` -> BLOCK `reactions/sync`
  /// and prompt the user!
  mismatch,
}

@immutable
class AccountMatchResult {
  const AccountMatchResult({
    required this.status,
    required this.directUid,
    this.directUsername = '',
    this.boundUid,
    this.boundUsername = '',
  });

  final AccountMatchStatus status;
  final int directUid;
  final String directUsername;
  final int? boundUid;
  final String boundUsername;

  bool get canSyncToFuckuestc => status == AccountMatchStatus.matched;
  bool get isMismatch => status == AccountMatchStatus.mismatch;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AccountMatchResult &&
          other.status == status &&
          other.directUid == directUid &&
          other.directUsername == directUsername &&
          other.boundUid == boundUid &&
          other.boundUsername == boundUsername);

  @override
  int get hashCode =>
      Object.hash(status, directUid, directUsername, boundUid, boundUsername);
}

/// Typed authentication / upstream error raised by [HepanAuthService].
class HepanAuthException implements Exception {
  const HepanAuthException(
    this.code,
    this.message, {
    this.suggestWebView = false,
  });

  final String code;
  final String message;

  /// True when upstream challenged login (captcha / security question / IDAS),
  /// indicating the UI should offer WebView login.
  final bool suggestWebView;

  @override
  String toString() => 'HepanAuthException($code): $message';
}

/// Parsed Discuz login form action URL and CSRF `formhash`.
@immutable
class ParsedLoginForm {
  const ParsedLoginForm({
    required this.actionUrl,
    required this.formhash,
  });

  final String actionUrl;
  final String formhash;
}

/// Direct Qingshuihepan authentication & session adoption service:
/// - Channel A: WebView `HttpOnly` cookie handoff (`adoptCookiesAndVerify`)
///   + Android `MethodChannel('com.fuckuestc.app/hepan_cookies')` helper
/// - Channel B: Native Discuz form login (zero password persistence!)
/// - Shared 2-step token exchange (`/_/index` -> `/_/auth/adoptLegacyAuth` ->
///   authoritative `/_/index` `user.uid` & `user.username`)
/// - `bbs_uid` account mismatch guard
class HepanAuthService {
  HepanAuthService({
    required this.config,
    required this.vault,
    ProxyEndpointConfig proxyConfig = ProxyEndpointConfig.direct,
    Dio? dio,
    MethodChannel? androidCookieChannel,
    DateTime Function()? clock,
  })  : _proxyConfig = proxyConfig,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 15),
                followRedirects: false,
                headers: <String, String>{
                  'User-Agent': config.userAgent,
                },
                validateStatus: (status) => status != null && status < 600,
              ),
            ),
        _androidCookieChannel = androidCookieChannel ??
            const MethodChannel(AppConfig.hepanCookiesChannelName),
        _clock = clock ?? _defaultUtcClock {
    if (dio == null) {
      ProxyRouter.applyToDio(_dio, proxyConfig);
    }
  }

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  static const String loginPath = '/member.php?mod=logging&action=login';
  static const String indexPath = '/_/index';
  static const String adoptLegacyAuthPath = '/_/auth/adoptLegacyAuth';

  static final RegExp _controlCharRe = RegExp(r'[\x00-\x1f\x7f]');
  static final RegExp _formRe = RegExp(
    r'<form\b[^>]*>[\s\S]*?</form>',
    caseSensitive: false,
  );
  static final RegExp _usernameFieldRe = RegExp(
    r'''\bname\s*=\s*["']username["']''',
    caseSensitive: false,
  );
  static final RegExp _passwordFieldRe = RegExp(
    r'''\bname\s*=\s*["']password["']''',
    caseSensitive: false,
  );
  static final RegExp _actionAttrRe = RegExp(
    r'''\baction\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _formhashRe = RegExp(
    r'''<input\b[^>]*\bname\s*=\s*["']formhash["'][^>]*\bvalue\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _formhashRevRe = RegExp(
    r'''<input\b[^>]*\bvalue\s*=\s*["']([^"']+)["'][^>]*\bname\s*=\s*["']formhash["']''',
    caseSensitive: false,
  );
  static final RegExp _htmlTagRe = RegExp(r'<[^>]+>');
  static final RegExp _whitespaceRe = RegExp(r'\s+');

  final AppConfig config;
  final SecureVault vault;
  final Dio _dio;
  final MethodChannel _androidCookieChannel;
  final DateTime Function() _clock;
  ProxyEndpointConfig _proxyConfig;

  ProxyEndpointConfig get proxyConfig => _proxyConfig;

  /// Updates Hepan direct auth HTTP proxy routing (aligned with Client 2).
  void updateProxyConfig(ProxyEndpointConfig proxyConfig) {
    _proxyConfig = proxyConfig;
    ProxyRouter.applyToDio(_dio, proxyConfig);
  }

  /// Pure `bbs_uid` account mismatch guard.
  static AccountMatchResult checkAccountMatch({
    required int directUid,
    String directUsername = '',
    int? boundUid,
    String boundUsername = '',
  }) {
    if (boundUid == null || boundUid <= 0) {
      return AccountMatchResult(
        status: AccountMatchStatus.unbound,
        directUid: directUid,
        directUsername: directUsername,
      );
    }
    if (directUid == boundUid) {
      return AccountMatchResult(
        status: AccountMatchStatus.matched,
        directUid: directUid,
        directUsername: directUsername,
        boundUid: boundUid,
        boundUsername: boundUsername,
      );
    }
    return AccountMatchResult(
      status: AccountMatchStatus.mismatch,
      directUid: directUid,
      directUsername: directUsername,
      boundUid: boundUid,
      boundUsername: boundUsername,
    );
  }

  /// Extracts the Discuz login form `action` URL and `formhash` from HTML.
  static ParsedLoginForm parseLoginForm(String html, String pageUrl) {
    final pageUri = Uri.parse(pageUrl);
    for (final match in _formRe.allMatches(html)) {
      final formHtml = match.group(0) ?? '';
      if (!_usernameFieldRe.hasMatch(formHtml) ||
          !_passwordFieldRe.hasMatch(formHtml)) {
        continue;
      }
      final actionMatch = _actionAttrRe.firstMatch(formHtml);
      final hashMatch = _formhashRe.firstMatch(formHtml) ??
          _formhashRevRe.firstMatch(formHtml);
      if (actionMatch != null && hashMatch != null) {
        final rawAction = _unescapeHtml(actionMatch.group(1)!.trim());
        final resolved = pageUri.resolve(rawAction).toString();
        final formhash = hashMatch.group(1)!.trim();
        if (formhash.isNotEmpty) {
          return ParsedLoginForm(actionUrl: resolved, formhash: formhash);
        }
      }
    }
    throw const HepanAuthException(
      'UPSTREAM_FORM_UNAVAILABLE',
      '未解析到河畔登录表单，请稍后再试或使用 WebView 登录。',
      suggestWebView: true,
    );
  }

  /// Classifies raw Discuz login failure text into typed codes + Chinese hints.
  static HepanAuthException classifyLoginFailure(String rawResponseText) {
    final plain = _unescapeHtml(rawResponseText)
        .replaceAll(_htmlTagRe, ' ')
        .replaceAll(_whitespaceRe, ' ')
        .trim()
        .toLowerCase();

    if (plain.contains('seccode') ||
        plain.contains('验证码') ||
        plain.contains('验证问答') ||
        plain.contains('人机验证') ||
        plain.contains('captcha')) {
      return const HepanAuthException(
        'UPSTREAM_CAPTCHA_REQUIRED',
        '河畔当前触发验证码校验，请改用内置 WebView 登录。',
        suggestWebView: true,
      );
    }
    if (plain.contains('安全提问') ||
        plain.contains('questionid') ||
        plain.contains('安全问题')) {
      return const HepanAuthException(
        'UPSTREAM_SECURITY_QUESTION',
        '该河畔账号开启了安全提问，请改用内置 WebView 登录。',
        suggestWebView: true,
      );
    }
    if (plain.contains('次数过多') ||
        plain.contains('15 分钟') ||
        plain.contains('15分钟') ||
        plain.contains('锁定') ||
        plain.contains('冻结') ||
        plain.contains('禁止登录')) {
      return const HepanAuthException(
        'UPSTREAM_RATE_LIMITED',
        '该河畔账号近期登录失败次数过多，请 15 分钟后再试。',
      );
    }
    if (plain.contains('密码错误') ||
        plain.contains('登录失败') ||
        plain.contains('不存在') ||
        plain.contains('用户名') ||
        plain.contains('password') ||
        plain.contains('invalid')) {
      return const HepanAuthException(
        'INVALID_CREDENTIALS',
        '河畔账号或密码错误（表单登录请使用河畔独立密码，或切换 WebView 走 IDAS 登录）。',
      );
    }
    return const HepanAuthException(
      'UPSTREAM_AUTH_REJECTED',
      '河畔登录未通过，请核对账号密码或改用 WebView 登录。',
    );
  }

  /// Extracts `HttpOnly` cookies for `https://bbs.uestc.edu.cn` from Android's
  /// native `android.webkit.CookieManager` via MethodChannel.
  ///
  /// Strictly scoped to `https://bbs.uestc.edu.cn` — never reads `idas.uestc.edu.cn`.
  Future<String?> extractAndroidWebViewCookies({String? url}) async {
    final target = url ?? '${config.normalizedHepanOrigin}/';
    _assertSameOrigin(target);
    try {
      final raw = await _androidCookieChannel.invokeMethod<String>(
        'getCookies',
        <String, String>{'url': target},
      );
      final cleaned = raw?.trim();
      return (cleaned == null || cleaned.isEmpty) ? null : cleaned;
    } on MissingPluginException {
      return null;
    }
  }

  /// Clears temporary WebView cookies on Android after handoff completes.
  Future<void> clearAndroidWebViewCookies() async {
    try {
      await _androidCookieChannel.invokeMethod<void>('clearCookies');
    } on MissingPluginException {
      // Non-Android platforms or headless tests.
    }
  }

  /// Channel B: Native Discuz form login (zero external WebView dependency).
  ///
  /// When [savePasswordLocally] is true, stores `(username, password)` strictly
  /// inside the device-local OS-encrypted [SecureVault] for automatic silent
  /// re-login when the direct Hepan session expires; never transmitted anywhere
  /// except `https://bbs.uestc.edu.cn`.
  Future<HepanDirectSession> loginWithPassword({
    required String username,
    required String password,
    bool savePasswordLocally = false,
    bool makeActive = true,
    bool persistToVault = true,
  }) async {
    final cleanUser = username.trim();
    if (cleanUser.isEmpty ||
        cleanUser.length > 64 ||
        _controlCharRe.hasMatch(cleanUser)) {
      throw const HepanAuthException(
        'INVALID_INPUT',
        '请输入有效的清水河畔账号名（1–64 个字符）。',
      );
    }
    if (password.isEmpty ||
        password.length > 256 ||
        password.contains('\x00') ||
        password.contains('\r') ||
        password.contains('\n')) {
      throw const HepanAuthException(
        'INVALID_INPUT',
        '请输入有效的清水河畔登录密码。',
      );
    }

    final cookies = <String, String>{};
    final loginUrl = '${config.normalizedHepanOrigin}$loginPath';
    _assertSameOrigin(loginUrl);

    // 1) GET login page to obtain dynamic form action & formhash.
    final pageResp = await _dio.get<String>(
      loginUrl,
      options: Options(
        responseType: ResponseType.plain,
        followRedirects: false,
        headers: <String, String>{
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        },
      ),
    );
    _mergeSetCookies(cookies, pageResp.headers['set-cookie']);
    final pageStatus = pageResp.statusCode ?? 0;
    if (pageStatus >= 400) {
      throw const HepanAuthException(
        'UPSTREAM_LOGIN_PAGE_ERROR',
        '清水河畔登录页暂不可用，请稍后再试。',
      );
    }

    final form = parseLoginForm(pageResp.data ?? '', loginUrl);
    _assertSameOrigin(form.actionUrl);

    final sep = form.actionUrl.contains('?') ? '&' : '?';
    final postUrl = '${form.actionUrl}${sep}inajax=1';
    _assertSameOrigin(postUrl);

    // 2) POST credentials directly to bbs.uestc.edu.cn (never redirects cross-origin).
    final postResp = await _dio.post<String>(
      postUrl,
      data: <String, String>{
        'formhash': form.formhash,
        'referer': '${config.normalizedHepanOrigin}/',
        'loginfield': 'username',
        'username': cleanUser,
        'password': password,
        'questionid': '0',
        'answer': '',
        'cookietime': '2592000',
      },
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        responseType: ResponseType.plain,
        followRedirects: false,
        headers: <String, String>{
          'Referer': loginUrl,
          'Origin': config.normalizedHepanOrigin,
          if (cookies.isNotEmpty) 'Cookie': _formatCookieMap(cookies),
        },
      ),
    );
    _mergeSetCookies(cookies, postResp.headers['set-cookie']);

    final postStatus = postResp.statusCode ?? 0;
    if (postStatus == 401 || postStatus == 403) {
      throw const HepanAuthException(
        'INVALID_CREDENTIALS',
        '河畔账号或密码错误，请核对后重试。',
      );
    }
    if (postStatus >= 500) {
      throw const HepanAuthException(
        'UPSTREAM_SERVER_ERROR',
        '清水河畔服务暂不可用，请稍后再试。',
      );
    }

    final decodedPost = _unescapeHtml(postResp.data ?? '');
    if (!decodedPost.contains('succeedhandle_')) {
      throw classifyLoginFailure(decodedPost);
    }

    if (cookies.isEmpty) {
      throw const HepanAuthException(
        'UPSTREAM_NO_COOKIES',
        '河畔登录成功但未返回会话 Cookie，请改用 WebView 登录。',
        suggestWebView: true,
      );
    }

    return adoptCookiesAndVerify(
      _formatCookieMap(cookies),
      authChannel: 'form',
      makeActive: makeActive,
      persistToVault: persistToVault,
      savedLoginUsername: savePasswordLocally ? cleanUser : null,
      savedPassword: savePasswordLocally ? password : null,
    );
  }

  /// Shared 2-step token exchange & authoritative identity verification for
  /// both WebView cookie handoff and native form login:
  /// 1. `GET /_/index` -> establishes `newbbs_a0th` cookie
  /// 2. `POST /_/auth/adoptLegacyAuth` -> returns `data.authorization`
  /// 3. `GET /_/index` with `Authorization` + merged `Cookie` -> authoritative `user.uid` & `user.username`
  Future<HepanDirectSession> adoptCookiesAndVerify(
    String rawCookieHeader, {
    String authChannel = 'webview',
    bool makeActive = true,
    bool persistToVault = true,
    String? savedLoginUsername,
    String? savedPassword,
  }) async {
    final cleaned = rawCookieHeader.trim();
    if (cleaned.isEmpty || _controlCharRe.hasMatch(cleaned)) {
      throw const HepanAuthException(
        'INVALID_COOKIE',
        '河畔会话 Cookie 无效，请重新登录。',
      );
    }

    final cookies = _parseCookieHeader(cleaned);
    if (cookies.isEmpty) {
      throw const HepanAuthException(
        'INVALID_COOKIE',
        '未检测到有效的河畔登录 Cookie。',
      );
    }

    final origin = config.normalizedHepanOrigin;
    final indexUrl = '$origin$indexPath';
    final adoptUrl = '$origin$adoptLegacyAuthPath';
    _assertSameOrigin(indexUrl);
    _assertSameOrigin(adoptUrl);

    const indexQuery = <String, dynamic>{
      'global_stat': 1,
      'announcement': 1,
      'forum_list': 1,
      'top_list': 'newreply',
    };

    // Step 1: GET /_/index to receive `newbbs_a0th`.
    final bootResp = await _dio.get<dynamic>(
      indexUrl,
      queryParameters: indexQuery,
      options: Options(
        followRedirects: false,
        headers: <String, String>{
          'Accept': 'application/json, text/plain, */*',
          'Referer': '$origin/new',
          'Cookie': _formatCookieMap(cookies),
        },
      ),
    );
    _mergeSetCookies(cookies, bootResp.headers['set-cookie']);

    // Step 2: POST /_/auth/adoptLegacyAuth to exchange Discuz cookies for Authorization.
    final adoptResp = await _dio.post<dynamic>(
      adoptUrl,
      options: Options(
        followRedirects: false,
        headers: <String, String>{
          'Accept': 'application/json, text/plain, */*',
          'Origin': origin,
          'Referer': '$origin/new',
          'X-UESTC-BBS': '1',
          'Cookie': _formatCookieMap(cookies),
        },
      ),
    );
    _mergeSetCookies(cookies, adoptResp.headers['set-cookie']);

    final adoptStatus = adoptResp.statusCode ?? 0;
    final adoptJson = _decodeJsonMap(adoptResp.data);
    if (adoptStatus >= 400 || adoptJson == null) {
      throw const HepanAuthException(
        'UPSTREAM_ADOPT_FAILED',
        '河畔会话换票失败，请确认已完成登录后重试。',
      );
    }

    final adoptCode = jsonInt(adoptJson['code']);
    if (adoptCode != null && adoptCode != 0) {
      throw HepanAuthException(
        'UPSTREAM_ADOPT_REJECTED',
        jsonString(adoptJson['message']) ?? '河畔会话换票被拒绝，请重新登录。',
      );
    }

    final adoptData = jsonMap(adoptJson['data']);
    final authorization = (jsonString(adoptData?['authorization']) ?? '').trim();
    if (authorization.isEmpty || _controlCharRe.hasMatch(authorization)) {
      throw const HepanAuthException(
        'UPSTREAM_ADOPT_MISSING_TOKEN',
        '河畔会话换票未返回有效授权令牌。',
      );
    }

    // Step 3: Authoritative identity verification via GET /_/index with Authorization.
    final mergedCookie = _formatCookieMap(cookies);
    final verifyResp = await _dio.get<dynamic>(
      indexUrl,
      queryParameters: indexQuery,
      options: Options(
        followRedirects: false,
        headers: <String, String>{
          'Accept': 'application/json, text/plain, */*',
          'Referer': '$origin/new',
          'Authorization': authorization,
          'Cookie': mergedCookie,
        },
      ),
    );
    _mergeSetCookies(cookies, verifyResp.headers['set-cookie']);

    final verifyStatus = verifyResp.statusCode ?? 0;
    final verifyJson = _decodeJsonMap(verifyResp.data);
    if (verifyStatus >= 400 || verifyJson == null) {
      throw const HepanAuthException(
        'IDENTITY_UNVERIFIED',
        '河畔身份核验失败，请稍后重试。',
      );
    }

    final identity = extractIdentityFromIndexJson(verifyJson);
    if (identity.uid == null || identity.uid! <= 0) {
      throw const HepanAuthException(
        'IDENTITY_UNVERIFIED',
        '未获取到有效的河畔 UID，请确认已完成登录。',
      );
    }

    final session = HepanDirectSession(
      bbsUid: identity.uid!,
      bbsUsername: identity.username.isNotEmpty
          ? identity.username
          : 'UID ${identity.uid!}',
      authorization: authorization,
      cookie: _formatCookieMap(cookies),
      refreshedAt: _clock(),
      authChannel: authChannel,
    );

    if (persistToVault) {
      await vault.writeHepanSession(
        session,
        makeActive: makeActive,
        savedLoginUsername: savedLoginUsername,
        savedPassword: savedPassword,
      );
    }
    return session;
  }

  /// Reads the currently active direct Hepan session from [SecureVault].
  Future<HepanDirectSession?> readSession() => vault.readHepanSession();

  /// Reads all locally connected direct Hepan accounts (active first).
  Future<HepanDirectVaultState> readVaultState() => vault.readHepanVaultState();

  /// Switches which locally connected direct Hepan account is active.
  Future<HepanDirectSession?> switchActiveAccount(int bbsUid) =>
      vault.switchActiveHepanSession(bbsUid);

  /// Clears locally saved password for a specific direct Hepan account while
  /// keeping its live session active.
  Future<void> clearSavedPassword(int bbsUid) =>
      vault.clearHepanSavedPassword(bbsUid);

  /// Disconnects a specific locally connected direct Hepan account.
  Future<void> disconnectAccount(int bbsUid) =>
      vault.removeHepanSession(bbsUid);

  /// Removes ALL stored direct Hepan sessions from [SecureVault].
  Future<void> disconnect() => vault.clearHepanSession();

  /// Extracts authoritative `(uid, username)` from `GET /_/index` JSON payload.
  static ({int? uid, String username}) extractIdentityFromIndexJson(
    Map<String, dynamic> payload,
  ) {
    final candidates = <Map<String, dynamic>>[];
    for (final key in const <String>['user', 'current_user', 'me']) {
      final sub = jsonMap(payload[key]);
      if (sub != null) candidates.add(sub);
    }
    final data = jsonMap(payload['data']);
    if (data != null) {
      for (final key in const <String>['user', 'current_user', 'me']) {
        final sub = jsonMap(data[key]);
        if (sub != null) candidates.add(sub);
      }
      candidates.add(data);
    }

    int? uid;
    var username = '';
    for (final obj in candidates) {
      if (uid == null) {
        final rawUid = jsonInt(obj['uid'] ?? obj['user_id']);
        if (rawUid != null && rawUid > 0) uid = rawUid;
      }
      if (username.isEmpty) {
        for (final field in const <String>['username', 'user_name', 'name']) {
          final cand = (jsonString(obj[field]) ?? '').trim();
          if (cand.isNotEmpty && cand.length <= 64 && !_controlCharRe.hasMatch(cand)) {
            username = cand;
            break;
          }
        }
      }
    }
    return (uid: uid, username: username);
  }

  void _assertSameOrigin(String url) {
    final uri = Uri.tryParse(url);
    final expected = config.hepanUri;
    if (uri == null || uri.userInfo.isNotEmpty) {
      throw const HepanAuthException(
        'UPSTREAM_ORIGIN_REJECTED',
        '河畔上游地址异常，已中止登录请求。',
      );
    }
    final expectedPort =
        expected.hasPort ? expected.port : (expected.scheme == 'https' ? 443 : 80);
    final actualPort =
        uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    if (uri.scheme.toLowerCase() != expected.scheme.toLowerCase() ||
        uri.host.toLowerCase() != expected.host.toLowerCase() ||
        actualPort != expectedPort) {
      throw const HepanAuthException(
        'UPSTREAM_ORIGIN_REJECTED',
        '河畔上游跳转域名不受信任，已中止登录请求。',
      );
    }
  }

  static Map<String, String> _parseCookieHeader(String raw) {
    final map = <String, String>{};
    for (final part in raw.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      final name = trimmed.substring(0, eq).trim();
      final value = trimmed.substring(eq + 1).trim();
      if (name.isNotEmpty) {
        map[name] = value;
      }
    }
    return map;
  }

  static void _mergeSetCookies(
    Map<String, String> target,
    List<String>? setCookies,
  ) {
    if (setCookies == null) return;
    for (final raw in setCookies) {
      final firstSegment = raw.split(';').first.trim();
      final eq = firstSegment.indexOf('=');
      if (eq <= 0) continue;
      final name = firstSegment.substring(0, eq).trim();
      final value = firstSegment.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      if (value.isEmpty || value.toLowerCase() == 'deleted') {
        target.remove(name);
      } else {
        target[name] = value;
      }
    }
  }

  static String _formatCookieMap(Map<String, String> map) {
    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  static Map<String, dynamic>? _decodeJsonMap(Object? raw) {
    if (raw == null) return null;
    if (raw is Map) return jsonMap(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        return jsonMap(jsonDecode(raw));
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static String _unescapeHtml(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ');
  }
}
