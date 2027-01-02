import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/explore/explore_screen.dart';
import 'package:fuckuestc_app/features/thread/goto_resolver_screen.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_adaptive_shell.dart';
import 'package:go_router/go_router.dart';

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

class _FixedAuthSessionNotifier extends AuthSessionNotifier {
  _FixedAuthSessionNotifier(super.ref, AuthSessionState initial) {
    state = initial;
  }

  @override
  Future<void> hydrate() async {}
}

ResponseBody _jsonBody(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

Future<FuckUestcClient> _buildMockCloudClient(
  Future<ResponseBody> Function(RequestOptions options) handler,
) async {
  final vault = SecureVault(backing: MemoryKeyValueVault());
  await vault.writeOAuthTokens(
    OAuthTokens(
      accessToken: 'test_bearer_token',
      expiresAt: DateTime.utc(2029),
    ),
  );
  final oauth = OAuthService(config: const AppConfig(), vault: vault);
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://bbs.fuckuestc.com',
      validateStatus: (_) => true,
    ),
  )..httpClientAdapter = _MockAdapter(handler);
  return FuckUestcClient(
    config: const AppConfig(),
    oauthService: oauth,
    dio: dio,
  );
}

Future<HepanDirectClient> _buildMockDirectClient(
  Future<ResponseBody> Function(RequestOptions options) handler,
) async {
  final vault = SecureVault(backing: MemoryKeyValueVault());
  await vault.writeHepanSession(
    HepanDirectSession(
      bbsUid: 309110,
      bbsUsername: 'test_user',
      authorization: 'auth_tok_1',
      cookie: 'v3hW_2132_auth=abc',
      refreshedAt: DateTime.now().toUtc(),
    ),
  );
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://bbs.uestc.edu.cn',
      validateStatus: (s) => s != null && s < 600,
    ),
  )..httpClientAdapter = _MockAdapter(handler);
  return HepanDirectClient(
    config: const AppConfig(),
    vault: vault,
    dio: dio,
  );
}

