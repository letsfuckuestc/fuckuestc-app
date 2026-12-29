import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/auth/login_screen.dart';
import 'package:fuckuestc_app/features/bookmarks/bookmarks_screen.dart';
import 'package:fuckuestc_app/features/forums/forums_screen.dart';
import 'package:fuckuestc_app/features/hepan_connect/hepan_connect_screen.dart';
import 'package:fuckuestc_app/features/profile/profile_screen.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_avatar.dart';
import 'package:fuckuestc_app/shared/widgets/x_lightbox.dart';
import 'package:fuckuestc_app/shared/widgets/x_toast.dart';

Widget _wrapScreen(
  Widget child, {
  bool demoMode = true,
  HepanDirectSession? hepanSession,
}) {
  final vault = SecureVault(backing: MemoryKeyValueVault());
  if (hepanSession != null) {
    vault.writeHepanSession(hepanSession);
  }
  return ProviderScope(
    overrides: <Override>[
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      secureVaultProvider.overrideWithValue(vault),
      xNetworkImagesEnabledProvider.overrideWithValue(false),
    ],
    child: MaterialApp(
      theme: XTheme.build(XThemeMode.dim),
      home: XToastOverlay(
        child: _DemoBootstrapper(
          enableDemo: demoMode,
          hepanSession: hepanSession,
          child: Scaffold(body: child),
        ),
      ),
    ),
  );
}

class _DemoBootstrapper extends ConsumerStatefulWidget {
  const _DemoBootstrapper({
    required this.enableDemo,
    required this.child,
    this.hepanSession,
  });

  final bool enableDemo;
  final HepanDirectSession? hepanSession;
  final Widget child;

  @override
  ConsumerState<_DemoBootstrapper> createState() => _DemoBootstrapperState();
}

