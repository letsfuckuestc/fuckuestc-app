import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/app.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/profile/profile_screen.dart';
import 'package:fuckuestc_app/features/settings/settings_screen.dart';
import 'package:fuckuestc_app/features/thread/thread_screen.dart';
import 'package:fuckuestc_app/features/thread/thread_widgets.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/utils/sample_data.dart';
import 'package:fuckuestc_app/shared/widgets/x_avatar.dart';
import 'package:fuckuestc_app/shared/widgets/x_brand_icon.dart';
import 'package:fuckuestc_app/shared/widgets/x_display_dialog.dart';
import 'package:fuckuestc_app/shared/widgets/x_feed_card.dart';
import 'package:fuckuestc_app/shared/widgets/x_motion_widgets.dart';
import 'package:go_router/go_router.dart';

class _MountCounterBox extends StatefulWidget {
  const _MountCounterBox({
    required this.label,
    required this.onInit,
    required this.onDispose,
  });

  final String label;
  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_MountCounterBox> createState() => _MountCounterBoxState();
}

class _MountCounterBoxState extends State<_MountCounterBox> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(widget.label);
}

class _RecordingAppIconService implements SystemAppIconService {
  final List<XSiteIcon> applied = <XSiteIcon>[];
  final List<bool> desktopFileFlags = <bool>[];

  @override
  Future<bool> applyIcon(
    XSiteIcon icon, {
    bool updateDesktopFiles = true,
  }) async {
    applied.add(icon);
    desktopFileFlags.add(updateDesktopFiles);
    return true;
  }
}

