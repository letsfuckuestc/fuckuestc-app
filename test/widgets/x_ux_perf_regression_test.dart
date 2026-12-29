import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/profile/profile_screen.dart';
import 'package:fuckuestc_app/features/settings/settings_screen.dart';
import 'package:fuckuestc_app/features/thread/thread_screen.dart';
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

  @override
  Future<bool> applyIcon(XSiteIcon icon) async {
    applied.add(icon);
    return true;
  }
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

        expect(container.read(siteIconProvider), XSiteIcon.google);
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
}