class _DemoBootstrapperState extends ConsumerState<_DemoBootstrapper> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(authSessionProvider.notifier);
      if (widget.enableDemo) {
        notifier.enterDemoMode();
      }
      if (widget.hepanSession != null) {
        notifier.setHepanSession(widget.hepanSession);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

void main() {
  group('ProfileScreen, ForumsScreen, BookmarksScreen, Login & HepanConnect',
      () {
    testWidgets('ProfileScreen renders X banner, badge, stats & 5 tabs',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapScreen(const ProfileScreen()));
      await tester.pumpAndSettle();

      expect(find.text('演示访客'), findsOneWidget);
      expect(find.byIcon(Icons.verified_rounded), findsOneWidget);
      expect(find.text('帖子'), findsOneWidget);
      expect(find.text('回复'), findsOneWidget);
      expect(find.text('赞过'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('关注'), findsOneWidget);

      // Switch to 赞过 tab and verify liked card & active X heart unlike button
      await tester.tap(find.text('赞过'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ForumsScreen directory opens single-forum feed',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapScreen(const ForumsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('版面目录'), findsOneWidget);
      expect(find.text('水手之家'), findsOneWidget);

      await tester.tap(find.text('水手之家'));
      await tester.pumpAndSettle();
      expect(find.text('最新回复'), findsOneWidget);
      expect(find.text('最新发布'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('BookmarksScreen switches between Bookmarks and History tabs',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapScreen(const BookmarksScreen()));
      await tester.pumpAndSettle();

      expect(find.text('仅置顶'), findsOneWidget);
      expect(find.text('秋招重要薪资参考'), findsOneWidget);

      await tester.tap(find.text('阅读历史'));
      await tester.pumpAndSettle();
      expect(find.text('全部历史'), findsOneWidget);
      expect(find.text('有新回复'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('LoginScreen shows PKCE, Device Code & offline preview guard',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapScreen(const LoginScreen(), demoMode: false),
      );
      await tester.pumpAndSettle();

      expect(find.text('登录 FuckUESTC'), findsOneWidget);
      expect(find.text('使用 8 位设备码登录'), findsOneWidget);
      expect(find.text('进入离线演示预览'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('HepanConnectScreen flags bbs_uid mismatch cleanly',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Demo bound UID is 10086; attach a mismatched direct session UID 99999.
      final mismatchedSession = HepanDirectSession(
        bbsUid: 99999,
        bbsUsername: '错登小号',
        authorization: 'tok_demo',
        cookie: 'c=1',
        refreshedAt: DateTime.utc(2026, 12, 29),
      );

      await tester.pumpWidget(
        _wrapScreen(
          const HepanConnectScreen(),
          hepanSession: mismatchedSession,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('清水河畔直连'), findsOneWidget);
      expect(find.textContaining('UID 99999'), findsOneWidget);
      expect(find.textContaining('UID 不一致'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('XLightbox 1:1 vertical drag fling dismisses smoothly',
        (tester) async {
      await tester.pumpWidget(
        _wrapScreen(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () {
                  XLightbox.show(
                    context,
                    items: const <XMediaItem>[
                      XMediaItem(
                        heroTag: 'fling_img',
                        previewUrl: '/attachment-preview/9',
                        originalUrl: '/attachment/9',
                      ),
                    ],
                  );
                },
                child: const Text('预览'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.byType(XLightbox), findsOneWidget);

      // Fling downward fast -> velocity-driven SpringSimulation dismisses lightbox.
      await tester.fling(
        find.byType(PageView),
        const Offset(0, 260),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.byType(XLightbox), findsNothing);
    });
  });

  group('Security & Cross-Account Privacy Regression Tests', () {
    test('resolveSafeImageHeaders restricts OAuth Bearer strictly to same-origin bbs.fuckuestc.com',
        () {
      const config = AppConfig();
      const authHeaders = <String, String>{
        'User-Agent': AppConfig.defaultUserAgent,
        'Authorization': 'Bearer super_secret_oauth_token',
      };

      // Strictly same-origin BBS media URLs receive Authorization
      expect(
        resolveSafeImageHeaders(
          resolvedUrl: resolveSafeImageUrl('/attachment-preview/123', config),
          config: config,
          bbsAuthHeaders: authHeaders,
        ),
        containsPair('Authorization', 'Bearer super_secret_oauth_token'),
      );
      expect(
        resolveSafeImageHeaders(
          resolvedUrl: 'https://bbs.fuckuestc.com:443/avatar/42',
          config: config,
          bbsAuthHeaders: authHeaders,
        ),
        containsPair('Authorization', 'Bearer super_secret_oauth_token'),
      );

      // External / downgraded / spoofed hosts & non-HTTP schemes MUST NEVER receive Authorization
      const untrustedUrls = <String>[
        'https://attacker.com/x.png',
        'http://bbs.fuckuestc.com/avatar/42',
        'https://bbs.fuckuestc.com:8443/avatar/42',
        'https://bbs.fuckuestc.com.attacker.com/x.png',
        'https://bbs.fuckuestc.com@attacker.com/x.png',
        'https://bbs.uestc.edu.cn/avatar/42',
        '//attacker.com/x.png',
        'javascript:alert(1)',
      ];
      for (final url in untrustedUrls) {
        final safeUrl = resolveSafeImageUrl(url, config);
        final headers = resolveSafeImageHeaders(
          resolvedUrl: safeUrl,
          config: config,
          bbsAuthHeaders: authHeaders,
        );
        expect(
          headers.containsKey('Authorization'),
          isFalse,
          reason: 'OAuth Bearer must not be sent to $url',
        );
        expect(headers['User-Agent'], config.userAgent);
      }
    });

    testWidgets(
        'XNetworkImage never attaches Authorization to third-party external image URLs',
        (tester) async {
      const fakeAuthHeaders = <String, String>{
        'User-Agent': AppConfig.defaultUserAgent,
        'Authorization': 'Bearer leak_check_token_xyz',
      };

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(true),
            mediaAuthHeadersProvider.overrideWith((ref) async => fakeAuthHeaders),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: const Scaffold(
              body: Column(
                children: <Widget>[
                  XNetworkImage(
                    key: Key('same_origin_img'),
                    url: '/attachment-preview/777',
                  ),
                  XNetworkImage(
                    key: Key('external_attacker_img'),
                    url: 'https://attacker.example/leak.png',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final sameOriginWidget = tester.widget<CachedNetworkImage>(
        find.descendant(
          of: find.byKey(const Key('same_origin_img')),
          matching: find.byType(CachedNetworkImage),
        ),
      );
      expect(
        sameOriginWidget.httpHeaders?['Authorization'],
        'Bearer leak_check_token_xyz',
      );

      final externalWidget = tester.widget<CachedNetworkImage>(
        find.descendant(
          of: find.byKey(const Key('external_attacker_img')),
          matching: find.byType(CachedNetworkImage),
        ),
      );
      expect(externalWidget.httpHeaders?.containsKey('Authorization'), isFalse);
      expect(
        externalWidget.httpHeaders?['User-Agent'],
        AppConfig.defaultUserAgent,
      );
    });

    test(
        'signOutFuckuestc clears pending_reaction_syncs and local caches to prevent cross-account bleed',
        () async {
      final store = MemoryLocalStore();
      final vault = SecureVault(backing: MemoryKeyValueVault());

      await vault.writeOAuthTokens(
        const OAuthTokens(accessToken: 'user_a_access_token'),
      );
      await store.enqueueReactionSync(
        PendingReactionSync(
          threadId: 2513226,
          sourcePostId: '41912102',
          reaction: 'support',
          supportCount: 10,
          opposeCount: 0,
          createdAt: DateTime.utc(2026, 12, 29),
          nextAttemptAt: DateTime.utc(2026, 12, 29),
        ),
      );
      await store.writeFeedCache(
        'for_you',
        const <FeedCardItem>[
          FeedCardItem(
            threadId: 2513226,
            forumId: 25,
            forumName: '水手之家',
            subject: '缓存帖',
            author: 'alice',
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: <Override>[
          localStoreProvider.overrideWithValue(store),
          secureVaultProvider.overrideWithValue(vault),
        ],
      );
      addTearDown(container.dispose);

      expect(await store.listPendingReactionSyncs(), hasLength(1));
      expect(await store.readFeedCache('for_you'), hasLength(1));

      await container.read(authSessionProvider.notifier).signOutFuckuestc();

      expect(await vault.readOAuthTokens(), isNull);
      expect(await store.listPendingReactionSyncs(), isEmpty);
      expect(await store.readFeedCache('for_you'), isEmpty);
      expect(container.read(authSessionProvider).isAuthenticated, isFalse);
    });
  });
}