class _LongFeedMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    final Object body;
    if (path.contains('/api/app/bootstrap')) {
      body = <String, dynamic>{
        'user': <String, dynamic>{
          'id': 1,
          'username': 'Tester',
        },
        'following_count': 2,
        'bookmark_count': 1,
        'liked_count': 3,
      };
    } else if (path.contains('/api/feed/') || path.contains('/api/latest')) {
      body = <String, dynamic>{
        'page': 1,
        'has_more': false,
        'items': List<Map<String, dynamic>>.generate(
          18,
          (i) => <String, dynamic>{
            'thread_id': 2500000 + i,
            'forum_id': 25,
            'forum_name': '水手之家',
            'subject': '测试长信息流帖子标题 #$i — 顺滑收起验证',
            'snippet': '这是第 $i 条用于测试移动端 1:1 跟手收起与零跳动回归的真实结构预览正文内容。',
            'author': '河畔用户$i',
            'author_id': 10000 + i,
            'reply_count': 12 + i,
            'view_count': 340 + i * 10,
            'created_at': 1798500000 - i * 300,
            'latest_post_at': 1798550000 - i * 60,
          },
        ),
      };
    } else {
      body = <String, dynamic>{'items': const <Object>[]};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('v0.2.1 UX & Performance Regression Suite', () {
    testWidgets(
      'XFeedCard has NO SelectionArea and tapping subject text opens thread',
      (tester) async {
        var opened = false;
        final item = DemoFixtures.feedCards.first;

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: Scaffold(
                body: XFeedCard(
                  item: item,
                  onTap: () => opened = true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SelectionArea), findsNothing);
        await tester.tap(find.text(item.subject));
        await tester.pump();
        expect(opened, isTrue);
      },
    );

    testWidgets(
      'ThreadScreen OP author name tap navigates to /author/<uid>',
      (tester) async {
        String? pushedRoute;
        final demoThread = DemoFixtures.threadDetail(2484012);
        final opUid = demoThread.posts.first.authorId ?? demoThread.thread.authorId!;

        final router = GoRouter(
          initialLocation: '/thread/2484012',
          routes: <RouteBase>[
            GoRoute(
              path: '/thread/:tid',
              builder: (_, __) => const ThreadScreen(threadId: 2484012),
            ),
            GoRoute(
              path: '/author/:uid',
              builder: (_, state) {
                pushedRoute = '/author/${state.pathParameters['uid']}';
                return const Scaffold(body: Text('AUTHOR_PAGE_OK'));
              },
            ),
          ],
        );
        addTearDown(router.dispose);

        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);
        container.read(authSessionProvider.notifier).enterDemoMode();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(
              theme: XTheme.build(XThemeMode.dim),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final opTap = find.byKey(const Key('x_op_author_name_tap'));
        expect(opTap, findsOneWidget);
        await tester.tap(opTap);
        await tester.pumpAndSettle();

        expect(pushedRoute, '/author/$opUid');
        expect(find.text('AUTHOR_PAGE_OK'), findsOneWidget);
      },
    );

    testWidgets(
      'ProfileScreen edit button clears 80px circular avatar cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(480, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);
        container.read(authSessionProvider.notifier).enterDemoMode();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.dim),
              home: const Scaffold(body: ProfileScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final editBtnRect = tester.getRect(find.byKey(const Key('profile_edit_btn')));
        // Avatar sits at left=16..104 (80px + 8px border). Edit button MUST start >= 116px.
        expect(editBtnRect.left, greaterThanOrEqualTo(116.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'XAvatar standard /avatar/<uid> respects AvatarNegativeCache and renders bundled new Hepan mascot offline',
      (tester) async {
        expect(File(kDefaultHepanAvatarAsset).existsSync(), isTrue);
        expect(File(kAnonymousHepanAvatarAsset).existsSync(), isTrue);

        final negCache = AvatarNegativeCache();
        addTearDown(negCache.dispose);
        negCache.recordSource404(315441);

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              localStoreProvider.overrideWithValue(MemoryLocalStore()),
              avatarNegativeCacheProvider.overrideWithValue(negCache),
              xNetworkImagesEnabledProvider.overrideWithValue(true),
              mediaAuthHeadersProvider.overrideWith(
                (_) async => const <String, String>{},
              ),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.dim),
              home: const Scaffold(
                body: Row(
                  children: <Widget>[
                    XAvatar(
                      name: 'TestUser',
                      authorId: 315441,
                      avatarUrl: '/avatar/315441',
                    ),
                    XAvatar(
                      name: '匿名用户',
                      isAnonymous: true,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Both source404 and anonymous resolve directly to bundled official
        // new Hepan mascot assets with ZERO XNetworkImage requests!
        expect(find.byType(XNetworkImage), findsNothing);
        expect(find.byKey(const Key('x_avatar_default_asset')), findsOneWidget);
        expect(
          find.byKey(const Key('x_avatar_anonymous_asset')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'XFeedCard hides recommendation reason by default and respects showRecommendationReason toggle',
      (tester) async {
        final item = DemoFixtures.feedCards.first.copyWith(
          whyShown: '常看版块',
        );
        final store = MemoryReadingPreferencesStore();
        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            readingPreferencesStoreProvider.overrideWithValue(store),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: Scaffold(body: XFeedCard(item: item)),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('常看版块'), findsNothing);

        await container
            .read(readingPreferencesProvider.notifier)
            .setShowRecommendationReason(true);
        await tester.pumpAndSettle();

        expect(find.text('常看版块'), findsOneWidget);
      },
    );

    test('Bundled emoji manifest ships > 600 offline emoji entries on disk', () {
      final manifestFile = File('assets/emojis/manifest.json');
      expect(manifestFile.existsSync(), isTrue);
      BundledEmojiRegistry.instance.loadFromJsonString(
        manifestFile.readAsStringSync(),
      );
      expect(BundledEmojiRegistry.instance.entries.length, greaterThan(600));
      final samplePath = BundledEmojiRegistry.instance.assetPathFor('a', 1170);
      expect(samplePath, isNotNull);
      expect(File(samplePath!).existsSync(), isTrue);
    });

    testWidgets(
      'XDisplayPicker switches among all 9 site icons and updates XBrandIcon',
      (tester) async {
        for (final icon in XSiteIcon.values) {
          expect(File(icon.assetPath).existsSync(), isTrue);
        }

        final iconSpy = _RecordingAppIconService();
        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            readingPreferencesStoreProvider.overrideWithValue(
              MemoryReadingPreferencesStore(),
            ),
            systemAppIconServiceProvider.overrideWithValue(iconSpy),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: const Scaffold(
                body: SingleChildScrollView(
                  child: Column(
                    children: <Widget>[
                      XBrandIcon(key: Key('live_brand_icon')),
                      XDisplayPicker(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(container.read(siteIconProvider), XSiteIcon.boatInk);
        await tester.tap(find.byKey(const Key('x_site_icon_boat-google')));
        await tester.pumpAndSettle();
        expect(container.read(siteIconProvider), XSiteIcon.boatGoogle);
        expect(iconSpy.applied, contains(XSiteIcon.boatGoogle));
      },
    );

    testWidgets('SettingsScreen paginates into 5 clean category tabs',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            readingPreferencesStoreProvider.overrideWithValue(
              MemoryReadingPreferencesStore(),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in const <String>[
        '外观与阅读',
        '账号与河畔',
        '内容与推荐',
        '网络与缓存',
        '关于与更新',
      ]) {
        expect(find.text(label), findsOneWidget);
      }

      await tester.tap(find.text('网络与缓存'));
      await tester.pumpAndSettle();
      expect(find.text('双通道独立代理路由'), findsOneWidget);

      await tester.tap(find.text('关于与更新'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_changelog_tile')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'XAnimatedTabView and XStaggerReveal preserve child State across animation completion',
      (tester) async {
        var tab0Inits = 0;
        var tab0Disposes = 0;
        var tab1Inits = 0;
        var tab1Disposes = 0;
        var staggerInits = 0;
        var staggerDisposes = 0;

        final controller = TabController(length: 2, vsync: tester);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: Scaffold(
              body: Column(
                children: <Widget>[
                  XStaggerReveal(
                    index: 0,
                    child: _MountCounterBox(
                      label: 'STAGGER_0',
                      onInit: () => staggerInits++,
                      onDispose: () => staggerDisposes++,
                    ),
                  ),
                  Expanded(
                    child: XAnimatedTabView(
                      controller: controller,
                      children: <Widget>[
                        _MountCounterBox(
                          label: 'TAB_0',
                          onInit: () => tab0Inits++,
                          onDispose: () => tab0Disposes++,
                        ),
                        _MountCounterBox(
                          label: 'TAB_1',
                          onInit: () => tab1Inits++,
                          onDispose: () => tab1Disposes++,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(staggerInits, 1);
        expect(staggerDisposes, 0);
        expect(tab0Inits, 1);
        expect(tab0Disposes, 0);

        controller.animateTo(1);
        await tester.pumpAndSettle();
        expect(tab1Inits, 1);
        expect(tab1Disposes, 0);
        expect(tab0Disposes, 0);

        controller.animateTo(0);
        await tester.pumpAndSettle();
        expect(tab0Inits, 1);
        expect(tab0Disposes, 0);
        expect(tab1Inits, 1);
        expect(tab1Disposes, 0);
      },
    );
  });

  group('v0.2.3 Mobile Scroll Collapse, Back Navigation, Quote Dedup & Home Top',
      () {
    test(
      'BbDocument.hasDuplicateLeadingQuote detects Discuz quote matching reply_to and enriches jump metadata',
      () {
        const discuzBody =
            '[quote][size=2][url=forum.php?mod=redirect&goto=findpost&pid=41912105&ptid=2484012]'
            '[color=#999999]盏羽乡 发表于 2026-12-16 17:03[/color][/url][/size]\n'
            '以前喜欢吃的东西都觉得难吃了宿舍放一堆零食结果看到就想吐[/quote]\n'
            '要不要去校医院开药';
        final doc = BbCodeParser.parse(discuzBody);
        expect(
          doc.hasDuplicateLeadingQuote(
            pid: '41912105',
            floor: 5,
            author: '盏羽乡',
            snippet: '以前喜欢吃的东西都觉得难吃了宿舍放一堆零食…',
          ),
          isTrue,
        );

        final merged = doc.mergeLeadingQuoteMetadata(
          pid: '41912105',
          floor: 5,
          author: '盏羽乡',
        );
        final first = merged.blocks.first as BbQuoteNode;
        expect(first.targetFloor, 5);
        expect(first.targetPid, '41912105');

        // Plain body without [quote] MUST NOT suppress replyTo chip.
        final plainDoc = BbCodeParser.parse('完全同意你的说法');
        expect(
          plainDoc.hasDuplicateLeadingQuote(
            pid: '41912105',
            floor: 5,
            author: '盏羽乡',
            snippet: '以前喜欢吃的东西都觉得难吃了',
          ),
          isFalse,
        );

        // Unrelated external quote MUST NOT suppress replyTo chip.
        final unrelatedDoc = BbCodeParser.parse('[quote]鲁迅说过一句话[/quote]\n回复你');
        expect(
          unrelatedDoc.hasDuplicateLeadingQuote(
            pid: '41912105',
            floor: 5,
            author: '盏羽乡',
            snippet: '以前喜欢吃的东西都觉得难吃了',
          ),
          isFalse,
        );

        // Explicit conflicting PID by the SAME author MUST NOT suppress replyTo!
        expect(
          doc.hasDuplicateLeadingQuote(
            pid: '99999999',
            floor: 12,
            author: '盏羽乡',
            snippet: '以前喜欢吃的东西都觉得难吃了',
          ),
          isFalse,
        );

        // Same author WITHOUT pid/floor but DIFFERENT snippet MUST NOT suppress!
        final authorOnlyQuote = BbCodeParser.parse(
          '[quote=盏羽乡]这是另一楼完全不同的内容[/quote]\n回复',
        );
        expect(
          authorOnlyQuote.hasDuplicateLeadingQuote(
            author: '盏羽乡',
            snippet: '以前喜欢吃的东西都觉得难吃了',
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'ThreadScreen suppresses duplicate replyTo chip when BBCode already starts with same BbQuoteNode',
      (tester) async {
        const detail = ThreadDetailResponse(
          thread: ThreadMeta(
            threadId: 2484012,
            forumId: 25,
            forumName: '水手之家',
            subject: '测试引用去重',
            author: '楼主A',
            authorId: 1001,
            replyCount: 2,
          ),
          posts: <PostItem>[
            PostItem(
              sourcePostId: '100',
              sequenceNo: 1,
              isOp: true,
              author: '楼主A',
              authorId: 1001,
              content: '原帖内容',
            ),
            PostItem(
              sourcePostId: '101',
              sequenceNo: 7,
              author: 'firefly',
              authorId: 1002,
              content:
                  '[quote][size=2][url=forum.php?mod=redirect&goto=findpost&pid=41912105&ptid=2484012]'
                  '[color=#999999]盏羽乡 发表于 2026-12-16 17:03[/color][/url][/size]\n'
                  '以前喜欢吃的东西都觉得难吃了[/quote]\n要不要去校医院开药',
              replyTo: ReplyToInfo(
                pid: '41912105',
                floor: 5,
                author: '盏羽乡',
                snippet: '以前喜欢吃的东西都觉得难吃了',
              ),
            ),
            PostItem(
              sourcePostId: '102',
              sequenceNo: 8,
              author: '无quote用户',
              authorId: 1003,
              content: '直接回复正文',
              replyTo: ReplyToInfo(
                pid: '100',
                floor: 1,
                author: '楼主A',
                snippet: '原帖内容',
              ),
            ),
          ],
          totalPosts: 3,
        );

        tester.view.physicalSize = const Size(420, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);
        container.read(authSessionProvider.notifier).enterDemoMode();

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: const ThreadScreen(
                threadId: 2484012,
                initialDetail: detail,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Floor #7 has matching [quote] + replyTo -> duplicate grey chip suppressed!
        expect(find.textContaining('回复 @盏羽乡'), findsNothing);
        // The rich BbQuoteNode card + jump CTA remain intact.
        expect(find.textContaining('盏羽乡 发表于 2026-12-16 17:03'), findsOneWidget);
        expect(find.text('要不要去校医院开药'), findsOneWidget);

        // Floor #8 has replyTo WITHOUT [quote] -> grey replyTo chip still renders!
        expect(find.textContaining('回复 @楼主A'), findsOneWidget);
      },
    );

    testWidgets(
      'Mobile scroll collapses chrome 1:1 with ZERO ListView rect jump and Home tap scrolls back to top',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final vault = SecureVault(backing: MemoryKeyValueVault());
        await vault.writeOAuthTokens(
          OAuthTokens(
            accessToken: 'tok_scroll_test',
            refreshToken: 'ref_scroll_test',
            expiresAt: DateTime.utc(2099),
          ),
        );
        final mockDio = Dio(BaseOptions(validateStatus: (_) => true))
          ..httpClientAdapter = _LongFeedMockAdapter();
        final oauth = OAuthService(
          config: const AppConfig(),
          vault: vault,
          dio: mockDio,
        );
        final client = FuckUestcClient(
          config: const AppConfig(),
          oauthService: oauth,
          dio: mockDio,
        );

        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(vault),
            oauthServiceProvider.overrideWithValue(oauth),
            fuckUestcClientProvider.overrideWithValue(client),
            readingPreferencesStoreProvider.overrideWithValue(
              MemoryReadingPreferencesStore(),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);

        final router = buildAppRouter();
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: FuckUestcApp(routerOverride: router),
          ),
        );
        await tester.pumpAndSettle();

        final collapse = container.read(mobileChromeCollapseProvider);
        expect(collapse.value, 0.0);

        final listFinder = find.byKey(
          const PageStorageKey<String>('feed_tab_for_you'),
        );
        expect(listFinder, findsOneWidget);
        final rectBefore = tester.getRect(listFinder);

        // Drag upward (scroll feed down 240px): chrome must collapse to 1.0
        // and STAY 1.0 without snapping back, and ListView rect MUST NOT change!
        await tester.drag(listFinder, const Offset(0, -240));
        await tester.pumpAndSettle();

        expect(collapse.value, closeTo(1.0, 0.01));
        final rectAfterCollapse = tester.getRect(listFinder);
        expect(rectAfterCollapse, rectBefore);

        final scrollableState = tester.state<ScrollableState>(
          find.descendant(
            of: listFinder,
            matching: find.byType(Scrollable),
          ),
        );
        expect(scrollableState.position.pixels, greaterThan(100.0));

        // Drag downward 160px: chrome reveals cleanly back to 0.0 with ZERO rect shift.
        await tester.drag(listFinder, const Offset(0, 160));
        await tester.pumpAndSettle();
        expect(collapse.value, closeTo(0.0, 0.01));
        expect(tester.getRect(listFinder), rectBefore);

        // Scroll down again, then reveal bottom bar partially and tap Home tab:
        // tapping Home while on Home MUST scroll back to post #1 (offset == 0).
        await tester.drag(listFinder, const Offset(0, -320));
        await tester.pumpAndSettle();
        expect(scrollableState.position.pixels, greaterThan(180.0));

        // Reveal bottom bar slightly so it's tappable, then tap Home icon.
        await tester.drag(listFinder, const Offset(0, 120));
        await tester.pumpAndSettle();
        expect(scrollableState.position.pixels, greaterThan(50.0));

        await tester.tap(find.byKey(const Key('mobile_nav_0')));
        await tester.pumpAndSettle();
        expect(scrollableState.position.pixels, closeTo(0.0, 0.5));
        expect(collapse.value, closeTo(0.0, 0.01));

        // Cleanly stop background periodic workers & unmount tree before exit.
        container.read(reactionSyncWorkerProvider).stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      'Mobile system back returns from non-Home branches to Home, resets feed tab, and guards exit with toast',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            readingPreferencesStoreProvider.overrideWithValue(
              MemoryReadingPreferencesStore(),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);
        container.read(authSessionProvider.notifier).enterDemoMode();

        final router = buildAppRouter();
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: FuckUestcApp(routerOverride: router),
          ),
        );
        await tester.pumpAndSettle();

        // Navigate Home -> Profile -> Settings.
        router.go('/profile');
        await tester.pumpAndSettle();
        router.go('/settings');
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/settings');

        // Back #1: Settings -> Profile (does NOT exit app!).
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/profile');

        // Back #2: Profile -> Home.
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/');

        // Switch Home tab to 最新, then Back #3 returns to 为你推荐 (tab 0).
        await tester.tap(find.text('最新'));
        await tester.pumpAndSettle();
        expect(container.read(homeFeedTabIndexProvider), 2);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(homeFeedTabIndexProvider), 0);

        // Back #4 on Home tab 0 shows confirming toast instead of immediate exit.
        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.text('再滑一次退出清水河畔'), findsOneWidget);

        // Opening /thread/:tid -> opening in-thread search -> Back #5 closes
        // search (stays in thread), Back #6 pops thread back to Home!
        unawaited(router.push('/thread/2484012'));
        await tester.pumpAndSettle();
        expect(find.byType(ThreadScreen), findsOneWidget);
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          '/thread/2484012',
        );
        // Bottom nav bar must be hidden on detail route (/thread/:tid).
        expect(
          find.byKey(const Key('mobile_bottom_bar_collapse')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('x_thread_search_toggle_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(ThreadSearchBar), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ThreadSearchBar), findsNothing);
        expect(find.byType(ThreadScreen), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(ThreadScreen), findsNothing);
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          '/',
        );

        // Let the toast from Back #4 auto-dismiss cleanly before verifying
        // rapid double back-swipe from /thread/:tid produces zero exit toast.
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('再滑一次退出清水河畔'), findsNothing);

        // Regression test: rapid double back-swipe while leaving /thread/:tid
        // MUST land cleanly on '/' without exiting or even firing exit toast!
        unawaited(router.push('/thread/2484012'));
        await tester.pumpAndSettle();
        expect(find.byType(ThreadScreen), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.byType(ThreadScreen), findsNothing);
        expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          '/',
        );
        expect(find.text('再滑一次退出清水河畔'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Thread reply vertical connector draws strictly between A -> B(replies to A) and never from B to unrelated C',
      (tester) async {
        tester.view.physicalSize = const Size(390, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final mockDio = Dio(BaseOptions(validateStatus: (_) => true));
        mockDio.httpClientAdapter = _ConnectorTestMockAdapter();
        final memVault = SecureVault(backing: MemoryKeyValueVault());
        await memVault.writeOAuthTokens(
          OAuthTokens(
            accessToken: 'conn_tok',
            refreshToken: 'conn_ref',
            scope: 'read write',
            expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
            clientId: 'fuckuestc-app',
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        final mockOAuth = OAuthService(
          config: const AppConfig(),
          vault: memVault,
          dio: mockDio,
        );

        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(memVault),
            oauthServiceProvider.overrideWithValue(mockOAuth),
            readingPreferencesStoreProvider.overrideWithValue(
              MemoryReadingPreferencesStore(),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
            fuckUestcClientProvider.overrideWithValue(
              FuckUestcClient(
                config: const AppConfig(),
                oauthService: mockOAuth,
                dio: mockDio,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final router = buildAppRouter(initialLocation: '/thread/77777');
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: FuckUestcApp(routerOverride: router),
          ),
        );
        await tester.pumpAndSettle();

        // Scroll down to ensure #8, #9, #10 are all built inside viewport.
        final scrollable = find.byType(Scrollable).first;
        await tester.drag(scrollable, const Offset(0, -180));
        await tester.pumpAndSettle();

        // Floor #8 (pid=800): standalone A replied to by #9 -> bottom line ONLY!
        expect(find.byKey(const Key('x_thread_connector_top_800')), findsNothing);
        expect(find.byKey(const Key('x_thread_connector_800')), findsOneWidget);

        // Floor #9 (pid=900): B replying to #8, followed by unrelated #10 ->
        // top line ONLY, NO stray bottom line toward #10!
        expect(
          find.byKey(const Key('x_thread_connector_top_900')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('x_thread_connector_900')), findsNothing);

        // Floor #10 (pid=1000): unrelated C -> NO top or bottom line!
        expect(
          find.byKey(const Key('x_thread_connector_top_1000')),
          findsNothing,
        );
        expect(find.byKey(const Key('x_thread_connector_1000')), findsNothing);

        container.read(reactionSyncWorkerProvider).stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Settings account tab exposes default-ON client thread report toggle and persists changes',
      (tester) async {
        tester.view.physicalSize = const Size(420, 860);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final prefsStore = MemoryReadingPreferencesStore();
        final container = ProviderContainer(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            readingPreferencesStoreProvider.overrideWithValue(prefsStore),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
        );
        addTearDown(container.dispose);
        container.read(authSessionProvider.notifier).enterDemoMode();

        final router = buildAppRouter(initialLocation: '/settings');
        addTearDown(router.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: FuckUestcApp(routerOverride: router),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Tab 1 ('账号与河畔').
        await tester.tap(find.text('账号与河畔'));
        await tester.pumpAndSettle();

        final switchFinder = find.byKey(
          const Key('x_client_thread_report_switch'),
        );
        expect(switchFinder, findsOneWidget);
        expect(
          container.read(readingPreferencesProvider).enableClientThreadReport,
          isTrue,
        );

        await tester.tap(switchFinder);
        await tester.pumpAndSettle();

        expect(
          container.read(readingPreferencesProvider).enableClientThreadReport,
          isFalse,
        );
        expect((await prefsStore.read()).enableClientThreadReport, isFalse);

        container.read(reactionSyncWorkerProvider).stop();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 3));
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _ConnectorTestMockAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    final Map<String, dynamic> body;
    if (path.contains('/api/app/bootstrap')) {
      body = <String, dynamic>{
        'ok': true,
        'user': <String, dynamic>{'id': 1, 'username': 'Tester'},
        'client_report_enabled': true,
        'is_trusted_reporter': true,
      };
    } else if (path.contains('/api/threads/77777')) {
      body = <String, dynamic>{
        'ok': true,
        'thread': <String, dynamic>{
          'thread_id': 77777,
          'forum_id': 25,
          'forum_name': '水手之家',
          'subject': '回复竖线测试主题',
          'author': '楼主A',
          'author_id': 10,
          'created_at': 1798500000,
          'latest_post_at': 1798600000,
          'reply_count': 3,
        },
        'page': 1,
        'per_page': 20,
        'total_pages': 1,
        'total_posts': 4,
        'posts': <Map<String, dynamic>>[
          <String, dynamic>{
            'source_post_id': '100',
            'sequence_no': 1,
            'author': '楼主A',
            'author_id': 10,
            'posted_at': 1798500000,
            'content': '首楼内容',
            'is_op': true,
          },
          <String, dynamic>{
            'source_post_id': '800',
            'sequence_no': 8,
            'author': '阿波罗尼斯球',
            'author_id': 80,
            'posted_at': 1798510000,
            'content': '是在硕丰6旁边的博士组团门口争论的吗？',
          },
          <String, dynamic>{
            'source_post_id': '900',
            'sequence_no': 9,
            'author': '楼主A',
            'author_id': 10,
            'posted_at': 1798520000,
            'content': '是的',
            'reply_to': <String, dynamic>{
              'pid': '800',
              'floor': 8,
              'author': '阿波罗尼斯球',
              'snippet': '是在硕丰6旁边的博士组团门口争论的吗？',
            },
          },
          <String, dynamic>{
            'source_post_id': '1000',
            'sequence_no': 10,
            'author': '剑御玫瑰',
            'author_id': 100,
            'posted_at': 1798530000,
            'content': '我单独发一条无关回复',
          },
        ],
      };
    } else {
      body = <String, dynamic>{'ok': true};
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
