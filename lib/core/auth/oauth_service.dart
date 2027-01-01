import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:meta/meta.dart';

import '../config/app_config.dart';
import '../models/json_helpers.dart';
import '../models/user_models.dart';
import '../network/proxy_router.dart';
import 'secure_vault.dart';

const String kDeviceCodeGrantType =
    'urn:ietf:params:oauth:grant-type:device_code';

/// Base exception thrown by [OAuthService].
class OAuthException implements Exception {
  const OAuthException(
    this.code,
    this.message, {
    this.isTransient = false,
  });

  final String code;
  final String message;
  final bool isTransient;

  @override
  String toString() => 'OAuthException($code): $message';
}

/// Thrown when an OAuth refresh token is rejected or expired and user re-login
/// is required.
class OAuthRefreshExpiredException extends OAuthException {
  const OAuthRefreshExpiredException([
    String message = '登录会话已过期，请重新登录清水河畔账号。',
  ]) : super('OAUTH_REFRESH_EXPIRED', message);
}

/// PKCE S256 verifier + challenge pair.
@immutable
class PkcePair {
  const PkcePair({
    required this.codeVerifier,
    required this.codeChallenge,
    this.codeChallengeMethod = 'S256',
  });

  final String codeVerifier;
  final String codeChallenge;
  final String codeChallengeMethod;
}

/// Parsed OAuth authorization redirect callback.
@immutable
class OAuthCallbackResult {
  const OAuthCallbackResult({
    required this.code,
    required this.state,
  });

  final String code;
  final String state;
}

/// Response returned by `POST /oauth/device_authorization`.
@immutable
class DeviceAuthorizationResponse {
  const DeviceAuthorizationResponse({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    this.verificationUriComplete,
    this.expiresIn = 600,
    this.interval = 5,
  });

  final String deviceCode;
  final String userCode;
  final String verificationUri;
  final String? verificationUriComplete;
  final int expiresIn;
  final int interval;

  factory DeviceAuthorizationResponse.fromJson(Map<String, dynamic> json) {
    return DeviceAuthorizationResponse(
      deviceCode: jsonStringOr(json['device_code']),
      userCode: jsonStringOr(json['user_code']),
      verificationUri: jsonStringOr(json['verification_uri']),
      verificationUriComplete: jsonString(json['verification_uri_complete']),
      expiresIn: jsonIntOr(json['expires_in'], 600),
      interval: jsonIntOr(json['interval'], 5).clamp(1, 60),
    );
  }
}