void main() {
  group('ThreadJumpTarget & parseThreadJumpTarget (/goto & pid support)', () {
    test('parses pid-only /goto, goto/, pid=, and findpost without ptid', () {
      const pidOnlyCases = <String>[
        'https://bbs.uestc.edu.cn/goto/42058027',
        'https://bbs.fuckuestc.com/goto/42058027',
        'https://bbs.uestc.edu.cn/new/goto/42058027',
        '/goto/42058027',
        'goto/42058027',
        'pid=42058027',
        'PID:42058027',
        'pid：42058027',
        'pid/42058027',
        '/pid/42058027',
        'pid 42058027',
        'https://bbs.uestc.edu.cn/forum.php?mod=redirect&goto=findpost&pid=42058027',
        'https://bbs.uestc.edu.cn/forum.php?mod=redirect&goto=findpost&ptid=0&pid=42058027',
        'https://bbs.uestc.edu.cn/forum.php?mod=redirect&amp;goto=findpost&amp;pid=42058027',
        '大红楼提醒 https://bbs.uestc.edu.cn/goto/42058027 快看',
      ];

      for (final raw in pidOnlyCases) {
        final got = parseThreadJumpTarget(raw);
        expect(got, isNotNull, reason: 'Expected match for "$raw"');
        expect(got!.isPostOnly, isTrue, reason: 'Expected isPostOnly for "$raw"');
        expect(got.threadId, isNull, reason: 'Expected null threadId for "$raw"');
        expect(got.pid, '42058027', reason: 'Expected pid 42058027 for "$raw"');
        expect(got.toAppRoute(), '/goto/42058027', reason: 'Route for "$raw"');
      }
    });

    test('parses /goto/<tid>/<pid> and /thread/<tid>/goto/<pid> pairs', () {
      const pairCases = <String>[
        'https://bbs.uestc.edu.cn/goto/2234791/42058027',
        'https://bbs.fuckuestc.com/goto/2234791/42058027',
        '/goto/2234791/42058027',
        'goto/2234791/42058027',
        'https://bbs.uestc.edu.cn/thread/2234791/goto/42058027',
        'thread/2234791/goto/42058027',
      ];

      for (final raw in pairCases) {
        final got = parseThreadJumpTarget(raw);
        expect(
          got,
          const ThreadJumpTarget(threadId: 2234791, pid: '42058027'),
          reason: 'Expected pair match for "$raw"',
        );
        expect(got!.isPostOnly, isFalse);
        expect(got.toAppRoute(), '/thread/2234791?pid=42058027');
      }
    });

    test('rejects invalid / external goto & pid inputs safely', () {
      const rejects = <String>[
        'https://evil.com/goto/42058027',
        'https://example.com/forum.php?mod=redirect&goto=findpost&pid=42058027',
        'https://bbs.uestc.edu.cn:8443/goto/42058027',
        'goto/0',
        'goto/2234791/0',
        'goto/0/42058027',
        'pid=0',
        'pid=01234',
        'pid:42058027 关键词',
        'javascript:goto/42058027',
      ];
      for (final raw in rejects) {
        expect(
          parseThreadJumpTarget(raw),
          isNull,
          reason: 'Should reject "$raw"',
        );
      }
    });
  });

  group('BbCodeParser & parseInternalHepanRoute (/goto links)', () {
    test('recognizes bare, Markdown, BBCode, and full-URL /goto links', () {
      const raw = '''
请看 goto/42058027 和 /goto/42058028 以及 /goto/2234791/42058029。
Markdown: [单楼](/goto/42058030) 和 [双参](goto/2234791/42058031)。
BBCode: [url=/goto/42058032]楼层[/url] 和 [url]https://bbs.uestc.edu.cn/goto/42058033[/url]。
外链不误判: https://example.com/goto/99999999
''';
      final doc = BbCodeParser.parse(raw);
      final links = doc.blocks
          .whereType<BbParagraphNode>()
          .expand((p) => p.children)
          .whereType<BbLinkNode>()
          .toList();

      final resolvedRoutes = links
          .map((l) => (url: l.url, internal: parseInternalHepanRoute(l.url)?.route))
          .toList();

      expect(
        resolvedRoutes.where((r) => r.internal == '/goto/42058027'),
        hasLength(1),
      );
      expect(
        resolvedRoutes.where((r) => r.internal == '/goto/42058028'),
        hasLength(1),
      );
      expect(
        resolvedRoutes.where((r) => r.internal == '/thread/2234791?pid=42058029'),
        hasLength(1),
      );
      expect(
        resolvedRoutes.where((r) => r.internal == '/goto/42058030'),
        hasLength(1),
      );
      expect(
        resolvedRoutes.where((r) => r.internal == '/thread/2234791?pid=42058031'),
        hasLength(1),
      );
      expect(
        resolvedRoutes.where((r) => r.internal == '/goto/42058032'),
        hasLength(1),
      );
      expect(
        resolvedRoutes.where((r) => r.internal == '/goto/42058033'),
        hasLength(1),
      );
      // External domain link stays external (internal == null).
      final external = resolvedRoutes
          .where((r) => r.url == 'https://example.com/goto/99999999')
          .single;
      expect(external.internal, isNull);
    });
  });

  group('HepanNotificationItem rate-swap repair & pid-only routing', () {
    test('repairs upstream NewBBS swapped rate thread_id/post_id from findpost html_message',
        () {
      final item = HepanNotificationItem.fromUpstreamJson(<String, dynamic>{
        'id': 5795579,
        'kind': 'rate',
        'unread': true,
        'author': 'Ah!',
        'author_id': 99,
        'dateline': 1798816000,
        'thread_id': 41912102,
        'post_id': 2484012,
        'subject': '大红16号楼',
        'html_message':
            '<a href="forum.php?mod=redirect&amp;goto=findpost&amp;pid=41912102&amp;ptid=2484012">大红16号楼</a>',
      });

      expect(item.threadId, 2484012);
      expect(item.postId, 41912102);
      expect(item.localUrl, '/thread/2484012?pid=41912102');
      expect(item.inAppRoute, '/thread/2484012?pid=41912102');
      expect(item.sourceUrl, 'https://bbs.uestc.edu.cn/goto/41912102');
    });

    test('repairs swapped rate IDs from /goto/<tid>/<pid> html_message', () {
      final item = HepanNotificationItem.fromUpstreamJson(<String, dynamic>{
        'id': 5795581,
        'kind': 'rate',
        'unread': true,
        'thread_id': 42058027,
        'post_id': 2234791,
        'html_message': '<a href="/goto/2234791/42058027">帖子</a>',
      });

      expect(item.threadId, 2234791);
      expect(item.postId, 42058027);
      expect(item.inAppRoute, '/thread/2234791?pid=42058027');
    });

    test('pid-only notification navigates to /goto/<postId>', () {
      final fromUpstream = HepanNotificationItem.fromUpstreamJson(<String, dynamic>{
        'id': 5795582,
        'kind': 'reply',
        'unread': true,
        'thread_id': 0,
        'post_id': 0,
        'html_message': '<a href="/goto/42058027">查看回复</a>',
      });
      expect(fromUpstream.threadId, 0);
      expect(fromUpstream.postId, 42058027);
      expect(fromUpstream.localUrl, '/goto/42058027');
      expect(fromUpstream.inAppRoute, '/goto/42058027');

      final fromServer = HepanNotificationItem.fromServerJson(<String, dynamic>{
        'id': 5795583,
        'kind': 'reply',
        'unread': true,
        'thread_id': 0,
        'post_id': 42058027,
      });
      expect(fromServer.localUrl, '/goto/42058027');
      expect(fromServer.inAppRoute, '/goto/42058027');
    });
  });

  group('FuckUestcClient.resolveGotoPost & HepanDirectClient.findPostLocation', () {
    test('resolveGotoPost parses GotoPostResolution and returns null on 404/invalid',
        () async {
      final client = await _buildMockCloudClient((options) async {
        if (options.path == '/api/goto/42058027') {
          return _jsonBody(<String, dynamic>{
            'ok': true,
            'thread_id': 2484012,
            'post_id': '42058027',
            'sequence_no': 15,
            'page': 1,
            'archived': true,
            'local_url': '/thread/2484012?pid=42058027',
            'source_url': 'https://bbs.uestc.edu.cn/goto/42058027',
          });
        }
        return _jsonBody(
          <String, dynamic>{'ok': false, 'error': 'NOT_FOUND'},
          statusCode: 404,
        );
      });

      final found = await client.resolveGotoPost('42058027');
      expect(found, isNotNull);
      expect(found!.threadId, 2484012);
      expect(found.postId, '42058027');
      expect(found.sequenceNo, 15);
      expect(found.page, 1);
      expect(found.archived, isTrue);
      expect(found.localUrl, '/thread/2484012?pid=42058027');
      expect(found.sourceUrl, 'https://bbs.uestc.edu.cn/goto/42058027');

      expect(await client.resolveGotoPost('99999999'), isNull);
      expect(await client.resolveGotoPost('not-a-pid'), isNull);
    });

    test('findPostLocation calls /_/post/find and handles found & 404', () async {
      final direct = await _buildMockDirectClient((options) async {
        if (options.path.endsWith('/_/post/find') &&
            options.queryParameters['pid'] == 42058027) {
          return _jsonBody(<String, dynamic>{
            'code': 0,
            'data': <String, dynamic>{'thread_id': 2484012, 'position': 18},
          });
        }
        return _jsonBody(<String, dynamic>{'code': 404}, statusCode: 404);
      });

      final found = await direct.findPostLocation(42058027);
      expect(found, isNotNull);
      expect(found!.threadId, 2484012);
      expect(found.position, 18);

      expect(await direct.findPostLocation(99999999), isNull);
      expect(await direct.findPostLocation(0), isNull);
    });
  });

  group('UI: ExploreScreen, Quick Jump Dialog & GotoResolverScreen', () {
    testWidgets(
      'ExploreScreen instant jump tile & Quick Jump dialog display clear pid-only labels',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(
                SecureVault(backing: MemoryKeyValueVault()),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: const Scaffold(body: ExploreScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final field = find.byKey(const Key('x_explore_search_field'));
        for (final input in const <String>[
          'goto/42058027',
          'pid=42058027',
          'https://bbs.uestc.edu.cn/goto/42058027',
        ]) {
          await tester.enterText(field, input);
          await tester.pumpAndSettle();
          expect(
            find.text('按帖子编号定位楼层 #42058027'),
            findsOneWidget,
            reason: 'Explore instant jump label for "$input"',
          );
        }

        // Quick Jump dialog also displays clear pid-only label.
        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(
                SecureVault(backing: MemoryKeyValueVault()),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => FilledButton(
                    onPressed: () => showQuickJumpDialog(ctx),
                    child: const Text('OPEN_QJ'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('OPEN_QJ'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('x_quick_jump_field')),
          'goto/42058027',
        );
        await tester.pumpAndSettle();
        expect(find.text('按帖子编号定位楼层 #42058027'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'GotoResolverScreen shows X-style fallback card when unarchived / not found',
      (tester) async {
        final router = GoRouter(
          initialLocation: '/goto/42058027',
          routes: <RouteBase>[
            GoRoute(
              path: '/',
              builder: (_, __) => const Scaffold(body: Text('HOME_OK')),
            ),
            GoRoute(
              path: '/goto/:pid',
              builder: (_, state) => GotoResolverScreen(
                pid: state.pathParameters['pid'] ?? '',
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(
                SecureVault(backing: MemoryKeyValueVault()),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp.router(
              theme: XTheme.build(XThemeMode.light),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('goto_resolver_fallback_card')),
          findsOneWidget,
        );
        expect(find.text('在浏览器打开原站楼层'), findsOneWidget);
        expect(find.text('返回'), findsOneWidget);

        await tester.tap(find.byKey(const Key('goto_resolver_back_btn')));
        await tester.pumpAndSettle();
        expect(find.text('HOME_OK'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'GotoResolverScreen with threadIdHint redirects straight to /thread/:tid?pid=:pid',
      (tester) async {
        String? landedRoute;
        final router = GoRouter(
          initialLocation: '/goto/2234791/42058027',
          routes: <RouteBase>[
            GoRoute(
              path: '/goto/:tid/:pid',
              builder: (_, state) => GotoResolverScreen(
                pid: state.pathParameters['pid'] ?? '',
                threadIdHint: int.tryParse(state.pathParameters['tid'] ?? ''),
              ),
            ),
            GoRoute(
              path: '/thread/:tid',
              builder: (_, state) {
                landedRoute = state.uri.toString();
                return Scaffold(body: Text('THREAD_${state.pathParameters['tid']}'));
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(
                SecureVault(backing: MemoryKeyValueVault()),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp.router(
              theme: XTheme.build(XThemeMode.light),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(landedRoute, '/thread/2234791?pid=42058027');
        expect(find.text('THREAD_2234791'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'GotoResolverScreen keeps fallback card for unarchived cloud result even with valid Hepan direct session',
      (tester) async {
        const cfg = AppConfig();
        final vault = SecureVault(backing: MemoryKeyValueVault());
        final oauth = OAuthService(config: cfg, vault: vault);
        final cloudDio = Dio(
          BaseOptions(
            baseUrl: cfg.normalizedBbsOrigin,
            validateStatus: (s) => s != null && s < 600,
          ),
        )..httpClientAdapter = _MockAdapter((opts) async {
            if (opts.path == '/api/goto/42058027') {
              return _jsonBody(<String, dynamic>{
                'ok': true,
                'thread_id': 2484012,
                'post_id': '42058027',
                'archived': false,
                'source_url': 'https://bbs.uestc.edu.cn/goto/42058027',
              });
            }
            return _jsonBody(<String, dynamic>{'error': 'not_found'}, statusCode: 404);
          });
        final cloudClient = FuckUestcClient(
          config: cfg,
          oauthService: oauth,
          dio: cloudDio,
        );

        String? landedThread;
        final router = GoRouter(
          initialLocation: '/goto/42058027',
          routes: <RouteBase>[
            GoRoute(
              path: '/goto/:pid',
              builder: (_, state) => GotoResolverScreen(
                pid: state.pathParameters['pid'] ?? '',
              ),
            ),
            GoRoute(
              path: '/thread/:tid',
              builder: (_, state) {
                landedThread = state.uri.toString();
                return const Scaffold(body: Text('UNEXPECTED_THREAD'));
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        final authState = AuthSessionState(
          initialized: true,
          isAuthenticated: true,
          hepanSession: HepanDirectSession(
            bbsUid: 1001,
            bbsUsername: 'tester',
            authorization: 'auth-token',
            cookie: 'sid=1',
            refreshedAt: DateTime.utc(2027, 1, 2),
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              appConfigProvider.overrideWithValue(cfg),
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(vault),
              fuckUestcClientProvider.overrideWithValue(cloudClient),
              authSessionProvider.overrideWith(
                (ref) => _FixedAuthSessionNotifier(ref, authState),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp.router(
              theme: XTheme.build(XThemeMode.light),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(landedThread, isNull);
        expect(find.byKey(const Key('goto_resolver_fallback_card')), findsOneWidget);
        expect(find.text('主题 #2484012 尚未归档'), findsOneWidget);
        expect(find.text('在浏览器打开原站楼层'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'GotoResolverScreen direct lookup verifies archive existence before redirecting',
      (tester) async {
        const cfg = AppConfig();
        final vault = SecureVault(backing: MemoryKeyValueVault());
        final session = HepanDirectSession(
          bbsUid: 1001,
          bbsUsername: 'tester',
          authorization: 'auth-token',
          cookie: 'sid=1',
          refreshedAt: DateTime.utc(2027, 1, 2),
        );
        await vault.writeHepanSession(session);
        final oauth = OAuthService(config: cfg, vault: vault);

        var archiveStatusCode = 404;
        final cloudDio = Dio(
          BaseOptions(
            baseUrl: cfg.normalizedBbsOrigin,
            validateStatus: (s) => s != null && s < 600,
          ),
        )..httpClientAdapter = _MockAdapter((opts) async {
            if (opts.path == '/api/goto/42058027') {
              return _jsonBody(<String, dynamic>{'error': 'not_found'}, statusCode: 404);
            }
            if (opts.path == '/api/threads/2499999') {
              if (archiveStatusCode == 200) {
                return _jsonBody(<String, dynamic>{
                  'thread': <String, dynamic>{
                    'thread_id': 2499999,
                    'subject': '已归档主题',
                    'forum_id': 25,
                    'forum_name': '水手之家',
                  },
                  'posts': <Object>[],
                  'pagination': <String, dynamic>{'page': 1, 'total_pages': 1},
                });
              }
              return _jsonBody(
                <String, dynamic>{
                  'error': archiveStatusCode == 503 ? 'UPSTREAM_BUSY' : 'not_found',
                  'message': archiveStatusCode == 503 ? '服务暂时不可用' : '未找到',
                },
                statusCode: archiveStatusCode,
              );
            }
            return _jsonBody(<String, dynamic>{'error': 'not_found'}, statusCode: 404);
          });
        final cloudClient = FuckUestcClient(
          config: cfg,
          oauthService: oauth,
          dio: cloudDio,
        );

        final directDio = Dio(
          BaseOptions(
            baseUrl: cfg.normalizedHepanOrigin,
            validateStatus: (s) => s != null && s < 600,
          ),
        )..httpClientAdapter = _MockAdapter((opts) async {
            if (opts.path.contains('/_/post/find')) {
              return _jsonBody(<String, dynamic>{
                'code': 0,
                'data': <String, dynamic>{'tid': 2499999, 'position': 12},
              });
            }
            return _jsonBody(<String, dynamic>{'code': 404}, statusCode: 404);
          });
        final directClient = HepanDirectClient(
          config: cfg,
          vault: vault,
          dio: directDio,
        );

        final authState = AuthSessionState(
          initialized: true,
          isAuthenticated: true,
          hepanSession: session,
        );

        // Case A: direct lookup finds tid=2499999, archive returns 404 -> unarchived fallback (no retry)
        String? landedRoute;
        final routerUnarchived = GoRouter(
          initialLocation: '/goto/42058027',
          routes: <RouteBase>[
            GoRoute(
              path: '/goto/:pid',
              builder: (_, state) => GotoResolverScreen(
                pid: state.pathParameters['pid'] ?? '',
              ),
            ),
            GoRoute(
              path: '/thread/:tid',
              builder: (_, state) {
                landedRoute = state.uri.toString();
                return Scaffold(body: Text('THREAD_${state.pathParameters['tid']}'));
              },
            ),
          ],
        );
        addTearDown(routerUnarchived.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              appConfigProvider.overrideWithValue(cfg),
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(vault),
              fuckUestcClientProvider.overrideWithValue(cloudClient),
              hepanDirectClientProvider.overrideWithValue(directClient),
              authSessionProvider.overrideWith(
                (ref) => _FixedAuthSessionNotifier(ref, authState),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp.router(
              theme: XTheme.build(XThemeMode.light),
              routerConfig: routerUnarchived,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(landedRoute, isNull);
        expect(find.byKey(const Key('goto_resolver_fallback_card')), findsOneWidget);
        expect(find.text('主题 #2499999 尚未归档'), findsOneWidget);
        expect(find.text('重试解析'), findsNothing);

        // Case B: direct lookup finds tid=2499999, archive returns transient 503 -> shows retryable error,
        // and tapping "重试解析" once archive recovers (200) redirects straight to ThreadScreen!
        archiveStatusCode = 503;
        final routerTransient = GoRouter(
          initialLocation: '/goto/42058027',
          routes: <RouteBase>[
            GoRoute(
              path: '/goto/:pid',
              builder: (_, state) => GotoResolverScreen(
                pid: state.pathParameters['pid'] ?? '',
              ),
            ),
            GoRoute(
              path: '/thread/:tid',
              builder: (_, state) {
                landedRoute = state.uri.toString();
                return Scaffold(body: Text('THREAD_${state.pathParameters['tid']}'));
              },
            ),
          ],
        );
        addTearDown(routerTransient.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              appConfigProvider.overrideWithValue(cfg),
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              secureVaultProvider.overrideWithValue(vault),
              fuckUestcClientProvider.overrideWithValue(cloudClient),
              hepanDirectClientProvider.overrideWithValue(directClient),
              authSessionProvider.overrideWith(
                (ref) => _FixedAuthSessionNotifier(ref, authState),
              ),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp.router(
              theme: XTheme.build(XThemeMode.light),
              routerConfig: routerTransient,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(landedRoute, isNull);
        expect(find.text('归档校验暂不可用'), findsOneWidget);
        expect(find.text('重试解析'), findsOneWidget);

        // Archive recovers -> tapping "重试解析" redirects to ThreadScreen
        archiveStatusCode = 200;
        await tester.tap(find.text('重试解析'));
        await tester.pumpAndSettle();

        expect(landedRoute, '/thread/2499999?pid=42058027');
        expect(find.text('THREAD_2499999'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
