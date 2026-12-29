import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      ...?headers,
    },
  );
}

ResponseBody _textResponse(
  String body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    body,
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      ...?headers,
    },
  );
}

void main() {
  group('SecureVault namespace isolation', () {
    test('oauth_tokens and hepan_direct_session are completely isolated',
        () async {
      final backing = MemoryKeyValueVault();
      final vault = SecureVault(backing: backing);

      final oauth = OAuthTokens(
        accessToken: 'mcp_oauth_abc123',
        refreshToken: 'mcp_refresh_xyz789',
        expiresAt: DateTime.utc(2026, 12, 30),
      );
      final hepan = HepanDirectSession(
        bbsUid: 10086,
        bbsUsername: 'river_user',
        authorization: 'newbbs_tok_123',
        cookie: 'v3hW_2132_auth=abc; newbbs_a0th=def',
        refreshedAt: DateTime.utc(2026, 12, 29),
      );

      await vault.writeOAuthTokens(oauth);
      await vault.writeHepanSession(hepan);

      expect(await vault.readOAuthTokens(), oauth);
      expect(await vault.readHepanSession(), hepan);

      await vault.clearOAuthTokens();
      expect(await vault.readOAuthTokens(), isNull);
      expect(await vault.readHepanSession(), hepan);

      // Corrupt JSON fails closed to null.
      await backing.write(SecureVault.hepanDirectSessionKey, '{bad-json');
      expect(await vault.readHepanSession(), isNull);
    });
  });

  group('OAuthService PKCE, Loopback, Device Code & Singleflight Refresh', () {
    test('generatePkcePair follows RFC 7636 S256', () {
      final pkce = generatePkcePair();
      expect(pkce.codeChallengeMethod, 'S256');
      expect(pkce.codeVerifier.length, greaterThanOrEqualTo(43));
      expect(pkce.codeVerifier.contains('='), isFalse);
      final expected = base64Url
          .encode(sha256.convert(utf8.encode(pkce.codeVerifier)).bytes)
          .replaceAll('=', '');
      expect(pkce.codeChallenge, expected);
      expect(constantTimeEquals('abc', 'abc'), isTrue);
      expect(constantTimeEquals('abc', 'abd'), isFalse);
      expect(constantTimeEquals('abc', 'ab'), isFalse);
    });

    test('parseAuthorizationCallback validates Android Custom Tabs deep link',
        () {
      final service = OAuthService(
        config: const AppConfig(),
        vault: SecureVault(backing: MemoryKeyValueVault()),
      );

      final ok = service.parseAuthorizationCallback(
        Uri.parse('com.fuckuestc.app://oauth/callback?code=AUTH123&state=ST99'),
        expectedState: 'ST99',
      );
      expect(ok.code, 'AUTH123');
      expect(ok.state, 'ST99');

      expect(
        () => service.parseAuthorizationCallback(
          Uri.parse('https://evil.com/oauth/callback?code=AUTH123&state=ST99'),
          expectedState: 'ST99',
        ),
        throwsA(
          isA<OAuthException>().having((e) => e.code, 'code', 'INVALID_REDIRECT_URI'),
        ),
      );

      expect(
        () => service.parseAuthorizationCallback(
          Uri.parse('com.fuckuestc.app://oauth/callback?code=AUTH123&state=WRONG'),
          expectedState: 'ST99',
        ),
        throwsA(
          isA<OAuthException>().having((e) => e.code, 'code', 'STATE_MISMATCH'),
        ),
      );

      expect(
        () => service.parseAuthorizationCallback(
          Uri.parse(
            'com.fuckuestc.app://oauth/callback?error=access_denied&state=ST99',
          ),
          expectedState: 'ST99',
        ),
        throwsA(
          isA<OAuthException>().having((e) => e.code, 'code', 'ACCESS_DENIED'),
        ),
      );
    });

    test('desktop loopback PKCE server exchanges code and persists tokens',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      String? seenVerifier;
      dio.httpClientAdapter = _MockAdapter((options) async {
        expect(options.path, 'https://account.fuckuestc.com/oauth/token');
        final data = options.data as Map<dynamic, dynamic>;
        expect(data['grant_type'], 'authorization_code');
        expect(data['client_id'], 'fuckuestc-app');
        expect(data['code'], 'LOOPBACK_CODE_77');
        seenVerifier = data['code_verifier'] as String?;
        return _jsonResponse(<String, dynamic>{
          'access_token': 'mcp_oauth_loopback_ok',
          'refresh_token': 'mcp_refresh_loopback_ok',
          'expires_in': 3600,
          'scope': 'read write',
        });
      });

      final service = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final tokens = await service.loginWithLoopback(
        openBrowser: (authUri) async {
          final redirect = Uri.parse(authUri.queryParameters['redirect_uri']!);
          final state = authUri.queryParameters['state']!;
          expect(redirect.host, '127.0.0.1');
          expect(redirect.path, '/callback');
          final client = HttpClient();
          try {
            final req = await client.getUrl(
              redirect.replace(
                queryParameters: <String, String>{
                  'code': 'LOOPBACK_CODE_77',
                  'state': state,
                },
              ),
            );
            final resp = await req.close();
            expect(resp.statusCode, 200);
            expect(resp.headers.value('cache-control'), contains('no-store'));
            await resp.drain<void>();
          } finally {
            client.close(force: true);
          }
        },
      );

      expect(seenVerifier, isNotNull);
      expect(tokens.accessToken, 'mcp_oauth_loopback_ok');
      expect((await vault.readOAuthTokens())?.refreshToken, 'mcp_refresh_loopback_ok');
    });

    test('Device Code flow handles authorization_pending -> slow_down -> token',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      var pollCalls = 0;
      dio.httpClientAdapter = _MockAdapter((options) async {
        if (options.path.endsWith('/oauth/device_authorization')) {
          return _jsonResponse(<String, dynamic>{
            'device_code': 'dev_code_1',
            'user_code': 'ABCD-1234',
            'verification_uri': 'https://account.fuckuestc.com/device',
            'expires_in': 600,
            'interval': 2,
          });
        }
        pollCalls++;
        if (pollCalls == 1) {
          return _jsonResponse(
            <String, dynamic>{'error': 'authorization_pending'},
            statusCode: 400,
          );
        }
        if (pollCalls == 2) {
          return _jsonResponse(
            <String, dynamic>{'error': 'slow_down'},
            statusCode: 400,
          );
        }
        return _jsonResponse(<String, dynamic>{
          'access_token': 'mcp_oauth_device_ok',
          'refresh_token': 'mcp_refresh_device_ok',
          'expires_in': 3600,
        });
      });

      final service = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final deviceAuth = await service.startDeviceAuthorization();
      expect(deviceAuth.userCode, 'ABCD-1234');

      final slept = <Duration>[];
      final tokens = await service.pollDeviceToken(
        deviceAuth,
        sleepFn: (d) async => slept.add(d),
      );
      expect(tokens.accessToken, 'mcp_oauth_device_ok');
      expect(slept, <Duration>[
        const Duration(seconds: 2),
        const Duration(seconds: 2),
        const Duration(seconds: 7),
      ]);
    });

    test('singleflight refresh mutex coalesces concurrent refreshes', () async {
      final now = DateTime.utc(2026, 12, 29, 12);
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeOAuthTokens(
        OAuthTokens(
          accessToken: 'mcp_oauth_expiring',
          refreshToken: 'mcp_refresh_1',
          // 30s left -> within 60s proactive refresh leeway!
          expiresAt: now.add(const Duration(seconds: 30)),
        ),
      );

      var refreshRequests = 0;
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _MockAdapter((options) async {
        refreshRequests++;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        return _jsonResponse(<String, dynamic>{
          'access_token': 'mcp_oauth_refreshed_v2',
          'refresh_token': 'mcp_refresh_2',
          'expires_in': 3600,
        });
      });

      final service = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
        clock: () => now,
      );

      final results = await Future.wait<String?>(
        List<Future<String?>>.generate(5, (_) => service.getValidAccessToken()),
      );

      expect(refreshRequests, 1);
      expect(results, everyElement('mcp_oauth_refreshed_v2'));
      expect((await vault.readOAuthTokens())?.refreshToken, 'mcp_refresh_2');
    });

    test('invalid_grant clears OAuth vault and throws OAuthRefreshExpiredException',
        () async {
      final now = DateTime.utc(2026, 12, 29, 12);
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeOAuthTokens(
        OAuthTokens(
          accessToken: 'mcp_oauth_expired',
          refreshToken: 'mcp_refresh_revoked',
          expiresAt: now.subtract(const Duration(minutes: 5)),
        ),
      );

      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _MockAdapter((_) async {
        return _jsonResponse(
          <String, dynamic>{'error': 'invalid_grant'},
          statusCode: 400,
        );
      });

      final service = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
        clock: () => now,
      );

      await expectLater(
        service.getValidAccessToken(),
        throwsA(isA<OAuthRefreshExpiredException>()),
      );
      expect(await vault.readOAuthTokens(), isNull);
    });
  });

  group('HepanAuthService form login, WebView adopt & mismatch guard', () {
    test('native form login performs 2-step token exchange without storing password',
        () async {
      final backing = MemoryKeyValueVault();
      final vault = SecureVault(backing: backing);
      final dio = Dio(BaseOptions(validateStatus: (_) => true));

      var step = 0;
      dio.httpClientAdapter = _MockAdapter((options) async {
        step++;
        if (options.path.contains('member.php') && options.method == 'GET') {
          return _textResponse(
            '<form method="post" action="member.php?mod=logging&amp;action=login&amp;loginsubmit=yes&amp;loginhash=L123">'
            '<input type="hidden" name="formhash" value="FH8899" />'
            '<input name="username" /><input name="password" />'
            '</form>',
            headers: <String, List<String>>{
              'set-cookie': <String>['v3hW_2132_saltkey=SALT1; Path=/; HttpOnly'],
            },
          );
        }
        if (options.path.contains('loginsubmit=yes') && options.method == 'POST') {
          expect(options.followRedirects, isFalse);
          final body = options.data as Map<dynamic, dynamic>;
          expect(body['formhash'], 'FH8899');
          expect(body['username'], 'river_user');
          return _textResponse(
            '<script>succeedhandle_login("index.php", "欢迎回来", {"uid":"8848","username":"river_user"});</script>',
            headers: <String, List<String>>{
              'set-cookie': <String>['v3hW_2132_auth=AUTHCOOKIE1; Path=/; HttpOnly'],
            },
          );
        }
        if (options.path.endsWith('/_/index') &&
            options.headers['Authorization'] == null) {
          return _jsonResponse(
            <String, dynamic>{'code': 0, 'data': <String, dynamic>{}},
            headers: <String, List<String>>{
              'set-cookie': <String>['newbbs_a0th=A0TH_VAL; Path=/; HttpOnly'],
            },
          );
        }
        if (options.path.endsWith('/_/auth/adoptLegacyAuth')) {
          expect(options.headers['X-UESTC-BBS'], '1');
          expect(options.headers['Cookie'], contains('v3hW_2132_auth=AUTHCOOKIE1'));
          expect(options.headers['Cookie'], contains('newbbs_a0th=A0TH_VAL'));
          return _jsonResponse(<String, dynamic>{
            'code': 0,
            'data': <String, dynamic>{'authorization': 'ADOPTED_AUTH_JWT'},
          });
        }
        if (options.path.endsWith('/_/index') &&
            options.headers['Authorization'] == 'ADOPTED_AUTH_JWT') {
          return _jsonResponse(<String, dynamic>{
            'code': 0,
            'user': <String, dynamic>{'uid': 8848, 'username': '清水河测试号'},
          });
        }
        fail('Unexpected request: ${options.method} ${options.uri}');
      });

      final service = HepanAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final session = await service.loginWithPassword(
        username: 'river_user',
        password: 'SuperSecretPassword!99',
      );
      expect(step, 5);
      expect(session.bbsUid, 8848);
      expect(session.bbsUsername, '清水河测试号');
      expect(session.authorization, 'ADOPTED_AUTH_JWT');
      expect(session.authChannel, 'form');

      // CRITICAL: password MUST NEVER be persisted anywhere in the vault!
      for (final rawVal in backing.debugSnapshot.values) {
        expect(rawVal, isNot(contains('SuperSecretPassword!99')));
      }
    });

    test('rejects cross-origin form action and classifies captcha/secq/rate-limit',
        () async {
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _MockAdapter((_) async {
        return _textResponse(
          '<form action="https://evil.example.com/steal">'
          '<input name="formhash" value="abc" />'
          '<input name="username" /><input name="password" />'
          '</form>',
        );
      });

      final service = HepanAuthService(
        config: const AppConfig(),
        vault: SecureVault(backing: MemoryKeyValueVault()),
        dio: dio,
      );

      await expectLater(
        service.loginWithPassword(username: 'u', password: 'p'),
        throwsA(
          isA<HepanAuthException>()
              .having((e) => e.code, 'code', 'UPSTREAM_ORIGIN_REJECTED'),
        ),
      );

      final captcha = HepanAuthService.classifyLoginFailure('请输入正确的验证码 seccode');
      expect(captcha.code, 'UPSTREAM_CAPTCHA_REQUIRED');
      expect(captcha.suggestWebView, isTrue);

      final secq = HepanAuthService.classifyLoginFailure('安全提问回答错误');
      expect(secq.code, 'UPSTREAM_SECURITY_QUESTION');
      expect(secq.suggestWebView, isTrue);

      final rate = HepanAuthService.classifyLoginFailure('密码错误次数过多，请 15 分钟后再试');
      expect(rate.code, 'UPSTREAM_RATE_LIMITED');

      final badPass = HepanAuthService.classifyLoginFailure('登录失败，密码错误');
      expect(badPass.code, 'INVALID_CREDENTIALS');
    });

    test('checkAccountMatch distinguishes matched, unbound, and mismatch', () {
      final matched = HepanAuthService.checkAccountMatch(
        directUid: 100,
        directUsername: 'alice',
        boundUid: 100,
        boundUsername: 'alice',
      );
      expect(matched.status, AccountMatchStatus.matched);
      expect(matched.canSyncToFuckuestc, isTrue);

      final unbound = HepanAuthService.checkAccountMatch(
        directUid: 100,
        directUsername: 'alice',
      );
      expect(unbound.status, AccountMatchStatus.unbound);
      expect(unbound.canSyncToFuckuestc, isFalse);
      expect(unbound.isMismatch, isFalse);

      final mismatch = HepanAuthService.checkAccountMatch(
        directUid: 200,
        directUsername: 'alt_account',
        boundUid: 100,
        boundUsername: 'main_account',
      );
      expect(mismatch.status, AccountMatchStatus.mismatch);
      expect(mismatch.isMismatch, isTrue);
      expect(mismatch.canSyncToFuckuestc, isFalse);
    });
  });
}
