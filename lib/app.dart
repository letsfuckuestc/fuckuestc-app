import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/core.dart';
import 'features/auth/login_screen.dart';
import 'features/bookmarks/bookmarks_screen.dart';
import 'features/explore/explore_screen.dart';
import 'features/feed/feed_screen.dart';
import 'features/forums/forums_screen.dart';
import 'features/hepan_connect/hepan_connect_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/profile/author_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/settings/changelog_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/thread/goto_resolver_screen.dart';
import 'features/thread/thread_screen.dart';
import 'features/tools/hepan_tools_screen.dart';
import 'features/uptime/uptime_screen.dart';
import 'shared/state/app_state.dart';
import 'shared/state/force_update_provider.dart';
import 'shared/state/notifications_keepalive_providers.dart';
import 'shared/widgets/force_update_gate.dart';
import 'shared/widgets/x_adaptive_shell.dart';
import 'shared/widgets/x_notification_banner.dart';
import 'shared/widgets/x_toast.dart';
import 'shared/widgets/x_update_dialog.dart';

const List<String> _kShellBranchRoutes = <String>[
  '/',
  '/explore',
  '/forums',
  '/bookmarks',
  '/profile',
  '/settings',
  '/notifications',
];

/// Returns `true` when [uri] is an OAuth 2.0 PKCE callback deep link
/// (`com.fuckuestc.app://oauth/callback?...` or `/oauth/callback` or `/callback`).
bool isOAuthCallbackLocation(Uri uri) {
  if (uri.scheme.toLowerCase() == 'com.fuckuestc.app' &&
      uri.host.toLowerCase() == 'oauth') {
    return true;
  }
  final path = uri.path.toLowerCase();
  if ((path == '/oauth/callback' || path == '/callback') &&
      (uri.queryParameters.containsKey('code') ||
          uri.queryParameters.containsKey('error') ||
          uri.queryParameters.containsKey('state'))) {
    return true;
  }
  return false;
}

/// Route transition tailored per platform:
/// - iOS: native [CupertinoPage] enabling interactive edge right-swipe back.
/// - Android: native [MaterialPage] so Android OS system edge-back is the sole
///   back trigger (avoids racing Cupertino's left-edge swipe recognizer with
///   Android system back, which caused intermittent double-pop app exits).
/// - Desktop: crisp `200ms kEaseOut` subtle center-column horizontal glide
///   (`Offset(0.04, 0) -> zero`) + fade so the persistent outer shell never
///   jumps; degrades to fade-only under reduced motion.
Page<void> _xRoutePage({
  required GoRouterState state,
  required Widget child,
}) {
  if (!kIsWeb && Platform.isIOS) {
    return CupertinoPage<void>(
      key: state.pageKey,
      child: child,
    );
  }
  if (!kIsWeb && Platform.isAndroid) {
    return MaterialPage<void>(
      key: state.pageKey,
      child: child,
    );
  }
  return CustomTransitionPage<void>(
    key: state.pageKey,
    transitionDuration: const Duration(milliseconds: 200),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    child: child,
    transitionsBuilder: (context, animation, secondaryAnimation, pageChild) {
      if (kReducedMotionGate(context)) {
        return FadeTransition(opacity: animation, child: pageChild);
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: kEaseOut,
        reverseCurve: kEaseOut,
      );
      return FadeTransition(
        opacity: Tween<double>(begin: 0.0, end: 1.0).animate(curved),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.04, 0),
            end: Offset.zero,
          ).animate(curved),
          child: pageChild,
        ),
      );
    },
  );
}

int _branchIndexForPath(String path) {
  if (path.startsWith('/explore')) return 1;
  if (path.startsWith('/forums')) return 2;
  if (path.startsWith('/bookmarks')) return 3;
  if (path.startsWith('/profile') || path.startsWith('/author')) return 4;
  if (path.startsWith('/settings') ||
      path.startsWith('/hepan-connect') ||
      path.startsWith('/changelog') ||
      path.startsWith('/tools') ||
      path.startsWith('/uptime')) {
    return 5;
  }
  if (path.startsWith('/notifications')) return 6;
  return 0;
}

bool _isDetailPath(String path) {
  return path.startsWith('/thread/') ||
      path.startsWith('/goto/') ||
      path.startsWith('/author/') ||
      path.startsWith('/hepan-connect') ||
      path.startsWith('/changelog') ||
      path.startsWith('/tools') ||
      path.startsWith('/uptime');
}

