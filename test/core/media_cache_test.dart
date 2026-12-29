import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:path/path.dart' as p;

/// Minimal valid 1x1 transparent PNG bytes (`\x89PNG\r\n\x1a\n...`).
final Uint8List _kTinyPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

Future<Uint8List> _drainResponse(FileServiceResponse response) async {
  final chunks = <int>[];
  await for (final chunk in response.content) {
    chunks.addAll(chunk);
  }
  return Uint8List.fromList(chunks);
}

void main() {
  group('Stable cacheKey helpers & MediaCacheStats', () {
    test('produces signature-independent keys for avatars, attachments & emojis',
        () {
      const cfg = AppConfig();
      expect(
        avatarCacheKeyForUrl('https://bbs.fuckuestc.com/avatar/42', cfg),
        'av:bbs:42',
      );
      expect(
        avatarCacheKeyForUrl('https://bbs.fuckuestc.com/avatar/default', cfg),
        'av:default',
      );
      expect(
        avatarCacheKeyForUrl(
          'https://bbs.fuckuestc.com/account/avatar/42?v=7',
          cfg,
        ),
        'av:acct:42:v7',
      );
      expect(
        avatarCacheKeyForUrl(cfg.hepanAvatarUrl(10086), cfg),
        'av:uc:10086',
      );
      expect(
        mediaCacheKeyForUrl(
          'https://bbs.fuckuestc.com/attachment-preview/9001?verify=1',
          cfg,
        ),
        'att:prev:9001',
      );
      expect(
        mediaCacheKeyForUrl(
          'https://bbs.fuckuestc.com/attachment/9001?verify=1',
          cfg,
        ),
        'att:orig:9001',
      );
      expect(
        mediaCacheKeyForUrl('https://bbs.fuckuestc.com/emoji/a-12', cfg),
        'emoji:a-12',
      );

      const stats = MediaCacheStats(
        avatarBytes: 2 * 1024 * 1024,
        mediaBytes: 5 * 1024 * 1024,
        avatarFileCount: 12,
        mediaFileCount: 4,
      );
      expect(stats.totalBytes, 7 * 1024 * 1024);
      expect(stats.formattedTotal, '7.0 MB');
      expect(stats.summaryText, contains('7.0 MB'));
      expect(stats.summaryText, contains('2.0 MB'));
      expect(stats.summaryText, contains('5.0 MB'));
    });
  });

  group('DioMediaFileService loopback HTTP regression matrix', () {
    test(
      '1) 303 cross-origin redirect to R2/EWS strips Authorization & Cookie '
      '(R2 fails with 400 if either header leaks) and enforces minCacheTtl floor',
      () async {
        final bbsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final r2Server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await bbsServer.close(force: true);
          await r2Server.close(force: true);
        });

        String? bbsSawAuth;
        String? r2SawAuth;
        String? r2SawCookie;

        unawaited(
          bbsServer.forEach((HttpRequest req) async {
            bbsSawAuth = req.headers.value(HttpHeaders.authorizationHeader);
            req.response.statusCode = HttpStatus.seeOther;
            req.response.headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${r2Server.port}/bucket/av_42.png?X-Amz-Signature=deadbeef',
            );
            req.response.headers
                .set(HttpHeaders.cacheControlHeader, 'private, max-age=14400');
            await req.response.close();
          }),
        );

        unawaited(
          r2Server.forEach((HttpRequest req) async {
            r2SawAuth = req.headers.value(HttpHeaders.authorizationHeader);
            r2SawCookie = req.headers.value(HttpHeaders.cookieHeader);
            if (r2SawAuth != null || r2SawCookie != null) {
              req.response.statusCode = HttpStatus.badRequest;
              req.response.write('InvalidArgument: dual auth conflict');
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('image', 'png');
            req.response.headers
                .set(HttpHeaders.cacheControlHeader, 'public, max-age=14400');
            req.response.add(_kTinyPngBytes);
            await req.response.close();
          }),
        );

        final vault = SecureVault(backing: MemoryKeyValueVault());
        await vault.writeOAuthTokens(
          OAuthTokens(
            accessToken: 'secret_bearer_token_1',
            expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        );
        final config = AppConfig(
          bbsOrigin: 'http://127.0.0.1:${bbsServer.port}',
          accountOrigin: 'http://127.0.0.1:${bbsServer.port}',
        );
        final oauth = OAuthService(config: config, vault: vault);
        final now = DateTime.utc(2026, 12, 29, 12);
        final service = DioMediaFileService(
          config: config,
          oauthService: oauth,
          readProxyConfig: () => const DualProxyConfig(),
          clock: () => now,
        );

        final resp = await service.get(
          '${config.bbsOrigin}/avatar/42',
          headers: const <String, String>{
            'Cookie': 'should_never_forward=1',
            'Authorization': 'Bearer caller_stale_token',
          },
        );
        final bytes = await _drainResponse(resp);

        expect(resp.statusCode, HttpStatus.ok);
        expect(bytes, _kTinyPngBytes);
        expect(resp.fileExtension, '.png');
        // BBS origin received live OAuth Bearer.
        expect(bbsSawAuth, 'Bearer secret_bearer_token_1');
        // Cross-origin R2 received ZERO Authorization and ZERO Cookie.
        expect(r2SawAuth, isNull);
        expect(r2SawCookie, isNull);
        // 4h server max-age is floored up to minCacheTtl (7 days).
        expect(
          resp.validTill.difference(now),
          const Duration(days: 7),
        );
      },
    );

    test('2) Same-origin redirect preserves Authorization Bearer', () async {
      final bbsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => bbsServer.close(force: true));

      final seenAuthByPath = <String, String?>{};
      unawaited(
        bbsServer.forEach((HttpRequest req) async {
          seenAuthByPath[req.uri.path] =
              req.headers.value(HttpHeaders.authorizationHeader);
          if (req.uri.path == '/avatar/88') {
            req.response.statusCode = HttpStatus.found;
            req.response.headers
                .set(HttpHeaders.locationHeader, '/account/avatar/88?v=3');
            await req.response.close();
            return;
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType('image', 'webp');
          req.response.add(_kTinyPngBytes);
          await req.response.close();
        }),
      );

      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeOAuthTokens(
        OAuthTokens(
          accessToken: 'same_origin_tok',
          expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        ),
      );
      final config = AppConfig(
        bbsOrigin: 'http://127.0.0.1:${bbsServer.port}',
        accountOrigin: 'http://127.0.0.1:${bbsServer.port}',
      );
      final service = DioMediaFileService(
        config: config,
        oauthService: OAuthService(config: config, vault: vault),
        readProxyConfig: () => const DualProxyConfig(),
      );

      final resp = await service.get('${config.bbsOrigin}/avatar/88');
      await _drainResponse(resp);

      expect(resp.statusCode, HttpStatus.ok);
      expect(resp.fileExtension, '.webp');
      expect(seenAuthByPath['/avatar/88'], 'Bearer same_origin_tok');
      expect(seenAuthByPath['/account/avatar/88'], 'Bearer same_origin_tok');
    });

    test(
      '3) 8 concurrent 401 responses trigger singleflight refresh ONCE and all 8 retry to 200',
      () async {
        final bbsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final oauthServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          await bbsServer.close(force: true);
          await oauthServer.close(force: true);
        });

        var refreshHits = 0;
        unawaited(
          oauthServer.forEach((HttpRequest req) async {
            if (req.uri.path == '/oauth/token') {
              refreshHits++;
              await Future<void>.delayed(const Duration(milliseconds: 40));
              req.response.statusCode = HttpStatus.ok;
              req.response.headers.contentType = ContentType.json;
              req.response.write(
                jsonEncode(<String, dynamic>{
                  'access_token': 'fresh_token_v2',
                  'refresh_token': 'fresh_refresh_v2',
                  'expires_in': 3600,
                }),
              );
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.notFound;
            await req.response.close();
          }),
        );

        unawaited(
          bbsServer.forEach((HttpRequest req) async {
            final auth = req.headers.value(HttpHeaders.authorizationHeader);
            if (auth != 'Bearer fresh_token_v2') {
              req.response.statusCode = HttpStatus.unauthorized;
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('image', 'png');
            req.response.add(_kTinyPngBytes);
            await req.response.close();
          }),
        );

        final vault = SecureVault(backing: MemoryKeyValueVault());
        await vault.writeOAuthTokens(
          OAuthTokens(
            accessToken: 'expired_token_v1',
            refreshToken: 'valid_refresh_v1',
            expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        );
        final config = AppConfig(
          bbsOrigin: 'http://127.0.0.1:${bbsServer.port}',
          accountOrigin: 'http://127.0.0.1:${oauthServer.port}',
        );
        final oauth = OAuthService(config: config, vault: vault);
        final service = DioMediaFileService(
          config: config,
          oauthService: oauth,
          readProxyConfig: () => const DualProxyConfig(),
        );

        final responses = await Future.wait<FileServiceResponse>(
          List<Future<FileServiceResponse>>.generate(
            8,
            (i) => service.get('${config.bbsOrigin}/avatar/${100 + i}'),
          ),
        );

        expect(refreshHits, 1);
        for (final resp in responses) {
          expect(resp.statusCode, HttpStatus.ok);
          final body = await _drainResponse(resp);
          expect(body, _kTinyPngBytes);
        }
      },
    );

    test(
      '4) bbs.uestc.edu.cn uses Client 2 proxy with ZERO credentials and '
      'normalizes noavatar_*.gif 302 redirect to HTTP 404',
      () async {
        final hepanServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => hepanServer.close(force: true));

        String? hepanSawAuth;
        String? hepanSawCookie;
        unawaited(
          hepanServer.forEach((HttpRequest req) async {
            hepanSawAuth = req.headers.value(HttpHeaders.authorizationHeader);
            hepanSawCookie = req.headers.value(HttpHeaders.cookieHeader);
            if (req.uri.path.contains('000/00/00/99_avatar_middle.jpg')) {
              req.response.statusCode = HttpStatus.found;
              req.response.headers.set(
                HttpHeaders.locationHeader,
                '/uc_server/images/noavatar_middle.gif',
              );
              await req.response.close();
              return;
            }
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('image', 'jpeg');
            req.response.add(_kTinyPngBytes);
            await req.response.close();
          }),
        );

        var client1Hits = 0;
        var client2Hits = 0;
        final client1Dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                client1Hits++;
                handler.next(options);
              },
            ),
          );
        final client2Dio = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                client2Hits++;
                handler.next(options);
              },
            ),
          );

        final vault = SecureVault(backing: MemoryKeyValueVault());
        await vault.writeOAuthTokens(
          OAuthTokens(
            accessToken: 'must_never_leak_to_hepan',
            expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        );
        final config = AppConfig(
          hepanOrigin: 'http://127.0.0.1:${hepanServer.port}',
        );
        final service = DioMediaFileService(
          config: config,
          oauthService: OAuthService(config: config, vault: vault),
          readProxyConfig: () => const DualProxyConfig(),
          client1Dio: client1Dio,
          client2Dio: client2Dio,
        );

        // 4a) Valid UCenter avatar routed strictly through Client 2 with zero creds
        final okResp = await service.get(
          config.hepanAvatarUrl(77),
          headers: const <String, String>{
            'Authorization': 'Bearer sneaky_header',
            'Cookie': 'v3hW_auth=secret',
          },
        );
        await _drainResponse(okResp);
        expect(okResp.statusCode, HttpStatus.ok);
        expect(client2Hits, 1);
        expect(client1Hits, 0);
        expect(hepanSawAuth, isNull);
        expect(hepanSawCookie, isNull);

        // 4b) UCenter `302 -> /uc_server/images/noavatar_middle.gif` normalized to 404
        final noAvatarResp = await service.get(config.hepanAvatarUrl(99));
        expect(noAvatarResp.statusCode, HttpStatus.notFound);
        expect(client2Hits, 2);
        expect(client1Hits, 0);
      },
    );

    test('5) If-None-Match -> 304 Not Modified reuses cached file and extends TTL',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final tempDir = await Directory.systemTemp.createTemp('media_304_test_');
      addTearDown(() async {
        await server.close(force: true);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      var requestCount = 0;
      String? secondIfNoneMatch;
      unawaited(
        server.forEach((HttpRequest req) async {
          requestCount++;
          final inm = req.headers.value(HttpHeaders.ifNoneMatchHeader);
          if (requestCount >= 2) {
            secondIfNoneMatch = inm;
            if (inm == '"u42-v5"') {
              req.response.statusCode = HttpStatus.notModified;
              req.response.headers.set(HttpHeaders.etagHeader, '"u42-v5"');
              req.response.headers.set(
                HttpHeaders.cacheControlHeader,
                'private, max-age=86400',
              );
              await req.response.close();
              return;
            }
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType('image', 'png');
          req.response.headers.set(HttpHeaders.etagHeader, '"u42-v5"');
          req.response.headers
              .set(HttpHeaders.cacheControlHeader, 'private, max-age=1');
          req.response.add(_kTinyPngBytes);
          await req.response.close();
        }),
      );

      final vault = SecureVault(backing: MemoryKeyValueVault());
      final config = AppConfig(
        bbsOrigin: 'http://127.0.0.1:${server.port}',
        accountOrigin: 'http://127.0.0.1:${server.port}',
      );

      var now = DateTime.now().toUtc();
      final manager = AvatarCacheManager(
        config: config,
        oauthService: OAuthService(config: config, vault: vault),
        readProxyConfig: () => const DualProxyConfig(),
        minCacheTtl: const Duration(milliseconds: 50),
        cacheBaseDirOverride: tempDir,
        clock: () => now,
      );
      addTearDown(manager.dispose);

      final url = '${config.bbsOrigin}/account/avatar/42?v=5';
      const cacheKey = 'av:acct:42:v5';

      final firstInfo = await manager.downloadFile(url, key: cacheKey);
      expect(await firstInfo.file.readAsBytes(), _kTinyPngBytes);
      expect(requestCount, 1);

      // Advance time past validTill and re-request -> server returns 304
      await Future<void>.delayed(const Duration(milliseconds: 80));
      now = DateTime.now().toUtc().add(const Duration(seconds: 2));
      final secondInfo = await manager.downloadFile(url, key: cacheKey);

      expect(requestCount, 2);
      expect(secondIfNoneMatch, '"u42-v5"');
      expect(secondInfo.statusCode, HttpStatus.notModified);
      expect(await secondInfo.file.readAsBytes(), _kTinyPngBytes);
      expect(secondInfo.validTill.isAfter(firstInfo.validTill), isTrue);
    });

    test('6) Rejects text/html 200 response and never writes HTML to disk cache',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final tempDir = await Directory.systemTemp.createTemp('media_html_test_');
      addTearDown(() async {
        await server.close(force: true);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      unawaited(
        server.forEach((HttpRequest req) async {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.html;
          req.response.write('<html><body>Please login</body></html>');
          await req.response.close();
        }),
      );

      final vault = SecureVault(backing: MemoryKeyValueVault());
      final config = AppConfig(
        bbsOrigin: 'http://127.0.0.1:${server.port}',
      );
      final manager = MediaCacheManager(
        config: config,
        oauthService: OAuthService(config: config, vault: vault),
        readProxyConfig: () => const DualProxyConfig(),
        cacheBaseDirOverride: tempDir,
      );
      addTearDown(manager.dispose);

      await expectLater(
        manager.downloadFile(
          '${config.bbsOrigin}/attachment-preview/555',
          key: 'att:prev:555',
        ),
        throwsA(isA<MediaContentTypeRejectedException>()),
      );

      expect(await manager.getFileFromCache('att:prev:555'), isNull);
      expect(await manager.countDiskFiles(), 0);
      expect(await manager.computeDiskBytes(), 0);
    });
  });

  group('7) AvatarNegativeCache cold-restart persistence & TTL rules', () {
    test(
      'persists bbs404 (12h) and source404 (24h) across restarts, ignores '
      'transient 5xx/401 on disk, and supports targeted clearForUids',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('neg_cache_');
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final cacheFile = File(p.join(tempDir.path, 'avatar_neg_cache_v1.json'));

        var now = DateTime.utc(2026, 12, 29, 10);
        final cache1 = AvatarNegativeCache(
          file: cacheFile,
          clock: () => now,
          persistDebounce: const Duration(milliseconds: 50),
        );
        await cache1.initialize();

        // Record bbs404 (uid=101), source404 (uid=102), and transient 503/401 (uid=103/104)
        cache1.recordHttpError(
          uid: 101,
          url: 'https://bbs.fuckuestc.com/avatar/101',
          isBbsOrigin: true,
          isHepanOrigin: false,
          statusCode: HttpStatus.notFound,
        );
        cache1.recordHttpError(
          uid: 102,
          url: 'https://bbs.uestc.edu.cn/uc_server/data/avatar/000/00/01/02_avatar_middle.jpg',
          isBbsOrigin: false,
          isHepanOrigin: true,
          statusCode: HttpStatus.notFound,
        );
        cache1.recordHttpError(
          uid: 103,
          url: 'https://bbs.fuckuestc.com/avatar/103',
          isBbsOrigin: true,
          isHepanOrigin: false,
          statusCode: HttpStatus.serviceUnavailable,
        );
        cache1.recordHttpError(
          uid: 104,
          url: 'https://bbs.fuckuestc.com/avatar/104',
          isBbsOrigin: true,
          isHepanOrigin: false,
          statusCode: HttpStatus.unauthorized,
        );

        expect(
          cache1.isTransientBackoffActive('https://bbs.fuckuestc.com/avatar/103'),
          isTrue,
        );
        expect(cache1.stageFor(103), isNull);
        expect(cache1.stageFor(104), isNull);

        await cache1.flush();
        cache1.dispose();
        expect(await cacheFile.exists(), isTrue);

        // Cold restart at +6h -> bbs404 & source404 both still active; 5xx/401 absent
        now = now.add(const Duration(hours: 6));
        final cache2 = AvatarNegativeCache(
          file: cacheFile,
          clock: () => now,
        );
        await cache2.initialize();

        expect(cache2.stageFor(101), AvatarMissStage.bbs404);
        expect(cache2.shouldSkipBbs(101), isTrue);
        expect(cache2.shouldSkipSource(101), isFalse);

        expect(cache2.stageFor(102), AvatarMissStage.source404);
        expect(cache2.shouldSkipBbs(102), isTrue);
        expect(cache2.shouldSkipSource(102), isTrue);

        // Transient errors were never persisted to disk
        expect(cache2.stageFor(103), isNull);
        expect(cache2.stageFor(104), isNull);
        expect(
          cache2.isTransientBackoffActive('https://bbs.fuckuestc.com/avatar/103'),
          isFalse,
        );

        // Advance to +13h -> bbs404 (12h TTL) expired; source404 (24h TTL) still active
        now = DateTime.utc(2026, 12, 29, 10).add(const Duration(hours: 13));
        expect(cache2.stageFor(101), isNull);
        expect(cache2.stageFor(102), AvatarMissStage.source404);

        // Targeted clearForUids only invalidates requested UID
        cache2.recordSource404(202);
        await cache2.clearForUids(const <int>[102]);
        expect(cache2.stageFor(102), isNull);
        expect(cache2.stageFor(202), AvatarMissStage.source404);

        // clearAll wipes all remaining entries on disk too
        await cache2.clearAll();
        cache2.dispose();

        final cache3 = AvatarNegativeCache(file: cacheFile, clock: () => now);
        await cache3.initialize();
        expect(cache3.length, 0);
        expect(cache3.stageFor(202), isNull);
        cache3.dispose();
      },
    );

    test('AvatarPreheater skips source404 UIDs with zero network requests',
        () async {
      final bbsServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final hepanServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final tempDir = await Directory.systemTemp.createTemp('preheat_test_');
      addTearDown(() async {
        await bbsServer.close(force: true);
        await hepanServer.close(force: true);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final requestedPaths = <String>[];
      unawaited(
        bbsServer.forEach((HttpRequest req) async {
          requestedPaths.add('bbs:${req.uri.path}');
          if (req.uri.path == '/avatar/default' || req.uri.path == '/avatar/500') {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('image', 'png');
            req.response.add(_kTinyPngBytes);
          } else {
            req.response.statusCode = HttpStatus.notFound;
          }
          await req.response.close();
        }),
      );
      unawaited(
        hepanServer.forEach((HttpRequest req) async {
          requestedPaths.add('hepan:${req.uri.path}');
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
        }),
      );

      final config = AppConfig(
        bbsOrigin: 'http://127.0.0.1:${bbsServer.port}',
        hepanOrigin: 'http://127.0.0.1:${hepanServer.port}',
      );
      final vault = SecureVault(backing: MemoryKeyValueVault());
      final manager = AvatarCacheManager(
        config: config,
        oauthService: OAuthService(config: config, vault: vault),
        readProxyConfig: () => const DualProxyConfig(),
        cacheBaseDirOverride: tempDir,
      );
      final negCache = AvatarNegativeCache(
        file: File(p.join(tempDir.path, 'neg.json')),
      );
      await negCache.initialize();
      negCache.recordSource404(999);

      final preheater = AvatarPreheater(
        config: config,
        avatarCacheManager: manager,
        negativeCache: negCache,
        throttleInterval: const Duration(milliseconds: 10),
      );
      addTearDown(() async {
        preheater.dispose();
        negCache.dispose();
        await manager.dispose();
      });

      await preheater.preheatDefaultAvatar();
      preheater.schedulePreheatUids(const <int>[999, 500], immediate: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(requestedPaths, contains('bbs:/avatar/default'));
      expect(requestedPaths, contains('bbs:/avatar/500'));
      // UID 999 (source404) caused ZERO network requests!
      expect(
        requestedPaths.any((p) => p.contains('999')),
        isFalse,
      );
    });
  });

  group('8) Disk leak workaround: clearAllAndPurgeFiles & runOrphanGc', () {
    test(
      'clearAllAndPurgeFiles physically removes all disk files '
      '(countDiskFiles == 0 && computeDiskBytes == 0) and runOrphanGc cleans orphans',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final tempDir = await Directory.systemTemp.createTemp('disk_purge_');
        addTearDown(() async {
          await server.close(force: true);
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        unawaited(
          server.forEach((HttpRequest req) async {
            req.response.statusCode = HttpStatus.ok;
            req.response.headers.contentType = ContentType('image', 'png');
            req.response.add(_kTinyPngBytes);
            await req.response.close();
          }),
        );

        final config = AppConfig(bbsOrigin: 'http://127.0.0.1:${server.port}');
        final vault = SecureVault(backing: MemoryKeyValueVault());
        final manager = AvatarCacheManager(
          config: config,
          oauthService: OAuthService(config: config, vault: vault),
          readProxyConfig: () => const DualProxyConfig(),
          cacheBaseDirOverride: tempDir,
        );
        addTearDown(manager.dispose);

        await manager.downloadFile(
          '${config.bbsOrigin}/avatar/1',
          key: 'av:bbs:1',
        );
        await manager.downloadFile(
          '${config.bbsOrigin}/avatar/2',
          key: 'av:bbs:2',
        );
        await manager.flushRepository();

        expect(await manager.countDiskFiles(), 2);
        expect(await manager.computeDiskBytes(), greaterThan(0));

        // Drop an unindexed orphan file simulating flutter_cache_manager 3.4.1 leak
        final root = await manager.persistentFileSystem.rootDir;
        final orphan = File(p.join(root.path, 'leaked_orphan.png'));
        await orphan.writeAsBytes(_kTinyPngBytes, flush: true);
        expect(await manager.countDiskFiles(), 3);

        // Orphan GC removes leaked file while keeping the 2 indexed files
        final removed = await manager.runOrphanGc(graceWindow: Duration.zero);
        expect(removed, 1);
        expect(await orphan.exists(), isFalse);
        expect(await manager.countDiskFiles(), 2);

        // Full clear physically removes ALL files from disk
        await manager.clearAllAndPurgeFiles();
        expect(await manager.countDiskFiles(), 0);
        expect(await manager.computeDiskBytes(), 0);
        expect(await manager.getFileFromCache('av:bbs:1'), isNull);
        expect(await manager.getFileFromCache('av:bbs:2'), isNull);
      },
    );
  });
}
