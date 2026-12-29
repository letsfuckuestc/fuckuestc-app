import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

void main() {
  group('LogRedactor', () {
    test('redacts headers, OAuth/API tokens, Hepan cookies, JSON and form secrets',
        () {
      const rawLog = '''
Authorization: Bearer mcp_oauth_topsecret999
Cookie: v3hW_2132_auth=abcDEF123; newbbs_a0th=xyz987
Set-Cookie: v3hW_2132_saltkey=SECRET_SALT; HttpOnly
body={"access_token":"mcp_oauth_111","refresh_token":"mcp_refresh_222","password":"my_pw"}
key=fuk_abcdef123456&code_verifier=VERIFIER999&token=newbbs_secret_tok
''';
      final redacted = LogRedactor.redactText(rawLog);
      expect(redacted, isNot(contains('topsecret999')));
      expect(redacted, isNot(contains('abcDEF123')));
      expect(redacted, isNot(contains('xyz987')));
      expect(redacted, isNot(contains('SECRET_SALT')));
      expect(redacted, isNot(contains('mcp_oauth_111')));
      expect(redacted, isNot(contains('mcp_refresh_222')));
      expect(redacted, isNot(contains('my_pw')));
      expect(redacted, isNot(contains('abcdef123456')));
      expect(redacted, isNot(contains('VERIFIER999')));
      expect(redacted, isNot(contains('secret_tok')));
      expect(redacted, contains('[REDACTED]'));

      final safeHeaders = LogRedactor.redactHeaders(<String, dynamic>{
        'Authorization': 'Bearer mcp_oauth_xyz',
        'Cookie': 'v3hW_2132_auth=secret',
        'Set-Cookie': 'newbbs_a0th=secret',
        'X-Custom': 'safe-value',
      });
      expect(safeHeaders['Authorization'], 'Bearer [REDACTED]');
      expect(safeHeaders['Cookie'], '[REDACTED]');
      expect(safeHeaders['Set-Cookie'], '[REDACTED]');
      expect(safeHeaders['X-Custom'], 'safe-value');

      expect(LogRedactor.maskTokenPreview('mcp_oauth_12345678'), 'mcp_oauth_1234...');
    });
  });

  group('ProxyRouter independent dual-client routing', () {
    test('separates Client 1 and Client 2 routing and validates URLs', () {
      const dual = DualProxyConfig(
        fuckuestc: ProxyEndpointConfig(
          mode: ProxyMode.custom,
          customUrl: 'http://127.0.0.1:7890',
        ),
      );
      expect(dual.hepanDirect.mode, ProxyMode.direct);
      expect(DualProxyConfig.fromJson(dual.toJson()), dual);

      final bbsUri = Uri.parse('https://bbs.fuckuestc.com/api/latest');
      final hepanUri = Uri.parse('https://bbs.uestc.edu.cn/_/post/review');
      final loopUri = Uri.parse('http://127.0.0.1:18080/callback');

      final env = <String, String>{'https_proxy': 'http://10.0.0.1:8888'};

      // Client 1 uses custom HTTP proxy.
      expect(
        ProxyRouter.resolveFindProxy(bbsUri, dual.fuckuestc, environment: env),
        'PROXY 127.0.0.1:7890',
      );
      // Client 2 is strictly direct even when system env has https_proxy.
      expect(
        ProxyRouter.resolveFindProxy(hepanUri, dual.hepanDirect, environment: env),
        'DIRECT',
      );
      // Loopback ALWAYS bypasses proxy.
      expect(
        ProxyRouter.resolveFindProxy(loopUri, dual.fuckuestc, environment: env),
        'DIRECT',
      );
      // System proxy mode delegates to environment.
      expect(
        ProxyRouter.resolveFindProxy(
          bbsUri,
          ProxyEndpointConfig.system,
          environment: env,
        ),
        contains('10.0.0.1:8888'),
      );

      // SOCKS5 validation
      const socksCfg = ProxyEndpointConfig(
        mode: ProxyMode.custom,
        customUrl: 'socks5://user:pass@127.0.0.1:1080',
      );
      expect(socksCfg.validate(), isNull);
      final parsed = socksCfg.parseCustomUrl()!;
      expect(parsed.isSocks5, isTrue);
      expect(parsed.port, 1080);
      expect(parsed.username, 'user');
      expect(parsed.password, 'pass');

      const badCfg = ProxyEndpointConfig(
        mode: ProxyMode.custom,
        customUrl: 'ftp://not-valid',
      );
      expect(badCfg.validate(), isNotNull);
    });

    test('SOCKS5 tunnel handles real loopback HTTP & auth requests without stream crash',
        () async {
      // 1) Start target loopback HTTP server.
      final targetServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => targetServer.close(force: true));
      unawaited(
        targetServer.forEach((HttpRequest req) async {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(<String, dynamic>{
            'ok': true,
            'path': req.uri.path,
            'via': 'socks5_target',
          }));
          await req.response.close();
        }),
      );

      // 2) Start real RFC 1928 + RFC 1929 SOCKS5 mock proxy on loopback.
      final socksServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(socksServer.close);
      var sawAuth = false;
      String? connectedHost;
      int? connectedPort;

      unawaited(
        socksServer.forEach((Socket client) async {
          final buf = <int>[];
          Completer<void>? waiter;
          var done = false;
          late StreamSubscription<Uint8List> clientSub;

          void wake() {
            final w = waiter;
            if (w != null && !w.isCompleted) {
              waiter = null;
              w.complete();
            }
          }

          clientSub = client.listen(
            (chunk) {
              buf.addAll(chunk);
              wake();
            },
            onDone: () {
              done = true;
              wake();
            },
          );

          Future<List<int>> take(int n) async {
            while (buf.length < n) {
              if (done) throw const SocketException('EOF');
              waiter = Completer<void>();
              await waiter!.future;
            }
            final out = buf.sublist(0, n);
            buf.removeRange(0, n);
            return out;
          }

          try {
            // Greeting
            final hdr = await take(2);
            final methods = await take(hdr[1]);
            if (methods.contains(0x02)) {
              client.add(<int>[0x05, 0x02]);
              await client.flush();
              final authVer = await take(2);
              final user = utf8.decode(await take(authVer[1]));
              final passLen = (await take(1))[0];
              final pass = utf8.decode(await take(passLen));
              sawAuth = user == 'u1' && pass == 'p2';
              client.add(<int>[0x01, sawAuth ? 0x00 : 0x01]);
              await client.flush();
              if (!sawAuth) {
                client.destroy();
                return;
              }
            } else {
              client.add(<int>[0x05, 0x00]);
              await client.flush();
            }

            // CONNECT request
            final req = await take(4);
            expect(req[1], 0x01); // CONNECT
            expect(req[3], 0x03); // DOMAINNAME
            final hostLen = (await take(1))[0];
            final host = utf8.decode(await take(hostLen));
            final portBytes = await take(2);
            final port = (portBytes[0] << 8) | portBytes[1];
            connectedHost = host;
            connectedPort = port;

            final upstream = await Socket.connect(host, port);
            // Reply: succeeded, IPv4 127.0.0.1:0
            client.add(<int>[0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
            await client.flush();

            if (buf.isNotEmpty) {
              upstream.add(Uint8List.fromList(buf));
              buf.clear();
            }
            clientSub.onData(upstream.add);
            clientSub.onDone(upstream.close);
            upstream.listen(
              client.add,
              onDone: client.close,
              onError: (_) => client.destroy(),
            );
          } catch (_) {
            unawaited(clientSub.cancel());
            client.destroy();
          }
        }),
      );

      final dio = Dio();
      ProxyRouter.applyToDio(
        dio,
        ProxyEndpointConfig(
          mode: ProxyMode.custom,
          customUrl: 'socks5://u1:p2@127.0.0.1:${socksServer.port}',
        ),
        allowLoopbackProxy: true,
      );

      final resp = await dio.get<Map<String, dynamic>>(
        'http://127.0.0.1:${targetServer.port}/ping',
      );
      expect(resp.statusCode, 200);
      expect(resp.data?['ok'], isTrue);
      expect(resp.data?['path'], '/ping');
      expect(resp.data?['via'], 'socks5_target');
      expect(sawAuth, isTrue);
      expect(connectedHost, '127.0.0.1');
      expect(connectedPort, targetServer.port);
    });

    test('SOCKS5 tunnel upgrades to HTTPS via SecureSocket.secure cleanly',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('socks5_tls_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final certPath = '${tmpDir.path}/cert.pem';
      final keyPath = '${tmpDir.path}/key.pem';

      final gen = await Process.run('openssl', <String>[
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-keyout',
        keyPath,
        '-out',
        certPath,
        '-days',
        '1',
        '-nodes',
        '-subj',
        '/CN=127.0.0.1',
      ]);
      if (gen.exitCode != 0) {
        markTestSkipped('openssl unavailable in environment');
        return;
      }

      final ctx = SecurityContext()
        ..useCertificateChain(certPath)
        ..usePrivateKey(keyPath);
      final tlsTarget = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        ctx,
      );
      addTearDown(() => tlsTarget.close(force: true));
      unawaited(
        tlsTarget.forEach((HttpRequest req) async {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(<String, dynamic>{'tls': true}));
          await req.response.close();
        }),
      );

      final socksServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(socksServer.close);
      unawaited(
        socksServer.forEach((Socket client) async {
          final buf = <int>[];
          Completer<void>? waiter;
          var done = false;
          late StreamSubscription<Uint8List> clientSub;
          void wake() {
            final w = waiter;
            if (w != null && !w.isCompleted) {
              waiter = null;
              w.complete();
            }
          }

          clientSub = client.listen(
            (c) {
              buf.addAll(c);
              wake();
            },
            onDone: () {
              done = true;
              wake();
            },
          );
          Future<List<int>> take(int n) async {
            while (buf.length < n) {
              if (done) throw const SocketException('EOF');
              waiter = Completer<void>();
              await waiter!.future;
            }
            final out = buf.sublist(0, n);
            buf.removeRange(0, n);
            return out;
          }

          try {
            final hdr = await take(2);
            await take(hdr[1]);
            client.add(<int>[0x05, 0x00]);
            await client.flush();
            await take(4);
            final hostLen = (await take(1))[0];
            final host = utf8.decode(await take(hostLen));
            final portBytes = await take(2);
            final port = (portBytes[0] << 8) | portBytes[1];
            final upstream = await Socket.connect(host, port);
            client.add(<int>[0x05, 0x00, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
            await client.flush();
            if (buf.isNotEmpty) {
              upstream.add(Uint8List.fromList(buf));
              buf.clear();
            }
            clientSub.onData(upstream.add);
            clientSub.onDone(upstream.close);
            upstream.listen(
              client.add,
              onDone: client.close,
              onError: (_) => client.destroy(),
            );
          } catch (_) {
            unawaited(clientSub.cancel());
            client.destroy();
          }
        }),
      );

      final dio = Dio();
      ProxyRouter.applyToDio(
        dio,
        ProxyEndpointConfig(
          mode: ProxyMode.custom,
          customUrl: 'socks5://127.0.0.1:${socksServer.port}',
        ),
        allowLoopbackProxy: true,
        badCertificateCallback: (_, __, ___) => true,
      );

      final resp = await dio.get<Map<String, dynamic>>(
        'https://127.0.0.1:${tlsTarget.port}/secure',
      );
      expect(resp.statusCode, 200);
      expect(resp.data?['tls'], isTrue);
    });

    test('oauthServiceProvider and hepanAuthServiceProvider follow dualProxyConfigProvider',
        () async {
      final container = ProviderContainer(
        overrides: <Override>[
          localStoreProvider.overrideWithValue(MemoryLocalStore()),
          secureVaultProvider.overrideWithValue(
            SecureVault(backing: MemoryKeyValueVault()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final oauth = container.read(oauthServiceProvider);
      final hepanAuth = container.read(hepanAuthServiceProvider);
      expect(oauth.proxyConfig, ProxyEndpointConfig.system);
      expect(hepanAuth.proxyConfig, ProxyEndpointConfig.direct);

      const nextDual = DualProxyConfig(
        fuckuestc: ProxyEndpointConfig(
          mode: ProxyMode.custom,
          customUrl: 'http://127.0.0.1:7890',
        ),
        hepanDirect: ProxyEndpointConfig(
          mode: ProxyMode.custom,
          customUrl: 'socks5://127.0.0.1:1080',
        ),
      );
      await container.read(dualProxyConfigProvider.notifier).update(nextDual);

      expect(oauth.proxyConfig, nextDual.fuckuestc);
      expect(hepanAuth.proxyConfig, nextDual.hepanDirect);
    });
  });

  group('FuckUestcClient (Client 1)', () {
    test('injects Bearer token and retries once on 401 after singleflight refresh',
        () async {
      final now = DateTime.utc(2026, 12, 29, 10);
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeOAuthTokens(
        OAuthTokens(
          accessToken: 'mcp_oauth_stale',
          refreshToken: 'mcp_refresh_live',
          expiresAt: now.add(const Duration(minutes: 30)),
        ),
      );

      final oauthDio = Dio(BaseOptions(validateStatus: (_) => true));
      oauthDio.httpClientAdapter = _MockAdapter((_) async {
        return _jsonResponse(<String, dynamic>{
          'access_token': 'mcp_oauth_fresh',
          'refresh_token': 'mcp_refresh_live_2',
          'expires_in': 3600,
        });
      });

      final oauth = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: oauthDio,
        clock: () => now,
      );

      var bootstrapCalls = 0;
      final apiDio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (_) => true,
        ),
      );
      apiDio.httpClientAdapter = _MockAdapter((options) async {
        if (options.path == '/api/app/bootstrap') {
          bootstrapCalls++;
          if (options.headers['Authorization'] == 'Bearer mcp_oauth_stale') {
            return _jsonResponse(
              <String, dynamic>{'error': 'unauthorized'},
              statusCode: 401,
            );
          }
          expect(options.headers['Authorization'], 'Bearer mcp_oauth_fresh');
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'user': <String, dynamic>{'id': 7, 'username': 'alice'},
            'bbs_binding': <String, dynamic>{
              'bbs_uid': 1001,
              'bbs_username': '河畔Alice',
            },
            'liked_count': 5,
          });
        }
        if (options.path == '/api/bbs/reactions/sync') {
          final body = options.data as Map<dynamic, dynamic>;
          expect(body['thread_id'], 100);
          expect(body['source_post_id'], '200');
          expect(body['reaction'], 'support');
          // Clamped to backend 1_000_000 ceiling!
          expect(body['support_count'], 1000000);
          expect(body['oppose_count'], 0);
          return _jsonResponse(<String, dynamic>{'ok': true});
        }
        fail('Unexpected path ${options.path}');
      });

      final client = FuckUestcClient(
        config: const AppConfig(),
        oauthService: oauth,
        dio: apiDio,
      );

      final boot = await client.fetchBootstrap();
      expect(bootstrapCalls, 2);
      expect(boot.user.username, 'alice');
      expect(boot.bbsBinding?.bbsUid, 1001);

      await client.syncReaction(
        threadId: 100,
        sourcePostId: '200',
        reaction: 'support',
        supportCount: 99999999,
        opposeCount: -5,
      );
    });
  });

  group('HepanDirectClient (Client 2)', () {
    Future<SecureVault> vaultWithSession() async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(
        HepanDirectSession(
          bbsUid: 1001,
          bbsUsername: '河畔Alice',
          authorization: 'HEPAN_AUTH_1',
          cookie: 'v3hW_2132_auth=COOKIE1; newbbs_a0th=A0TH1',
          refreshedAt: DateTime.utc(2026, 12, 29),
        ),
      );
      return vault;
    }

    test('host pinning rejects non-bbs.uestc.edu.cn URIs and userinfo tricks',
        () async {
      final vault = await vaultWithSession();
      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
      );

      expect(
        () => client.assertPinnedUri(Uri.parse('https://bbs.uestc.edu.cn/_/post/review')),
        returnsNormally,
      );
      expect(
        () => client.assertPinnedUri(Uri.parse('https://bbs.fuckuestc.com/_/post/review')),
        throwsA(isA<HepanHostPinningException>()),
      );
      expect(
        () => client.assertPinnedUri(Uri.parse('https://evil.com/_/post/review')),
        throwsA(isA<HepanHostPinningException>()),
      );
      expect(
        () => client.assertPinnedUri(
          Uri.parse('https://bbs.uestc.edu.cn@evil.com/_/post/review'),
        ),
        throwsA(isA<HepanHostPinningException>()),
      );
      expect(
        () => client.assertPinnedUri(Uri.parse('http://bbs.uestc.edu.cn/_/post/review')),
        throwsA(isA<HepanHostPinningException>()),
      );
    });

    test('reviewPost handles 0/1/2/3 statuses and clears vault on 401', () async {
      final vault = await vaultWithSession();
      final statuses = <int>[0, 1, 2, 3];
      var callIdx = 0;

      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _MockAdapter((options) async {
        expect(options.uri.host, 'bbs.uestc.edu.cn');
        expect(options.followRedirects, isFalse);
        expect(options.headers['X-UESTC-BBS'], '1');
        expect(options.headers['Authorization'], 'HEPAN_AUTH_1');
        if (callIdx < statuses.length) {
          final code = statuses[callIdx++];
          return _jsonResponse(<String, dynamic>{'code': 0, 'data': code});
        }
        return _jsonResponse(<String, dynamic>{'code': 401}, statusCode: 401);
      });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final r0 = await client.reviewPost(threadId: 10, postId: 20, support: true);
      expect(r0.status, ReviewStatus.added);
      final r1 = await client.reviewPost(threadId: 10, postId: 20, support: true);
      expect(r1.status, ReviewStatus.cancelled);
      final r2 = await client.reviewPost(threadId: 10, postId: 20, support: false);
      expect(r2.status, ReviewStatus.updated);
      final r3 = await client.reviewPost(threadId: 10, postId: 20, support: true);
      expect(r3.status, ReviewStatus.locked);

      // 5th call returns 401 -> clears Hepan session & throws HepanSessionExpiredException!
      await expectLater(
        client.reviewPost(threadId: 10, postId: 20, support: true),
        throwsA(isA<HepanSessionExpiredException>()),
      );
      expect(await vault.readHepanSession(), isNull);
    });

    test('postReply submits format=2, quote post_id & anonymous flag', () async {
      final vault = await vaultWithSession();
      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _MockAdapter((options) async {
        expect(options.uri.path, '/_/thread/reply');
        final body = options.data as Map<dynamic, dynamic>;
        expect(body['thread_id'], 2513226);
        expect(body['message'], '赞同楼上');
        expect(body['post_id'], 41912102);
        expect(body['is_anonymous'], isTrue);
        expect(body['format'], 2);
        return _jsonResponse(<String, dynamic>{
          'code': 0,
          'data': <String, dynamic>{'post_id': 41919999, 'position': 18},
        });
      });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final res = await client.postReply(
        threadId: 2513226,
        message: '赞同楼上',
        replyToPostId: 41912102,
        isAnonymous: true,
      );
      expect(res.ok, isTrue);
      expect(res.postId, 41919999);
      expect(res.position, 18);
    });

    test('fetchLiveThreadPage enforces 60-second per-(tid, page) TTL cache',
        () async {
      final vault = await vaultWithSession();
      var currentTime = DateTime.utc(2026, 12, 29, 12);
      var networkHits = 0;

      final dio = Dio(BaseOptions(validateStatus: (_) => true));
      dio.httpClientAdapter = _MockAdapter((options) async {
        networkHits++;
        return _jsonResponse(<String, dynamic>{
          'code': 0,
          'data': <String, dynamic>{
            'rows': <Map<String, dynamic>>[
              <String, dynamic>{
                'post_id': 41912102,
                'position': 1,
                'author': 'alice',
                'message': 'live content',
                'support': 10 + networkHits,
                'oppose': 1,
              },
            ],
          },
        });
      });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
        clock: () => currentTime,
      );

      final first = await client.fetchLiveThreadPage(threadId: 500);
      expect(first.fromCache, isFalse);
      expect(first.counts['41912102']?.support, 11);
      expect(networkHits, 1);

      // 30s later -> served from local 60s TTL cache (0 extra upstream hits).
      currentTime = currentTime.add(const Duration(seconds: 30));
      final second = await client.fetchLiveThreadPage(threadId: 500);
      expect(second.fromCache, isTrue);
      expect(second.counts['41912102']?.support, 11);
      expect(networkHits, 1);

      // 61s after initial fetch -> refreshes upstream!
      currentTime = currentTime.add(const Duration(seconds: 31));
      final third = await client.fetchLiveThreadPage(threadId: 500);
      expect(third.fromCache, isFalse);
      expect(third.counts['41912102']?.support, 12);
      expect(networkHits, 2);
    });
  });
}