/// Builds the application's [GoRouter] with a persistent outer [ShellRoute]
/// hosting [XAdaptiveShell] so Desktop's left nav and right sidebar NEVER
/// unmount or jump when navigating into `/thread/:tid`, `/author/:uid`, or
/// `/hepan-connect` — only the center column transitions smoothly!
GoRouter buildAppRouter({
  String initialLocation = '/',
  void Function(Uri callbackUri)? onOAuthCallbackUri,
}) {
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root_nav');
  final shellNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'shell_nav');

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    redirect: (context, state) {
      if (isOAuthCallbackLocation(state.uri)) {
        onOAuthCallbackUri?.call(state.uri);
        return '/login';
      }
      return null;
    },
    errorBuilder: (context, state) {
      if (isOAuthCallbackLocation(state.uri)) {
        onOAuthCallbackUri?.call(state.uri);
        return const LoginScreen();
      }
      final palette = context.xPalette;
      return Scaffold(
        backgroundColor: palette.surface,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.explore_off_outlined,
                  size: 42,
                  color: palette.inkSecondary,
                ),
                const SizedBox(height: 12),
                Text(
                  '页面未找到',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: () => context.go('/'),
                  child: const Text('返回首页'),
                ),
              ],
            ),
          ),
        ),
      );
    },
    routes: <RouteBase>[
      ShellRoute(
        navigatorKey: shellNavigatorKey,
        builder: (context, state, child) {
          final path = state.uri.path;
          return XAdaptiveShell(
            selectedBranchIndex: _branchIndexForPath(path),
            isDetailRoute: _isDetailPath(path),
            onSelectBranch: (idx) {
              if (idx >= 0 && idx < _kShellBranchRoutes.length) {
                context.go(_kShellBranchRoutes[idx]);
              }
            },
            body: child,
          );
        },
        routes: <RouteBase>[
          StatefulShellRoute.indexedStack(
            parentNavigatorKey: shellNavigatorKey,
            builder: (context, state, navigationShell) => navigationShell,
            branches: <StatefulShellBranch>[
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/',
                    builder: (context, state) => const FeedScreen(),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/explore',
                    builder: (context, state) => ExploreScreen(
                      initialQuery: state.uri.queryParameters['q'],
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/forums',
                    builder: (context, state) => ForumsScreen(
                      initialForumId: int.tryParse(
                        state.uri.queryParameters['fid'] ?? '',
                      ),
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/bookmarks',
                    builder: (context, state) => BookmarksScreen(
                      initialTab:
                          state.uri.queryParameters['tab'] ?? 'bookmarks',
                    ),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/profile',
                    builder: (context, state) => const ProfileScreen(),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/settings',
                    builder: (context, state) => const SettingsScreen(),
                  ),
                ],
              ),
              StatefulShellBranch(
                routes: <RouteBase>[
                  GoRoute(
                    path: '/notifications',
                    builder: (context, state) => const NotificationsScreen(),
                  ),
                ],
              ),
            ],
          ),

          // Conversation Thread route: transitions ONLY inside the center
          // column of the persistent XAdaptiveShell (zero full-page jump!).
          GoRoute(
            path: '/thread/:tid',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) {
              final tid = int.tryParse(state.pathParameters['tid'] ?? '') ?? 0;
              final page =
                  int.tryParse(state.uri.queryParameters['page'] ?? '') ?? 1;
              final floor =
                  int.tryParse(state.uri.queryParameters['floor'] ?? '');
              final pid = state.uri.queryParameters['pid'];
              return _xRoutePage(
                state: state,
                child: ThreadScreen(
                  threadId: tid,
                  initialPage: page,
                  targetFloor: floor,
                  highlightPid: pid,
                ),
              );
            },
          ),

          // Hepan `/goto/:tid/:pid` pair immediately redirects to `/thread/:tid?pid=:pid`.
          GoRoute(
            path: '/goto/:tid/:pid',
            parentNavigatorKey: shellNavigatorKey,
            redirect: (context, state) {
              final tid = int.tryParse(state.pathParameters['tid'] ?? '');
              final pid = (state.pathParameters['pid'] ?? '').trim();
              if (tid != null &&
                  tid > 0 &&
                  RegExp(r'^[1-9]\d{0,17}$').hasMatch(pid)) {
                return '/thread/$tid?pid=$pid';
              }
              return null;
            },
            pageBuilder: (context, state) {
              final tid = int.tryParse(state.pathParameters['tid'] ?? '');
              final pid = (state.pathParameters['pid'] ?? '').trim();
              return _xRoutePage(
                state: state,
                child: GotoResolverScreen(
                  pid: pid,
                  threadIdHint: tid,
                ),
              );
            },
          ),

          // Hepan `/goto/:tidOrPid` post-ID resolver route.
          GoRoute(
            path: '/goto/:tidOrPid',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) {
              final raw = (state.pathParameters['tidOrPid'] ?? '').trim();
              return _xRoutePage(
                state: state,
                child: GotoResolverScreen(pid: raw),
              );
            },
          ),

          // Public Author Profile route
          GoRoute(
            path: '/author/:uid',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) {
              final uid = int.tryParse(state.pathParameters['uid'] ?? '') ?? 0;
              return _xRoutePage(
                state: state,
                child: AuthorScreen(uid: uid),
              );
            },
          ),

          // Direct Hepan Connect route
          GoRoute(
            path: '/hepan-connect',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) => _xRoutePage(
              state: state,
              child: const HepanConnectScreen(),
            ),
          ),

          // Public Changelog route (stays inside persistent ShellRoute)
          GoRoute(
            path: '/changelog',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) => _xRoutePage(
              state: state,
              child: const ChangelogScreen(),
            ),
          ),

          // Dedicated X-style Hepan Tools route ("河畔助手": Keep-Alive & DaHongLou Auto-Water)
          GoRoute(
            path: '/tools',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) => _xRoutePage(
              state: state,
              child: HepanToolsScreen(
                initialTab: state.uri.queryParameters['tab'] ?? 'keepalive',
              ),
            ),
          ),

          // Live X-style Uptime & Crawler/AI Tagging status dashboard
          GoRoute(
            path: '/uptime',
            parentNavigatorKey: shellNavigatorKey,
            pageBuilder: (context, state) => _xRoutePage(
              state: state,
              child: const UptimeScreen(),
            ),
          ),
        ],
      ),

      // Defense-in-depth OAuth callback route (full-screen, outside shell)
      GoRoute(
        path: '/oauth/callback',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => _xRoutePage(
          state: state,
          child: const LoginScreen(),
        ),
      ),

      // Clean standalone X-styled OAuth Login gate (full-screen, outside shell)
      GoRoute(
        path: '/login',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => _xRoutePage(
          state: state,
          child: const LoginScreen(),
        ),
      ),
    ],
  );
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = buildAppRouter(
    onOAuthCallbackUri: (uri) {
      unawaited(
        ref.read(authSessionProvider.notifier).completeOAuthCallbackUri(uri),
      );
    },
  );
  ref.onDispose(router.dispose);
  return router;
});

