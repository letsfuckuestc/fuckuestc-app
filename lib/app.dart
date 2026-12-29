import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/core.dart';
import 'features/auth/login_screen.dart';
import 'features/bookmarks/bookmarks_screen.dart';
import 'features/explore/explore_screen.dart';
import 'features/feed/feed_screen.dart';
import 'features/forums/forums_screen.dart';
import 'features/hepan_connect/hepan_connect_screen.dart';
import 'features/profile/author_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/thread/thread_screen.dart';
import 'shared/state/app_state.dart';
import 'shared/widgets/x_adaptive_shell.dart';
import 'shared/widgets/x_toast.dart';
import 'shared/widgets/x_update_dialog.dart';

const List<String> _kShellBranchRoutes = <String>[
  '/',
  '/explore',
  '/forums',
  '/bookmarks',
  '/profile',
  '/settings',
];

/// Builds the application's [GoRouter] with X stateful shell routes and
/// direct deep-link routes (`/thread/:tid`, `/author/:uid`, `/login`,
/// `/hepan-connect`, `/settings`).
GoRouter buildAppRouter({String initialLocation = '/'}) {
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root_nav');

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: initialLocation,
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return XAdaptiveShell(
            selectedBranchIndex: navigationShell.currentIndex,
            onSelectBranch: (index) {
              navigationShell.goBranch(
                index,
                initialLocation: index == navigationShell.currentIndex,
              );
            },
            body: navigationShell,
          );
        },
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
                  initialTab: state.uri.queryParameters['tab'] ?? 'bookmarks',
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
        ],
      ),

      // Conversation Thread route: preserves Desktop 3-column shell while giving
      // Mobile full height for the borderless sticky bottom reply bar.
      GoRoute(
        path: '/thread/:tid',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final tid = int.tryParse(state.pathParameters['tid'] ?? '') ?? 0;
          final page =
              int.tryParse(state.uri.queryParameters['page'] ?? '') ?? 1;
          final floor = int.tryParse(state.uri.queryParameters['floor'] ?? '');
          final pid = state.uri.queryParameters['pid'];
          return XAdaptiveShell(
            selectedBranchIndex: 0,
            isDetailRoute: true,
            onSelectBranch: (idx) => context.go(_kShellBranchRoutes[idx]),
            body: ThreadScreen(
              threadId: tid,
              initialPage: page,
              targetFloor: floor,
              highlightPid: pid,
            ),
          );
        },
      ),

      // Public Author Profile route
      GoRoute(
        path: '/author/:uid',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) {
          final uid = int.tryParse(state.pathParameters['uid'] ?? '') ?? 0;
          return XAdaptiveShell(
            selectedBranchIndex: 4,
            isDetailRoute: true,
            onSelectBranch: (idx) => context.go(_kShellBranchRoutes[idx]),
            body: AuthorScreen(uid: uid),
          );
        },
      ),

      // Direct Hepan Connect route
      GoRoute(
        path: '/hepan-connect',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => XAdaptiveShell(
          selectedBranchIndex: 5,
          isDetailRoute: true,
          onSelectBranch: (idx) => context.go(_kShellBranchRoutes[idx]),
          body: const HepanConnectScreen(),
        ),
      ),

      // Clean standalone X-styled OAuth Login gate
      GoRoute(
        path: '/login',
        parentNavigatorKey: rootNavigatorKey,
        builder: (context, state) => const LoginScreen(),
      ),
    ],
  );
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = buildAppRouter();
  ref.onDispose(router.dispose);
  return router;
});

/// Root FuckUESTC application wired with live X 3-mode theme + 6 accents,
/// [GoRouter], silent startup update check, and interruptible [XToastOverlay].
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
  Timer? _startupUpdateTimer;
  bool _promptedUpdate = false;

  @override
  void initState() {
    super.initState();
    if (widget.enableAutoUpdateCheck) {
      _startupUpdateTimer = Timer(
        const Duration(milliseconds: 1800),
        _runSilentUpdateCheck,
      );
    }
  }

  @override
  void dispose() {
    _startupUpdateTimer?.cancel();
    super.dispose();
  }

  Future<void> _runSilentUpdateCheck() async {
    if (!mounted || _promptedUpdate) return;
    if (ref.read(authSessionProvider).isDemoMode) return;
    final shouldPrompt = await ref
        .read(appUpdateProvider.notifier)
        .checkForUpdate(silent: true);
    if (!mounted || !shouldPrompt || _promptedUpdate) return;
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
    final router = widget.routerOverride ?? ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'FuckUESTC',
      debugShowCheckedModeBanner: false,
      theme: XTheme.build(mode, accent: accent),
      routerConfig: router,
      builder: (context, child) {
        return XToastOverlay(
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