/// Generates a cryptographically secure PKCE S256 pair (RFC 7636).
PkcePair generatePkcePair({Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(48, (_) => rng.nextInt(256));
  final verifier = _base64UrlNoPad(bytes);
  final digest = sha256.convert(utf8.encode(verifier));
  final challenge = _base64UrlNoPad(digest.bytes);
  return PkcePair(
    codeVerifier: verifier,
    codeChallenge: challenge,
  );
}

/// Generates a cryptographically random URL-safe OAuth `state` parameter.
String generateOAuthState({int byteLength = 24, Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(byteLength, (_) => rng.nextInt(256));
  return _base64UrlNoPad(bytes);
}

/// Constant-time string comparison to avoid timing leaks on OAuth `state`.
bool constantTimeEquals(String a, String b) {
  final aBytes = utf8.encode(a);
  final bBytes = utf8.encode(b);
  var diff = aBytes.length ^ bBytes.length;
  final minLen = aBytes.length < bBytes.length ? aBytes.length : bBytes.length;
  for (var i = 0; i < minLen; i++) {
    diff |= aBytes[i] ^ bBytes[i];
  }
  return diff == 0;
}

String _base64UrlNoPad(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

/// Full OAuth 2.0 client for `account.fuckuestc.com` supporting:
/// - PKCE S256 authorization URL generation & Android Custom Tabs deep-link
///   callback parsing (`com.fuckuestc.app://oauth/callback`)
/// - Desktop loopback callback server (`127.0.0.1:0`)
/// - Device Code flow (`POST /oauth/device_authorization` + polling)
/// - Singleflight token refresh mutex (refresh `<= 60s` before expiry or on 401)
class OAuthService {
  OAuthService({
    required this.config,
    required this.vault,
    ProxyEndpointConfig proxyConfig = ProxyEndpointConfig.system,
    Dio? dio,
    DateTime Function()? clock,
  })  : _proxyConfig = proxyConfig,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 20),
                headers: <String, String>{
                  'Accept': 'application/json',
                  'User-Agent': config.userAgent,
                },
                validateStatus: (status) => status != null && status < 600,
              ),
            ),
        _clock = clock ?? _defaultUtcClock {
    if (dio == null) {
      ProxyRouter.applyToDio(_dio, proxyConfig);
    }
  }

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  final AppConfig config;
  final SecureVault vault;
  final Dio _dio;
  final DateTime Function() _clock;
  ProxyEndpointConfig _proxyConfig;

  ProxyEndpointConfig get proxyConfig => _proxyConfig;

  /// Updates OAuth HTTP proxy routing (aligned with Client 1 / FuckUESTC proxy).
  void updateProxyConfig(ProxyEndpointConfig proxyConfig) {
    _proxyConfig = proxyConfig;
    ProxyRouter.applyToDio(_dio, proxyConfig);
  }

  Future<OAuthTokens?>? _inflightRefresh;
  int _inflightRefreshGen = -1;
  int _sessionGeneration = 0;

  /// Builds the `/oauth/authorize` URI with PKCE S256 parameters.
  Uri buildAuthorizeUri({
    required String redirectUri,
    required PkcePair pkce,
    required String state,
    String? scope,
  }) {
    final base = Uri.parse(config.oauthAuthorizeEndpoint);
    return base.replace(
      queryParameters: <String, String>{
        'response_type': 'code',
        'client_id': config.oauthClientId,
        'redirect_uri': redirectUri,
        'scope': (scope ?? config.oauthScopes).trim(),
        'state': state,
        'code_challenge': pkce.codeChallenge,
        'code_challenge_method': pkce.codeChallengeMethod,
      },
    );
  }

  /// Parses & validates an incoming OAuth redirect URI (such as Android
  /// Custom Tabs `com.fuckuestc.app://oauth/callback?code=...&state=...`).
  OAuthCallbackResult parseAuthorizationCallback(
    Uri callbackUri, {
    required String expectedState,
    String? expectedRedirectUri,
  }) {
    final expected = Uri.parse(expectedRedirectUri ?? config.oauthRedirectUri);
    final schemeMatches =
        callbackUri.scheme.toLowerCase() == expected.scheme.toLowerCase();
    final hostMatches =
        callbackUri.host.toLowerCase() == expected.host.toLowerCase();
    final pathMatches = _normalizePath(callbackUri.path) ==
        _normalizePath(expected.path);
    if (!schemeMatches || !hostMatches || !pathMatches) {
      throw const OAuthException(
        'INVALID_REDIRECT_URI',
        'OAuth 回调地址与客户端配置不匹配。',
      );
    }

    final params = callbackUri.queryParameters;
    final returnedState = params['state'] ?? '';
    if (returnedState.isEmpty ||
        !constantTimeEquals(returnedState, expectedState)) {
      throw const OAuthException(
        'STATE_MISMATCH',
        'OAuth 回调 state 校验失败，请重试登录。',
      );
    }

    final err = (params['error'] ?? '').trim();
    if (err.isNotEmpty) {
      final desc = (params['error_description'] ?? '').trim();
      throw OAuthException(
        err.toUpperCase(),
        desc.isNotEmpty ? desc : 'OAuth 授权失败：$err',
      );
    }

    final code = (params['code'] ?? '').trim();
    if (code.isEmpty) {
      throw const OAuthException(
        'MISSING_CODE',
        'OAuth 回调未包含授权码。',
      );
    }

    return OAuthCallbackResult(code: code, state: returnedState);
  }

  /// Runs the RFC 8252 Desktop Loopback PKCE login flow (`127.0.0.1:0`).
  Future<OAuthTokens> loginWithLoopback({
    required Future<void> Function(Uri authorizeUri) openBrowser,
    String? scope,
    Duration timeout = const Duration(seconds: 180),
  }) async {
    final pkce = generatePkcePair();
    final state = generateOAuthState();

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}/callback';
    final callbackCompleter = Completer<Uri>();

    final subscription = server.listen((HttpRequest req) async {
      try {
        if (req.uri.path != '/callback') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          return;
        }
        final callbackUri = Uri.parse('http://127.0.0.1:${server.port}${req.uri}');
        var okForBrowser = false;
        try {
          parseAuthorizationCallback(
            callbackUri,
            expectedState: state,
            expectedRedirectUri: redirectUri,
          );
          okForBrowser = true;
        } catch (_) {
          okForBrowser = false;
        }
        req.response.statusCode =
            okForBrowser ? HttpStatus.ok : HttpStatus.badRequest;
        req.response.headers.contentType = ContentType.html;
        req.response.headers.set('Cache-Control', 'no-store');
        req.response.write(
          okForBrowser
              ? '<!doctype html><html><meta charset="utf-8"><body style="font-family:system-ui;padding:2rem"><h2>登录授权成功</h2><p>已收到授权码，正在完成客户端登录，可以关闭此标签页。</p></body></html>'
              : '<!doctype html><html><meta charset="utf-8"><body style="font-family:system-ui;padding:2rem"><h2>授权未完成</h2><p>回调校验未通过或授权已取消，请返回清水河畔客户端查看详情。</p></body></html>',
        );
        await req.response.close();
        if (okForBrowser && !callbackCompleter.isCompleted) {
          callbackCompleter.complete(callbackUri);
        } else if (!okForBrowser && !callbackCompleter.isCompleted) {
          // Only complete on explicit OAuth error responses that match our
          // expected state; ignore bogus / mismatched-state requests so a stray
          // tab or probe cannot abort a live login flow.
          final returnedState = callbackUri.queryParameters['state'] ?? '';
          final err = (callbackUri.queryParameters['error'] ?? '').trim();
          if (err.isNotEmpty &&
              returnedState.isNotEmpty &&
              constantTimeEquals(returnedState, state)) {
            callbackCompleter.complete(callbackUri);
          }
        }
      } catch (_) {
        // Ignore socket write errors after browser tab closes.
      }
    });

    try {
      final authUri = buildAuthorizeUri(
        redirectUri: redirectUri,
        pkce: pkce,
        state: state,
        scope: scope,
      );
      await openBrowser(authUri);

      final callbackUri = await callbackCompleter.future.timeout(
        timeout,
        onTimeout: () => throw const OAuthException(
          'CALLBACK_TIMEOUT',
          '等待浏览器 OAuth 登录回调超时，请重试或改用设备码登录。',
        ),
      );

      final parsed = parseAuthorizationCallback(
        callbackUri,
        expectedState: state,
        expectedRedirectUri: redirectUri,
      );
      return await exchangeAuthorizationCode(
        code: parsed.code,
        redirectUri: redirectUri,
        codeVerifier: pkce.codeVerifier,
      );
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  }

  /// Exchanges an authorization code + PKCE verifier at `POST /oauth/token`
  /// and persists the resulting [OAuthTokens] in [SecureVault].
  Future<OAuthTokens> exchangeAuthorizationCode({
    required String code,
    required String redirectUri,
    required String codeVerifier,
  }) async {
    final startGen = _sessionGeneration;
    final resp = await _postTokenForm(<String, String>{
      'grant_type': 'authorization_code',
      'client_id': config.oauthClientId,
      'code': code,
      'redirect_uri': redirectUri,
      'code_verifier': codeVerifier,
    });
    if (_sessionGeneration != startGen) {
      throw const OAuthException('CANCELLED', '登录状态已变更，已丢弃过期授权回调。');
    }
    final tokens = OAuthTokens.fromTokenEndpoint(
      resp,
      clientId: config.oauthClientId,
      now: _clock(),
    );
    if (tokens.accessToken.trim().isEmpty) {
      throw const OAuthException(
        'INVALID_TOKEN_RESPONSE',
        'OAuth 令牌响应缺少 access_token。',
      );
    }
    _sessionGeneration++;
    _inflightRefresh = null;
    _inflightRefreshGen = -1;
    await vault.writeOAuthTokens(tokens);
    await vault.clearPendingOAuthPkce();
    // Clear any previously saved password credentials so signing into another
    // account via browser PKCE can never silently fall back to an older user.
    await vault.clearMainAccountCreds();
    return tokens;
  }

  /// First-party native password login (`POST /oauth/token` with
  /// `grant_type=password`), optionally storing credentials in the OS-encrypted
  /// [SecureVault] so expired OAuth sessions can auto-relogin silently.
  Future<OAuthTokens> loginWithPassword({
    required String username,
    required String password,
    String? scope,
    bool savePasswordLocally = false,
  }) async {
    final cleanUser = username.trim();
    if (cleanUser.isEmpty || password.isEmpty) {
      throw const OAuthException('INVALID_INPUT', '请输入账号名和密码。');
    }
    final resp = await _postTokenForm(<String, String>{
      'grant_type': 'password',
      'client_id': config.oauthClientId,
      'username': cleanUser,
      'password': password,
      'scope': (scope ?? config.oauthScopes).trim(),
    });
    final tokens = OAuthTokens.fromTokenEndpoint(
      resp,
      clientId: config.oauthClientId,
      now: _clock(),
    );
    if (tokens.accessToken.trim().isEmpty) {
      throw const OAuthException(
        'INVALID_TOKEN_RESPONSE',
        'OAuth 令牌响应缺少 access_token。',
      );
    }
    _sessionGeneration++;
    _inflightRefresh = null;
    _inflightRefreshGen = -1;
    await vault.writeOAuthTokens(tokens);
    await vault.clearPendingOAuthPkce();
    if (savePasswordLocally) {
      await vault.writeMainAccountCreds(
        MainAccountCredentials(username: cleanUser, password: password),
      );
    } else {
      await vault.clearMainAccountCreds();
    }
    return tokens;
  }

  /// Attempts one-shot silent re-login using locally saved encrypted
  /// FuckUESTC credentials. Clears stored credentials on `INVALID_GRANT` so
  /// changed passwords never trigger repeated failed login attempts.
  Future<OAuthTokens?> tryAutoLoginFromSavedCredentials() async {
    final creds = await vault.readMainAccountCreds();
    if (creds == null || !creds.isValid) return null;
    try {
      return await loginWithPassword(
        username: creds.username,
        password: creds.password,
        savePasswordLocally: true,
      );
    } on OAuthException catch (err) {
      final code = err.code.toUpperCase();
      if (code == 'INVALID_GRANT' ||
          code == 'UNAUTHORIZED_CLIENT' ||
          code == 'ACCESS_DENIED') {
        await vault.clearMainAccountCreds();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Starts OAuth 2.0 Device Authorization Grant (`POST /oauth/device_authorization`).
  Future<DeviceAuthorizationResponse> startDeviceAuthorization({
    String? scope,
  }) async {
    final response = await _dio.post<dynamic>(
      config.oauthDeviceAuthorizationEndpoint,
      data: <String, String>{
        'client_id': config.oauthClientId,
        'scope': (scope ?? config.oauthScopes).trim(),
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    final payload = _decodeJsonBody(response.data);
    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300 || payload == null) {
      final errDesc = jsonString(payload?['error_description']) ??
          jsonString(payload?['message']) ??
          '请求设备登录码失败（HTTP $status）。';
      throw OAuthException('DEVICE_AUTH_FAILED', errDesc);
    }
    final parsed = DeviceAuthorizationResponse.fromJson(payload);
    if (parsed.deviceCode.isEmpty || parsed.userCode.isEmpty) {
      throw const OAuthException(
        'INVALID_DEVICE_AUTH_RESPONSE',
        '设备码接口返回字段不完整。',
      );
    }
    return parsed;
  }

  /// Polls `POST /oauth/token` until the user approves the device login, the
  /// code expires, or [isCancelled] returns true.
  Future<OAuthTokens> pollDeviceToken(
    DeviceAuthorizationResponse auth, {
    Future<void> Function(Duration delay)? sleepFn,
    bool Function()? isCancelled,
  }) async {
    final sleep = sleepFn ?? Future<void>.delayed;
    var intervalSec = auth.interval;
    final deadline = _clock().add(Duration(seconds: auth.expiresIn));
    final pollGen = _sessionGeneration;

    while (true) {
      if (isCancelled != null && isCancelled()) {
        throw const OAuthException('CANCELLED', '已取消设备码登录。');
      }
      if (!_clock().isBefore(deadline)) {
        throw const OAuthException(
          'EXPIRED_TOKEN',
          '设备登录码已过期，请重新获取。',
        );
      }
      await sleep(Duration(seconds: intervalSec));
      if (isCancelled != null && isCancelled()) {
        throw const OAuthException('CANCELLED', '已取消设备码登录。');
      }

      final response = await _dio.post<dynamic>(
        config.oauthTokenEndpoint,
        data: <String, String>{
          'grant_type': kDeviceCodeGrantType,
          'client_id': config.oauthClientId,
          'device_code': auth.deviceCode,
        },
        options: Options(contentType: Headers.formUrlEncodedContentType),
      );
      if (isCancelled != null && isCancelled()) {
        throw const OAuthException('CANCELLED', '已取消设备码登录。');
      }
      final status = response.statusCode ?? 0;
      final payload = _decodeJsonBody(response.data);

      if (status >= 200 && status < 300 && payload != null) {
        final tokens = OAuthTokens.fromTokenEndpoint(
          payload,
          clientId: config.oauthClientId,
          now: _clock(),
        );
        if (tokens.accessToken.trim().isEmpty) {
          throw const OAuthException(
            'INVALID_TOKEN_RESPONSE',
            'OAuth 令牌响应缺少 access_token。',
          );
        }
        if ((isCancelled != null && isCancelled()) ||
            _sessionGeneration != pollGen) {
          throw const OAuthException('CANCELLED', '登录会话已变更，已放弃保存旧设备码令牌。');
        }
        _sessionGeneration++;
        _inflightRefresh = null;
        _inflightRefreshGen = -1;
        await vault.writeOAuthTokens(tokens);
        await vault.clearPendingOAuthPkce();
        await vault.clearMainAccountCreds();
        return tokens;
      }

      final errCode = (jsonString(payload?['error']) ?? '').toLowerCase();
      if (errCode == 'authorization_pending') {
        continue;
      }
      if (errCode == 'slow_down') {
        intervalSec = (intervalSec + 5).clamp(1, 60);
        continue;
      }
      if (errCode == 'expired_token') {
        throw const OAuthException(
          'EXPIRED_TOKEN',
          '设备登录码已过期，请重新获取。',
        );
      }
      if (errCode == 'access_denied') {
        throw const OAuthException('ACCESS_DENIED', '用户拒绝了本次设备授权。');
      }
      final errDesc = jsonString(payload?['error_description']) ??
          jsonString(payload?['message']) ??
          '设备码轮询失败（HTTP $status）。';
      throw OAuthException(
        errCode.isEmpty ? 'DEVICE_POLL_FAILED' : errCode.toUpperCase(),
        errDesc,
      );
    }
  }

  /// Returns a valid Bearer access token, proactively refreshing when within
  /// `<= 60s` of expiry (or when [forceRefresh] is true, e.g. after HTTP 401).
  ///
  /// When [failedAccessToken] is supplied alongside [forceRefresh], if another
  /// concurrent request has already rotated the token to a newer valid value,
  /// this immediately returns the newer token without causing a redundant
  /// refresh rotation.
  ///
  /// Uses a generation-scoped singleflight mutex so concurrent requests share
  /// one refresh roundtrip and stale refreshes can NEVER resurrect a signed-out
  /// session or clobber a newly signed-in account.
  /// Current monotonic OAuth session generation, incremented on login/logout.
  int get sessionGeneration => _sessionGeneration;

  Future<String?> getValidAccessToken({
    bool forceRefresh = false,
    String? failedAccessToken,
    int? expectedGeneration,
  }) async {
    final gen = _sessionGeneration;
    if (expectedGeneration != null && gen != expectedGeneration) {
      return null;
    }
    final tokens = await vault.readOAuthTokens();
    if (tokens == null || _sessionGeneration != gen) return null;

    // Late-arriving 401 on a superseded access token within the SAME session:
    // reuse the already-rotated valid token directly instead of triggering
    // another refresh rotation.
    if (forceRefresh &&
        failedAccessToken != null &&
        failedAccessToken.isNotEmpty &&
        tokens.accessToken != failedAccessToken &&
        !tokens.isExpiredOrExpiringSoon(now: _clock())) {
      return tokens.accessToken;
    }

    final needsRefresh = forceRefresh ||
        tokens.isExpiredOrExpiringSoon(
          now: _clock(),
        );
    if (!needsRefresh) {
      return tokens.accessToken;
    }

    if (!tokens.canRefresh) {
      if (forceRefresh ||
          tokens.isExpiredOrExpiringSoon(
            now: _clock(),
            leeway: Duration.zero,
          )) {
        final refreshed = await _refreshSingleflight(tokens, generation: gen);
        if (_sessionGeneration != gen) return null;
        return refreshed?.accessToken;
      }
      return tokens.accessToken;
    }

    final refreshed = await _refreshSingleflight(tokens, generation: gen);
    if (_sessionGeneration != gen) return null;
    return refreshed?.accessToken;
  }

  /// Clears stored FuckUESTC OAuth credentials and invalidates any in-flight
  /// refresh so stale network responses can never write old tokens back.
  Future<void> signOut({bool clearSavedCredentials = true}) async {
    _sessionGeneration++;
    _inflightRefresh = null;
    _inflightRefreshGen = -1;
    await vault.clearOAuthTokens();
    await vault.clearPendingOAuthPkce();
    if (clearSavedCredentials) {
      await vault.clearMainAccountCreds();
    }
  }

  Future<OAuthTokens?> _trySavedPasswordRelogin({required int generation}) async {
    if (_sessionGeneration != generation) return null;
    final creds = await vault.readMainAccountCreds();
    if (creds == null || !creds.isValid || _sessionGeneration != generation) {
      return null;
    }
    try {
      final resp = await _postTokenForm(<String, String>{
        'grant_type': 'password',
        'client_id': config.oauthClientId,
        'username': creds.username.trim(),
        'password': creds.password,
        'scope': config.oauthScopes.trim(),
      });
      if (_sessionGeneration != generation) return null;
      final tokens = OAuthTokens.fromTokenEndpoint(
        resp,
        clientId: config.oauthClientId,
        now: _clock(),
      );
      if (tokens.accessToken.trim().isEmpty) return null;
      await vault.writeOAuthTokens(tokens);
      return tokens;
    } on OAuthException catch (err) {
      final code = err.code.toUpperCase();
      if (_sessionGeneration == generation &&
          (code == 'INVALID_GRANT' ||
              code == 'UNAUTHORIZED_CLIENT' ||
              code == 'ACCESS_DENIED')) {
        await vault.clearMainAccountCreds();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<OAuthTokens?> _refreshSingleflight(
    OAuthTokens current, {
    required int generation,
  }) {
    final existing = _inflightRefresh;
    if (existing != null && _inflightRefreshGen == generation) {
      return existing;
    }

    late final Future<OAuthTokens?> future;
    future = _performRefresh(current, generation: generation).whenComplete(() {
      if (identical(_inflightRefresh, future)) {
        _inflightRefresh = null;
        _inflightRefreshGen = -1;
      }
    });
    _inflightRefresh = future;
    _inflightRefreshGen = generation;
    return future;
  }

  Future<OAuthTokens?> _performRefresh(
    OAuthTokens current, {
    required int generation,
  }) async {
    final refreshToken = (current.refreshToken ?? '').trim();
    if (refreshToken.isEmpty) {
      final relogged = await _trySavedPasswordRelogin(generation: generation);
      if (relogged != null) return relogged;
      if (_sessionGeneration == generation) {
        final stored = await vault.readOAuthTokens();
        if (_sessionGeneration == generation &&
            stored != null &&
            stored.accessToken == current.accessToken) {
          await vault.clearOAuthTokens();
        }
      }
      throw const OAuthRefreshExpiredException();
    }

    final response = await _dio.post<dynamic>(
      config.oauthTokenEndpoint,
      data: <String, String>{
        'grant_type': 'refresh_token',
        'client_id': current.clientId ?? config.oauthClientId,
        'refresh_token': refreshToken,
      },
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );

    // Session was signed out or switched while refresh was in flight: drop
    // silently without mutating the new session's Vault.
    if (_sessionGeneration != generation) {
      return null;
    }

    final status = response.statusCode ?? 0;
    final payload = _decodeJsonBody(response.data);

    if (status >= 200 && status < 300 && payload != null) {
      final next = OAuthTokens.fromTokenEndpoint(
        payload,
        previousRefreshToken: refreshToken,
        clientId: current.clientId ?? config.oauthClientId,
        now: _clock(),
      );
      if (next.accessToken.trim().isEmpty) {
        throw const OAuthException(
          'INVALID_TOKEN_RESPONSE',
          '刷新令牌响应缺少 access_token。',
        );
      }
      if (_sessionGeneration != generation) {
        return null;
      }
      await vault.writeOAuthTokens(next);
      return next;
    }

    final errCode = (jsonString(payload?['error']) ?? '').toLowerCase();
    if (status == 400 ||
        status == 401 ||
        errCode == 'invalid_grant' ||
        errCode == 'invalid_token') {
      final relogged = await _trySavedPasswordRelogin(generation: generation);
      if (relogged != null) {
        return relogged;
      }
      if (_sessionGeneration == generation) {
        final stored = await vault.readOAuthTokens();
        if (_sessionGeneration == generation &&
            stored != null &&
            stored.refreshToken == refreshToken) {
          await vault.clearOAuthTokens();
        }
      }
      throw const OAuthRefreshExpiredException();
    }

    throw OAuthException(
      'REFRESH_FAILED',
      jsonString(payload?['error_description']) ??
          '刷新 OAuth 令牌失败（HTTP $status）。',
      isTransient: status >= 500 || status == 429,
    );
  }

  Future<Map<String, dynamic>> _postTokenForm(Map<String, String> form) async {
    final response = await _dio.post<dynamic>(
      config.oauthTokenEndpoint,
      data: form,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    final status = response.statusCode ?? 0;
    final payload = _decodeJsonBody(response.data);
    if (status < 200 || status >= 300 || payload == null) {
      final errCode =
          (jsonString(payload?['error']) ?? 'TOKEN_EXCHANGE_FAILED')
              .toUpperCase();
      final errDesc = jsonString(payload?['error_description']) ??
          jsonString(payload?['message']) ??
          'OAuth 令牌交换失败（HTTP $status）。';
      throw OAuthException(errCode, errDesc);
    }
    return payload;
  }

  Map<String, dynamic>? _decodeJsonBody(Object? raw) {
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

  static String _normalizePath(String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return '/';
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }
}