/// Root Qingshuihepan application wired with live X 3-mode theme + 6 accents,
/// [GoRouter], global Android OAuth deep-link listener, silent startup update
/// check, and interruptible [XToastOverlay].
class FuckUestcApp extends ConsumerStatefulWidget {
  const FuckUestcApp({
    super.key,
    this.routerOverride,
    this.enableAutoUpdateCheck = false,
  });

  final GoRouter? routerOverride;

  /// Enables non-blocking startup update check (enabled in `main.dart`, off by
  /// default in widget tests to prevent stray network calls or pending timers).
  final bool enableAutoUpdateCheck;

  @override
  ConsumerState<FuckUestcApp> createState() => _FuckUestcAppState();
}

class _FuckUestcAppState extends ConsumerState<FuckUestcApp> {
  static const MethodChannel _oauthLinksChannel =
      MethodChannel('com.fuckuestc.app/oauth_links');

  Timer? _startupUpdateTimer;
  Timer? _notifPermTimer;
  LocalNotificationService? _notifService;
  bool _promptedUpdate = false;

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    final notifSvc = ref.read(localNotificationServiceProvider);
    _notifService = notifSvc;
    notifSvc.setOnNotificationTap(_navigateFromNotification);
    if (_isAndroid) {
      _oauthLinksChannel.setMethodCallHandler(_handleOAuthChannelCall);
      unawaited(_drainInitialAndroidOAuthUri());
      unawaited(_drainInitialNotificationRoute());
    }
    if (widget.enableAutoUpdateCheck) {
      _startupUpdateTimer = Timer(
        const Duration(milliseconds: 1800),
        _runSilentUpdateCheck,
      );
      if (_isAndroid) {
        _notifPermTimer = Timer(
          const Duration(milliseconds: 2800),
          _requestNotificationPermissionIfBound,
        );
      }
    }
  }

  @override
  void dispose() {
    _notifService?.setOnNotificationTap(null);
    _notifService = null;
    if (_isAndroid) {
      _oauthLinksChannel.setMethodCallHandler(null);
    }
    _startupUpdateTimer?.cancel();
    _notifPermTimer?.cancel();
    super.dispose();
  }

  Future<void> _drainInitialNotificationRoute() async {
    final route =
        await ref.read(localNotificationServiceProvider).takeInitialRoute();
    if (!mounted || route == null || route.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _navigateFromNotification(route);
    });
  }

  void _navigateFromNotification(String route) {
    if (!mounted || !route.startsWith('/')) return;
    final GoRouter router = widget.routerOverride ?? ref.read(appRouterProvider);
    if (route == '/notifications') {
      router.go('/notifications');
    } else {
      unawaited(router.push(route));
    }
  }

  Future<void> _requestNotificationPermissionIfBound() async {
    if (!mounted) return;
    final enabled = await ref
        .read(notificationsPopupEnabledProvider.notifier)
        .ensureLoaded();
    if (!mounted || !enabled) return;
    final auth = ref.read(authSessionProvider);
    if (auth.isDemoMode) return;
    if (!auth.isAuthenticated && !(auth.hepanSession?.isValid ?? false)) return;
    await ref
        .read(localNotificationServiceProvider)
        .ensurePermission(requestIfNeeded: true);
  }

  Future<void> _drainInitialAndroidOAuthUri() async {
    try {
      final raw = await _oauthLinksChannel.invokeMethod<String>('getInitialUri');
      if (raw != null && raw.trim().isNotEmpty) {
        await _processAndroidOAuthCallback(raw.trim());
      }
    } on MissingPluginException {
      // Headless tests / non-Android embedder.
    } catch (_) {
      // Non-fatal startup check.
    }
  }

  Future<dynamic> _handleOAuthChannelCall(MethodCall call) async {
    if (call.method == 'onCallbackUri' && call.arguments is String) {
      await _processAndroidOAuthCallback((call.arguments as String).trim());
    }
  }

  Future<void> _processAndroidOAuthCallback(String rawUri) async {
    final uri = Uri.tryParse(rawUri);
    if (uri == null) return;
    final ok = await ref
        .read(authSessionProvider.notifier)
        .completeOAuthCallbackUri(uri);
    if (!mounted) return;
    if (ok) {
      ref.read(xToastProvider.notifier).show(
            '登录清水河畔成功',
            kind: XToastKind.success,
          );
      final GoRouter router =
          widget.routerOverride ?? ref.read(appRouterProvider);
      router.go('/');
    }
  }

  Future<void> _runSilentUpdateCheck() async {
    if (!mounted || _promptedUpdate) return;
    if (ref.read(authSessionProvider).isDemoMode) return;
    if (ref.read(forceUpdateProvider).isBlocked) return;
    final shouldPrompt = await ref
        .read(appUpdateProvider.notifier)
        .checkForUpdate(silent: true);
    if (!mounted || !shouldPrompt || _promptedUpdate) return;
    if (ref.read(forceUpdateProvider).isBlocked) return;
    final GoRouter router = widget.routerOverride ?? ref.read(appRouterProvider);
    final navContext = router.routerDelegate.navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;
    _promptedUpdate = true;
    await showXUpdateDialog(navContext);
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(xThemeModeProvider);
    final accent = ref.watch(xAccentColorProvider);
    final readingPrefs = ref.watch(readingPreferencesProvider);
    final GoRouter router =
        widget.routerOverride ?? ref.watch(appRouterProvider);

    final flutterThemeMode = switch (mode) {
      XThemeMode.system => ThemeMode.system,
      XThemeMode.light => ThemeMode.light,
      XThemeMode.dim || XThemeMode.lightsOut => ThemeMode.dark,
    };
    final lightTheme = XTheme.build(
      mode == XThemeMode.system ? XThemeMode.light : mode,
      accent: accent,
    );
    final darkTheme = XTheme.build(
      mode == XThemeMode.dim ? XThemeMode.dim : XThemeMode.lightsOut,
      accent: accent,
    );

    return MaterialApp.router(
      title: '清水河畔',
      debugShowCheckedModeBanner: false,
      themeMode: flutterThemeMode,
      theme: lightTheme,
      darkTheme: darkTheme,
      routerConfig: router,
      builder: (context, child) {
        final content = XToastOverlay(
          child: ForceUpdateGate(
            enableLifecycleChecks: widget.enableAutoUpdateCheck,
            child: XNotificationBannerOverlay(
              onNavigate: _navigateFromNotification,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
        if ((readingPrefs.fontScale - 1.0).abs() <= 0.001) {
          return content;
        }
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            textScaler: TextScaler.linear(readingPrefs.fontScale),
          ),
          child: content,
        );
      },
    );
  }
}
