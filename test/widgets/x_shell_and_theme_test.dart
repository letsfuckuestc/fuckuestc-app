import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/app.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_adaptive_shell.dart';
import 'package:fuckuestc_app/shared/widgets/x_brand_icon.dart';

ProviderScope _buildTestScope({
  required Widget child,
  LocalStore? store,
  SecureVault? vault,
}) {
  return ProviderScope(
    overrides: <Override>[
      localStoreProvider.overrideWithValue(store ?? MemoryLocalStore()),
      secureVaultProvider.overrideWithValue(
        vault ?? SecureVault(backing: MemoryKeyValueVault()),
      ),
      xNetworkImagesEnabledProvider.overrideWithValue(false),
    ],
    child: child,
  );
}

void main() {
  group('XAdaptiveShell responsive layouts (zero overflow)', () {
    testWidgets('Desktop 1440x900 renders authentic 3-column X shell',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final router = buildAppRouter();
      addTearDown(router.dispose);

      await tester.pumpWidget(
        _buildTestScope(
          child: FuckUestcApp(routerOverride: router),
        ),
      );
      await tester.pumpAndSettle();

      // Enter demo mode so hotlist & feed render richly.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FuckUestcApp)),
      );
      container.read(authSessionProvider.notifier).enterDemoMode();
      await tester.pumpAndSettle();

      // Left nav items & official brand icon
      expect(find.byType(XBrandIcon), findsOneWidget);
      expect(find.text('清水河畔'), findsOneWidget);
      expect(find.text('首页'), findsOneWidget);
      expect(find.text('探索'), findsOneWidget);
      expect(find.text('版面'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('个人主页'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('直达 / 快捷搜索'), findsOneWidget);

      // Center 600px 4-Tab timeline
      expect(find.text('为你推荐'), findsOneWidget);
      expect(find.text('关注'), findsOneWidget);
      expect(find.text('最新'), findsOneWidget);
      expect(find.text('精华'), findsOneWidget);

      // Right desktop sidebar cards
      expect(find.text('河畔直连状态'), findsOneWidget);
      expect(find.text('今日热榜'), findsOneWidget);

      // Rapidly switch feed tabs (must NEVER freeze mid-transition!)
      for (final tab in const <String>['精华', '关注', '最新', '为你推荐']) {
        await tester.tap(find.text(tab));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();

      // Zero RenderFlex overflow errors
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'OAuth custom-scheme callback URI never hits Page Not Found in GoRouter',
        (tester) async {
      Uri? capturedUri;
      final router = buildAppRouter(
        initialLocation:
            'com.fuckuestc.app://oauth/callback?code=mcp_code_demo&state=st_123',
        onOAuthCallbackUri: (uri) => capturedUri = uri,
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        _buildTestScope(
          child: FuckUestcApp(routerOverride: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page Not Found'), findsNothing);
      expect(find.text('登录清水河畔'), findsOneWidget);
      expect(capturedUri?.queryParameters['code'], 'mcp_code_demo');
      expect(capturedUri?.queryParameters['state'], 'st_123');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Mobile 390x844 renders icon-only 5-slot bar (center quick jump), no FAB, and X Drawer',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final router = buildAppRouter();
      addTearDown(router.dispose);

      await tester.pumpWidget(
        _buildTestScope(
          child: FuckUestcApp(routerOverride: router),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(FuckUestcApp)),
      );
      container.read(authSessionProvider.notifier).enterDemoMode();
      await tester.pumpAndSettle();

      // Mobile icon-only 5-slot bottom bar (首页 / 搜索 / 直达 / 通知 / 我的)
      expect(find.byKey(const Key('mobile_nav_0')), findsOneWidget);
      expect(find.byKey(const Key('mobile_nav_1')), findsOneWidget);
      expect(find.byKey(const Key('mobile_quick_jump_nav_btn')), findsOneWidget);
      expect(find.byKey(const Key('mobile_nav_6')), findsOneWidget);
      expect(find.byKey(const Key('mobile_nav_4')), findsOneWidget);
      expect(find.text('首页'), findsNothing);
      expect(find.text('探索'), findsNothing);
      expect(find.text('版面'), findsNothing);

      // Floating FAB removed (moved to center bottom bar slot)
      expect(find.byType(FloatingActionButton), findsNothing);

      // Right desktop sidebar hidden on mobile
      expect(find.text('河畔直连状态'), findsNothing);

      // Left-edge back-exit swipe MUST NOT accidentally pull out the left drawer.
      final mobileScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(mobileScaffold.drawerEnableOpenDragGesture, isFalse);
      await tester.dragFrom(const Offset(4, 420), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(find.text('版面目录'), findsNothing);

      // Open left X Drawer via ScaffoldState (Bookmarks, Forums & Uptime reachable here)
      final scaffoldState =
          tester.state<ScaffoldState>(find.byType(Scaffold).first);
      scaffoldState.openDrawer();
      await tester.pumpAndSettle();
      expect(find.text('我的收藏'), findsOneWidget);
      expect(find.text('版面目录'), findsOneWidget);
      expect(find.text('河畔直连管理'), findsOneWidget);
      expect(find.text('服务状态'), findsOneWidget);
      expect(find.text('外观显示（三态主题）'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('Tablet 900x800 renders 72px icon rail without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(900, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final router = buildAppRouter();
      addTearDown(router.dispose);

      await tester.pumpWidget(
        _buildTestScope(
          child: FuckUestcApp(routerOverride: router),
        ),
      );
      await tester.pumpAndSettle();

      // Icon rail hides wide text nav label '直达 / 快捷搜索' and hides mobile bottom bar
      expect(find.byType(XAdaptiveShell), findsOneWidget);
      expect(find.text('直达 / 快捷搜索'), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('X 4-mode Theme (System / Light / Dim / Lights Out) & 6 Accents live switching',
      () {
    testWidgets('Settings X Display defaults to System (Light/Lights Out) and switches modes & Accent',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

      final router = buildAppRouter(initialLocation: '/settings');
      addTearDown(router.dispose);

      await tester.pumpWidget(
        _buildTestScope(
          child: FuckUestcApp(routerOverride: router),
        ),
      );
      await tester.pumpAndSettle();

      // Default is System (Light #FFFFFF on light OS, Lights Out #000000 on dark OS) + Blue (#1D9BF0)
      var theme = Theme.of(tester.element(find.text('外观显示（X Display）')));
      expect(theme.scaffoldBackgroundColor, const Color(0xFFFFFFFF));
      expect(theme.extension<XPalette>()!.accent, XAccentColor.blue.color);

      // Switching OS brightness to dark under System resolves directly to Lights Out (#000000)
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      await tester.pumpAndSettle();
      theme = Theme.of(tester.element(find.text('外观显示（X Display）')));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));

      // Switch explicitly to Dim (#15202B)
      await tester.tap(find.text('暗蓝 Dim'));
      await tester.pumpAndSettle();
      theme = Theme.of(tester.element(find.text('外观显示（X Display）')));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF15202B));

      // Switch explicitly to Light (#FFFFFF)
      await tester.tap(find.text('浅色'));
      await tester.pumpAndSettle();
      theme = Theme.of(tester.element(find.text('外观显示（X Display）')));
      expect(theme.scaffoldBackgroundColor, const Color(0xFFFFFFFF));

      // Switch explicitly to Lights Out (#000000)
      await tester.tap(find.text('纯黑'));
      await tester.pumpAndSettle();
      theme = Theme.of(tester.element(find.text('外观显示（X Display）')));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));

      // Switch accent to Pink (#F91880)
      await tester.tap(find.byTooltip('洋红'));
      await tester.pumpAndSettle();
      theme = Theme.of(tester.element(find.text('外观显示（X Display）')));
      expect(theme.extension<XPalette>()!.accent, XAccentColor.pink.color);

      expect(tester.takeException(), isNull);
    });
  });
}
