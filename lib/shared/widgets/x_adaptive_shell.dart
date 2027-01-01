import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../state/app_state.dart';
import '../state/keyboard_signals.dart';
import '../state/notifications_keepalive_providers.dart';
import '../utils/time_format.dart';
import 'x_account_switcher_sheet.dart';
import 'x_avatar.dart';
import 'x_brand_icon.dart';
import 'x_display_dialog.dart';
import 'x_pressable.dart';
import 'x_toast.dart';

/// Responsive breakpoint thresholds (aligned with official X desktop proportions):
/// - Desktop 3-column (`>=1240px`): `275px` left nav + `600px` main + `28px` gap + `350px` right sidebar (`maxWidth: 1255`)
/// - Desktop 2-column (`960–1239px`): `275px` left nav + `600px` main (`maxWidth: 877`)
/// - Tablet (`720–959px`): `76px` icon rail with tooltips + `600px` main
/// - Mobile (`<720px`): icon-only 5-slot bottom bar (center Quick-Jump) + slide-in X Drawer (no floating FAB)
const double kDesktopShellBreakpoint = 1240.0;
const double kDesktopLeftNavBreakpoint = 960.0;
const double kTabletShellBreakpoint = 720.0;

/// Fixed logical heights of the mobile feed Top AppBar+TabBar (`48 + 48`) and
/// mobile Bottom Navigation Bar (`50`, excluding OS bottom safe-area inset).
/// Both animate via pure GPU `Transform.translate` overlays (ZERO layout shift).
const double kMobileFeedTopBarHeight = 96.0;
const double kMobileBottomBarHeight = 50.0;

class _NavDestination {
  const _NavDestination({
    required this.label,
    required this.path,
    required this.icon,
    required this.activeIcon,
    required this.branchIndex,
  });

  final String label;
  final String path;
  final IconData icon;
  final IconData activeIcon;
  final int branchIndex;
}

const Color _kXNotificationBlue = Color(0xFF1D9BF0);

const List<_NavDestination> _kAllDestinations = <_NavDestination>[
  _NavDestination(
    label: '首页',
    path: '/',
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
    branchIndex: 0,
  ),
  _NavDestination(
    label: '探索',
    path: '/explore',
    icon: Icons.search_rounded,
    activeIcon: Icons.saved_search_rounded,
    branchIndex: 1,
  ),
  _NavDestination(
    label: '通知',
    path: '/notifications',
    icon: Icons.notifications_none_rounded,
    activeIcon: Icons.notifications_rounded,
    branchIndex: 6,
  ),
  _NavDestination(
    label: '版面',
    path: '/forums',
    icon: Icons.grid_view_outlined,
    activeIcon: Icons.grid_view_rounded,
    branchIndex: 2,
  ),
  _NavDestination(
    label: '收藏',
    path: '/bookmarks',
    icon: Icons.bookmark_border_rounded,
    activeIcon: Icons.bookmark_rounded,
    branchIndex: 3,
  ),
  _NavDestination(
    label: '个人主页',
    path: '/profile',
    icon: Icons.person_outline_rounded,
    activeIcon: Icons.person_rounded,
    branchIndex: 4,
  ),
  _NavDestination(
    label: '设置',
    path: '/settings',
    icon: Icons.settings_outlined,
    activeIcon: Icons.settings_rounded,
    branchIndex: 5,
  ),
];

const List<_NavDestination> _kMobileBottomDestinations = <_NavDestination>[
  _NavDestination(
    label: '首页',
    path: '/',
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
    branchIndex: 0,
  ),
  _NavDestination(
    label: '探索',
    path: '/explore',
    icon: Icons.search_rounded,
    activeIcon: Icons.saved_search_rounded,
    branchIndex: 1,
  ),
  _NavDestination(
    label: '直达',
    path: '__quick_jump__',
    icon: Icons.bolt_rounded,
    activeIcon: Icons.bolt_rounded,
    branchIndex: -1,
  ),
  _NavDestination(
    label: '通知',
    path: '/notifications',
    icon: Icons.notifications_none_rounded,
    activeIcon: Icons.notifications_rounded,
    branchIndex: 6,
  ),
  _NavDestination(
    label: '我的',
    path: '/profile',
    icon: Icons.person_outline_rounded,
    activeIcon: Icons.person_rounded,
    branchIndex: 4,
  ),
];

/// Inherited hook letting child screens open the mobile X Drawer cleanly.
class XShellScope extends InheritedWidget {
  const XShellScope({
    super.key,
    required this.openDrawer,
    required super.child,
  });

  final VoidCallback openDrawer;

  static void openDrawerOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<XShellScope>();
    scope?.openDrawer();
  }

  @override
  bool updateShouldNotify(XShellScope oldWidget) => false;
}

/// Authentic X (Twitter) 3-breakpoint adaptive shell:
/// - Desktop `>=1280px`: `260px` left nav + `600px` main column (`1px` vertical dividers)
///   + `350px` sticky right Explore/Quick-Jump + 今日热榜 + 河畔直连快捷状态卡
/// - Tablet `720–1279px`: `72px` icon-only left rail + `600px` centered main column
/// - Mobile `<720px`: bottom 5-tab bar (`>=48dp` targets, filled active / outlined
///   inactive icons) + left slide-in X Drawer + blue FAB
/// - Desktop keyboard shortcuts (`J`/`K`, `/`, `Esc`) execute with 0ms instant
///   transition (ZERO animation per Emil Kowalski `/animate` frequency gate).
class XAdaptiveShell extends ConsumerStatefulWidget {
  const XAdaptiveShell({
    super.key,
    required this.body,
    required this.selectedBranchIndex,
    required this.onSelectBranch,
    this.isDetailRoute = false,
  });

  final Widget body;
  final int selectedBranchIndex;
  final ValueChanged<int> onSelectBranch;

  /// When `true` (e.g. `/thread/:tid`), mobile hides bottom bar & FAB so the
  /// borderless sticky reply bar owns the bottom edge.
  final bool isDetailRoute;

  @override
  ConsumerState<XAdaptiveShell> createState() => _XAdaptiveShellState();
}

class _XAdaptiveShellState extends ConsumerState<XAdaptiveShell>
    with SingleTickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusNode _rightSearchFocusNode = FocusNode();
  final TextEditingController _rightSearchController = TextEditingController();
  late final AnimationController _chromeSettleController;
  final List<int> _branchHistory = <int>[0];
  bool _poppingBranchHistory = false;
  bool _backExitArmed = false;
  Timer? _backExitTimer;
  bool _detailPopGuardActive = false;
  Timer? _detailPopGuardTimer;
  bool? _activeScrollFromHiddenOffstage;
  int _navSeq = 0;
  int _actionSeq = 0;

  @override
  void initState() {
    super.initState();
    _chromeSettleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    )..addListener(_onChromeSettleTick);
    if (!widget.isDetailRoute && widget.selectedBranchIndex != 0) {
      _branchHistory.add(widget.selectedBranchIndex);
    }
    HardwareKeyboard.instance.addHandler(_handleHardwareKey);
  }

  void _onChromeSettleTick() {
    if (!mounted) return;
    ref.read(mobileChromeCollapseProvider).value =
        _chromeSettleController.value.clamp(0.0, 1.0);
  }

  void _stopChromeSettle() {
    if (_chromeSettleController.isAnimating) {
      _chromeSettleController.stop();
    }
  }

  void _resetMobileChrome() {
    _stopChromeSettle();
    final collapse = ref.read(mobileChromeCollapseProvider);
    if (collapse.value != 0.0) {
      collapse.value = 0.0;
    }
  }

  void _settleMobileChrome(ScrollMetrics metrics) {
    final collapse = ref.read(mobileChromeCollapseProvider);
    final current = collapse.value;
    if (current <= 0.001 || current >= 0.999) return;
    final double target =
        (metrics.pixels <= kMobileFeedTopBarHeight * 0.6 ||
                metrics.maxScrollExtent < 180.0)
            ? 0.0
            : (current >= 0.45 ? 1.0 : 0.0);
    if (kReducedMotionGate(context)) {
      _stopChromeSettle();
      collapse.value = target;
      return;
    }
    _chromeSettleController.value = current;
    _chromeSettleController.animateTo(
      target,
      duration: const Duration(milliseconds: 160),
      curve: kEaseOut,
    );
  }

  void _clearBackExitArm() {
    _backExitArmed = false;
    _backExitTimer?.cancel();
    _backExitTimer = null;
  }

  void _armDetailPopGuard() {
    _detailPopGuardActive = true;
    _detailPopGuardTimer?.cancel();
    _detailPopGuardTimer = Timer(const Duration(milliseconds: 750), () {
      _detailPopGuardActive = false;
      _detailPopGuardTimer = null;
    });
  }

  void _handleBranchSelection(int branchIdx) {
    _clearBackExitArm();
    _resetMobileChrome();
    if (branchIdx == 0 &&
        widget.selectedBranchIndex == 0 &&
        !widget.isDetailRoute) {
      ref.read(homeScrollToTopSignalProvider.notifier).state++;
      return;
    }
    widget.onSelectBranch(branchIdx);
  }

  void _handleMobileSystemBack() {
    // 1. Close open mobile Drawer before navigating or exiting.
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      _clearBackExitArm();
      _scaffoldKey.currentState!.closeDrawer();
      return;
    }

    // 1b. Never exit the app while a detail route (e.g. /thread/:tid) is still
    //     active — pop cleanly off the shell navigator or fall back to Home.
    if (widget.isDetailRoute) {
      _armDetailPopGuard();
      _clearBackExitArm();
      _resetMobileChrome();
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/');
      }
      return;
    }

    // 1c. Absorb duplicate bounce-back system events arriving right after
    //     popping a detail route (Android rapid edge-swipe / transition race).
    if (_detailPopGuardActive) {
      return;
    }

    // 2. Allow the active branch's nested sub-view (e.g. Forums single board
    //    or Explore search results) to step back to its own landing root.
    final handlers = ref.read(mobileBranchBackHandlersProvider);
    final activeHandler = handlers[widget.selectedBranchIndex];
    if (activeHandler != null && activeHandler()) {
      _clearBackExitArm();
      _resetMobileChrome();
      return;
    }

    // 3. On any non-Home branch, walk back through branch history (falling
    //    back to Home) instead of exiting the app abruptly.
    if (widget.selectedBranchIndex != 0) {
      while (_branchHistory.isNotEmpty &&
          _branchHistory.last == widget.selectedBranchIndex) {
        _branchHistory.removeLast();
      }
      final prevBranch =
          _branchHistory.isNotEmpty ? _branchHistory.last : 0;
      _poppingBranchHistory = true;
      _clearBackExitArm();
      _resetMobileChrome();
      widget.onSelectBranch(prevBranch);
      return;
    }

    // 4. On Home's secondary feed tabs (关注 / 最新 / 精华), return to 为你推荐.
    if (ref.read(homeFeedTabIndexProvider) != 0) {
      _clearBackExitArm();
      _resetMobileChrome();
      ref.read(homeSelectFirstTabSignalProvider.notifier).state++;
      return;
    }

    // 5. On Home -> 为你推荐: require a confirming second swipe within 2 seconds
    //    before exiting the app so accidental edge swipes never kill sessions.
    if (_backExitArmed) {
      _clearBackExitArm();
      SystemNavigator.pop();
      return;
    }
    _backExitArmed = true;
    _backExitTimer?.cancel();
    _backExitTimer = Timer(const Duration(seconds: 2), () {
      _backExitArmed = false;
      _backExitTimer = null;
    });
    ref.read(xToastProvider.notifier).show('再滑一次退出清水河畔');
  }

  @override
  void didUpdateWidget(covariant XAdaptiveShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isDetailRoute && !widget.isDetailRoute) {
      _armDetailPopGuard();
      _clearBackExitArm();
    }
    if (oldWidget.selectedBranchIndex != widget.selectedBranchIndex ||
        oldWidget.isDetailRoute != widget.isDetailRoute) {
      _resetMobileChrome();
      if (!widget.isDetailRoute &&
          oldWidget.selectedBranchIndex != widget.selectedBranchIndex) {
        if (_poppingBranchHistory) {
          _poppingBranchHistory = false;
        } else if (widget.selectedBranchIndex == 0) {
          _branchHistory
            ..clear()
            ..add(0);
        } else {
          _branchHistory.remove(widget.selectedBranchIndex);
          _branchHistory.add(widget.selectedBranchIndex);
          if (_branchHistory.length > 12) {
            _branchHistory.removeAt(0);
          }
        }
      }
    }
  }

  bool _isFromHiddenOffstage(ScrollNotification notification) {
    final ctx = notification.context;
    if (ctx == null) return false;
    var hidden = false;
    ctx.visitAncestorElements((element) {
      final w = element.widget;
      if (w is Offstage && w.offstage) {
        hidden = true;
        return false;
      }
      if (element == context) return false;
      return true;
    });
    return hidden;
  }

  bool _handleMobileScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;

    final metrics = notification.metrics;
    final collapse = ref.read(mobileChromeCollapseProvider);

    if (notification is ScrollStartNotification) {
      // Check hidden-offstage ONCE per drag gesture instead of walking the
      // entire Flutter Element tree 60–120 times per second on every pixel.
      _activeScrollFromHiddenOffstage = _isFromHiddenOffstage(notification);
      if (_activeScrollFromHiddenOffstage == true) return false;
      // Interrupt any release settle immediately the instant a new gesture begins.
      _stopChromeSettle();
      return false;
    }

    if (_activeScrollFromHiddenOffstage ?? _isFromHiddenOffstage(notification)) {
      if (notification is ScrollEndNotification) {
        _activeScrollFromHiddenOffstage = null;
      }
      return false;
    }

    if (notification is OverscrollNotification) {
      if (notification.overscroll < -8.0 && metrics.pixels <= 0.0) {
        _resetMobileChrome();
      }
      return false;
    }

    if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0.0;
      if (delta == 0.0) return false;

      if (metrics.pixels <= 0.0) {
        _resetMobileChrome();
        return false;
      }

      // Ignore edge rubber-band overscroll so bouncing at the bottom or pulling
      // to refresh at the top never flickers the overlaid bars.
      if (metrics.outOfRange) {
        return false;
      }

      if (metrics.maxScrollExtent < 180.0) {
        _resetMobileChrome();
        return false;
      }

      // Direct 1:1 finger tracking across `kMobileFeedTopBarHeight` (96px):
      // no easing, no duration, zero layout shift.
      _stopChromeSettle();
      final next =
          (collapse.value + delta / kMobileFeedTopBarHeight).clamp(0.0, 1.0);
      if (next != collapse.value) {
        collapse.value = next;
      }
      return false;
    }

    if (notification is ScrollEndNotification) {
      _activeScrollFromHiddenOffstage = null;
      _settleMobileChrome(metrics);
    }
    return false;
  }

  @override
  void dispose() {
    _backExitTimer?.cancel();
    _detailPopGuardTimer?.cancel();
    _chromeSettleController
      ..removeListener(_onChromeSettleTick)
      ..dispose();
    HardwareKeyboard.instance.removeHandler(_handleHardwareKey);
    _rightSearchFocusNode.dispose();
    _rightSearchController.dispose();
    super.dispose();
  }

  bool _isTypingInEditable() {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _hasPrimaryModifier() {
    final hw = HardwareKeyboard.instance;
    return hw.isControlPressed || hw.isMetaPressed || hw.isAltPressed;
  }

  void _handleKeyboardNav(int delta) {
    if (_isTypingInEditable()) return;
    // Instant 0ms signal — NO animation!
    ref.read(keyboardNavSignalProvider.notifier).state = KeyboardNavSignal(
      delta: delta,
      seq: ++_navSeq,
    );
  }

  void _handleDesktopAction(DesktopActionKind kind) {
    if (_isTypingInEditable()) return;
    ref.read(desktopActionSignalProvider.notifier).state =
        DesktopActionSignal(kind, ++_actionSeq);
  }

  void _handleFocusSearch() {
    if (_isTypingInEditable()) return;
    final width = MediaQuery.sizeOf(context).width;
    if (width >= kDesktopShellBreakpoint &&
        _rightSearchFocusNode.canRequestFocus) {
      _rightSearchFocusNode.requestFocus();
      return;
    }
    widget.onSelectBranch(1);
    ref.read(focusSearchSignalProvider.notifier).state++;
  }

  bool _handleEscape() {
    if (_isTypingInEditable()) {
      FocusManager.instance.primaryFocus?.unfocus();
      return true;
    }
    if (_scaffoldKey.currentState?.isDrawerOpen == true) {
      Navigator.of(context).pop();
      return true;
    }
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return true;
    }
    return false;
  }

  bool _handleHardwareKey(KeyEvent event) {
    if (!mounted) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return false;
    }
    final key = event.logicalKey;

    // Do not hijack shortcuts while a modal dialog/sheet is covering us.
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      return false;
    }

    if (key == LogicalKeyboardKey.escape && event is KeyDownEvent) {
      return _handleEscape();
    }

    // Never hijack typing inside any EditableText or modified shortcuts.
    if (_isTypingInEditable() || _hasPrimaryModifier()) {
      return false;
    }

    if (key == LogicalKeyboardKey.slash && event is KeyDownEvent) {
      _handleFocusSearch();
      return true;
    }

    // Feed-specific shortcuts (J/K/R/L/B/Enter) only apply when the Home feed
    // branch is visibly active (never while offstage behind Explore/Settings/Thread).
    if (widget.isDetailRoute || widget.selectedBranchIndex != 0) {
      return false;
    }

    if (key == LogicalKeyboardKey.keyJ) {
      _handleKeyboardNav(1);
      return true;
    }
    if (key == LogicalKeyboardKey.keyK) {
      _handleKeyboardNav(-1);
      return true;
    }
    if (event is KeyRepeatEvent) {
      return false;
    }
    if (key == LogicalKeyboardKey.keyR) {
      _handleDesktopAction(DesktopActionKind.refresh);
      return true;
    }
    if (key == LogicalKeyboardKey.keyL) {
      _handleDesktopAction(DesktopActionKind.toggleLike);
      return true;
    }
    if (key == LogicalKeyboardKey.keyB) {
      _handleDesktopAction(DesktopActionKind.toggleBookmark);
      return true;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      // Only handle Enter when no specific interactive button holds focus.
      final primary = FocusManager.instance.primaryFocus;
      final isButtonFocused = primary?.context != null &&
          (primary!.context!
                      .findAncestorWidgetOfExactType<ButtonStyleButton>() !=
                  null ||
              primary.context!.findAncestorWidgetOfExactType<InkResponse>() !=
                  null);
      if (isButtonFocused) {
        return false;
      }
      _handleDesktopAction(DesktopActionKind.openSelected);
      return true;
    }
    return false;
  }

  void _openQuickJumpSheet() {
    showQuickJumpDialog(context);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final palette = context.xPalette;
    // Keep background unread-poller & multi-account local IPv4 keepalive pool
    // alive via `ref.listen` (ZERO root-shell rebuilds on ticks or polls!).
    ref.listen<int>(unreadNotificationCountProvider, (_, __) {});
    ref.listen<Map<int, LocalKeepaliveState>>(
      localKeepalivePoolProvider,
      (_, __) {},
    );

    final isDesktopThreeCol = width >= kDesktopShellBreakpoint;
    final isDesktopTwoCol =
        width >= kDesktopLeftNavBreakpoint && width < kDesktopShellBreakpoint;
    final isTablet =
        width >= kTabletShellBreakpoint && width < kDesktopLeftNavBreakpoint;

    Widget content;
    if (isDesktopThreeCol || isDesktopTwoCol) {
      content = Scaffold(
        key: _scaffoldKey,
        backgroundColor: palette.surface,
        body: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isDesktopThreeCol ? 1255 : 877,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                RepaintBoundary(
                  child: SizedBox(
                    width: 275,
                    child: _DesktopLeftNav(
                      selectedIndex: widget.selectedBranchIndex,
                      onSelect: _handleBranchSelection,
                      onQuickJump: _openQuickJumpSheet,
                    ),
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: palette.divider,
                ),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: widget.body,
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: palette.divider,
                ),
                if (isDesktopThreeCol)
                  RepaintBoundary(
                    child: SizedBox(
                      width: 378,
                      child: _DesktopRightSidebar(
                        searchController: _rightSearchController,
                        searchFocusNode: _rightSearchFocusNode,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    } else if (isTablet) {
      content = PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _handleMobileSystemBack();
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: palette.surface,
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                width: 76,
                child: _TabletIconRail(
                  selectedIndex: widget.selectedBranchIndex,
                  onSelect: _handleBranchSelection,
                  onQuickJump: _openQuickJumpSheet,
                ),
              ),
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: palette.divider,
              ),
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border(
                          left: BorderSide(color: palette.divider),
                          right: BorderSide(color: palette.divider),
                        ),
                      ),
                      child: widget.body,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      final chromeCollapse = ref.watch(mobileChromeCollapseProvider);
      final mq = MediaQuery.of(context);
      final showBottomBar =
          !widget.isDetailRoute && mq.viewInsets.bottom == 0.0;
      final bottomBarTotalHeight = kMobileBottomBarHeight + mq.padding.bottom;

      // Always keep canPop=false on the root ShellRoute so a rapid double edge
      // swipe while leaving /thread/:tid can NEVER pop the root shell and kill
      // the app. Child detail pages on shellNavigatorKey still pop normally
      // via GoRouterDelegate.popRoute() before this PopScope is ever consulted.
      content = PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _handleMobileSystemBack();
        },
        child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: palette.surface,
          drawer: const _MobileXDrawer(),
          // Disable left-edge drag-to-open so Android/iOS edge-back exit swipes
          // never accidentally pull out the left navigation drawer (users open
          // the drawer cleanly via tapping the top-left avatar).
          drawerEnableOpenDragGesture: false,
          body: Stack(
            children: <Widget>[
              Positioned.fill(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleMobileScroll,
                  child: showBottomBar
                      ? MediaQuery(
                          data: mq.copyWith(
                            padding: mq.padding.copyWith(
                              bottom: bottomBarTotalHeight,
                            ),
                          ),
                          child: widget.body,
                        )
                      : widget.body,
                ),
              ),
              if (showBottomBar)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: ValueListenableBuilder<double>(
                    valueListenable: chromeCollapse,
                    builder: (context, collapse, child) {
                      return IgnorePointer(
                        ignoring: collapse > 0.9,
                        child: Transform.translate(
                          key: const Key('mobile_bottom_bar_collapse'),
                          offset: Offset(0, collapse * bottomBarTotalHeight),
                          child: Opacity(
                            opacity: (1.0 - collapse * 0.25).clamp(0.0, 1.0),
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: _MobileBottomTabBar(
                      selectedIndex: widget.selectedBranchIndex,
                      onSelect: _handleBranchSelection,
                      onQuickJump: _openQuickJumpSheet,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return XShellScope(
      openDrawer: () => _scaffoldKey.currentState?.openDrawer(),
      child: content,
    );
  }
}

class _XBrandMark extends StatelessWidget {
  const _XBrandMark({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const XBrandIcon(size: 36),
        if (!compact) ...<Widget>[
          const SizedBox(width: 12),
          Text(
            '清水河畔',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: palette.inkPrimary,
            ),
          ),
        ],
      ],
    );
  }
}

Color _hepanDotColor(
  XPalette palette,
  AuthSessionState session,
) {
  if (session.hepanHealth == HepanHealthStatus.connectedMatched) {
    return palette.statusConnected;
  }
  if (session.bbsBinding?.savedPasswordEnabled == true ||
      session.hepanHealth == HepanHealthStatus.cloudRelayReady) {
    return palette.statusConnected;
  }
  if (session.hepanHealth == HepanHealthStatus.connectedWarning) {
    return palette.statusWarning;
  }
  return palette.statusError;
}

String _hepanStatusLabel(AuthSessionState session) {
  if (session.hepanHealth == HepanHealthStatus.connectedMatched) {
    return '本机直连 · @${session.hepanSession?.bbsUsername ?? ''}';
  }
  final b = session.bbsBinding;
  if (b != null && b.savedPasswordEnabled) {
    return '云端河畔已就绪 · @${b.bbsUsername}';
  }
  if (session.hepanHealth == HepanHealthStatus.cloudRelayReady && b != null) {
    return '云端已绑定 · @${b.bbsUsername}';
  }
  if (session.hepanHealth == HepanHealthStatus.connectedWarning) {
    if (session.accountMatch?.isMismatch == true) {
      return '河畔账号不一致';
    }
    return '河畔直连（未绑定站内）';
  }
  return '河畔未连接';
}

class _DesktopLeftNav extends ConsumerWidget {
  const _DesktopLeftNav({
    required this.selectedIndex,
    required this.onSelect,
    required this.onQuickJump,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onQuickJump;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final user = session.bootstrap?.user;
    final dotColor = _hepanDotColor(palette, session);
    final isHepanReady =
        session.hepanHealth == HepanHealthStatus.connectedMatched ||
            session.hepanHealth == HepanHealthStatus.cloudRelayReady ||
            session.bbsBinding?.savedPasswordEnabled == true;
    final displayName = user?.username ??
        (session.isDemoMode ? '演示访客' : '登录清水河畔');
    final handleText = session.boundBbsUsername.isNotEmpty
        ? '@${session.boundBbsUsername}'
        : (user != null ? '@${user.username}' : '未连接河畔');

    return SafeArea(
      child: CustomScrollView(
        slivers: <Widget>[
          SliverFillRemaining(
            hasScrollBody: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Brand header aligned on the exact same optical left guide (16px inset)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: XHoverSurface(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => onSelect(0),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        child: _XBrandMark(),
                      ),
                    ),
                  ),
                    const SizedBox(height: 12),

                    // X-proportion navigation capsules (52px height, 26px icon, 19px label)
                    for (final dest in _kAllDestinations) ...<Widget>[
                      _DesktopNavCapsule(
                        destination: dest,
                        selected: selectedIndex == dest.branchIndex,
                        watchNotifBadge: dest.branchIndex == 6,
                        onTap: () => onSelect(dest.branchIndex),
                      ),
                      const SizedBox(height: 4),
                    ],

                    const SizedBox(height: 16),

                    // Primary X monochrome ink pill CTA with `/` shortcut hint
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: SizedBox(
                        height: 48,
                        child: FilledButton(
                          onPressed: onQuickJump,
                          style: FilledButton.styleFrom(
                            backgroundColor: palette.inkPrimary,
                            foregroundColor: palette.surface,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              const Text(
                                '直达 / 快捷搜索',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color:
                                      palette.surface.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '/',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: palette.surface,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const Spacer(),
                    const SizedBox(height: 16),

                    // Bottom Current Account Pill (transparent at rest like X & Web)
                    XHoverSurface(
                      borderRadius: BorderRadius.circular(999),
                      hoverColor: palette.surfaceHover,
                      onTap: () {
                        if (!session.isAuthenticated && !session.isDemoMode) {
                          context.push('/login');
                        } else if (session.hasMultipleHepanAccounts) {
                          showHepanAccountSwitcherSheet(context);
                        } else {
                          onSelect(4);
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Row(
                          children: <Widget>[
                            Stack(
                              clipBehavior: Clip.none,
                              children: <Widget>[
                                XAvatar(
                                  name: user?.username ?? '未登录',
                                  authorId: session.boundBbsUid,
                                  avatarUrl: user?.avatarUrl,
                                  size: 42,
                                ),
                                Positioned(
                                  right: -1,
                                  bottom: -1,
                                  child: Container(
                                    width: 13,
                                    height: 13,
                                    decoration: BoxDecoration(
                                      color: dotColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: palette.surface,
                                        width: 2,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    displayName,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: palette.inkPrimary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: <Widget>[
                                      Flexible(
                                        child: Text(
                                          handleText,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: palette.inkSecondary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (isHepanReady) ...<Widget>[
                                        const SizedBox(width: 6),
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: palette.statusConnected,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              session.hasMultipleHepanAccounts
                                  ? Icons.swap_horiz_rounded
                                  : Icons.more_horiz_rounded,
                              size: 20,
                              color: palette.inkSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
  }
}

class _DesktopNavCapsule extends ConsumerWidget {
  const _DesktopNavCapsule({
    required this.destination,
    required this.selected,
    this.watchNotifBadge = false,
    required this.onTap,
  });

  final _NavDestination destination;
  final bool selected;
  final bool watchNotifBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final badgeCount =
        watchNotifBadge ? ref.watch(unreadNotificationCountProvider) : 0;
    final otherUnread =
        watchNotifBadge ? ref.watch(otherBindingsUnreadCountProvider) : 0;
    // Authentic X (Twitter) left-rail item: zero heavy colored active pill;
    // uses solid filled icon + bold primary ink for the active destination and
    // a clean content-hugging neutral pill strictly on mouse hover.
    return Align(
      alignment: Alignment.centerLeft,
      child: XHoverSurface(
        borderRadius: BorderRadius.circular(999),
        hoverColor: palette.surfaceHover,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 24, 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Icon(
                    selected ? destination.activeIcon : destination.icon,
                    size: 26,
                    color: selected
                        ? palette.inkPrimary
                        : palette.inkPrimary.withValues(alpha: 0.78),
                  ),
                  if (badgeCount > 0)
                    Positioned(
                      right: -7,
                      top: -5,
                      child: Container(
                        key: const Key('desktop_notif_blue_badge'),
                        constraints: const BoxConstraints(
                          minWidth: 18,
                          minHeight: 18,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 4.5),
                        decoration: BoxDecoration(
                          color: _kXNotificationBlue,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: palette.surface,
                            width: 1.5,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          badgeCount > 99 ? '99+' : '$badgeCount',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            height: 1.0,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ),
                    )
                  else if (otherUnread > 0)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 8.5,
                        height: 8.5,
                        decoration: BoxDecoration(
                          color: _kXNotificationBlue,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.surface,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 18),
              Text(
                destination.label,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w400,
                  color: selected
                      ? palette.inkPrimary
                      : palette.inkPrimary.withValues(alpha: 0.85),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabletIconRail extends ConsumerWidget {
  const _TabletIconRail({
    required this.selectedIndex,
    required this.onSelect,
    required this.onQuickJump,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onQuickJump;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final user = session.bootstrap?.user;
    final dotColor = _hepanDotColor(palette, session);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: <Widget>[
            GestureDetector(
              onTap: () => onSelect(0),
              child: const _XBrandMark(compact: true),
            ),
            const SizedBox(height: 16),
            for (final dest in _kAllDestinations)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Tooltip(
                  message: dest.label,
                  child: XHoverSurface(
                    borderRadius: BorderRadius.circular(999),
                    hoverColor: palette.surfaceHover,
                    onTap: () => onSelect(dest.branchIndex),
                    child: SizedBox(
                      width: 52,
                      height: 52,
                      child: Center(
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            Icon(
                              selectedIndex == dest.branchIndex
                                  ? dest.activeIcon
                                  : dest.icon,
                              size: 26,
                              color: selectedIndex == dest.branchIndex
                                  ? palette.inkPrimary
                                  : palette.inkSecondary,
                            ),
                            if (dest.branchIndex == 6)
                              Positioned(
                                right: -5,
                                top: -4,
                                child: Consumer(
                                  builder: (context, innerRef, _) {
                                    final cnt = innerRef.watch(
                                      unreadNotificationCountProvider,
                                    );
                                    final otherCnt = innerRef.watch(
                                      otherBindingsUnreadCountProvider,
                                    );
                                    if (cnt <= 0 && otherCnt <= 0) {
                                      return const SizedBox.shrink();
                                    }
                                    if (cnt <= 0 && otherCnt > 0) {
                                      return Container(
                                        width: 9,
                                        height: 9,
                                        decoration: BoxDecoration(
                                          color: _kXNotificationBlue
                                              .withValues(alpha: 0.78),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: palette.surface,
                                            width: 1.5,
                                          ),
                                        ),
                                      );
                                    }
                                    return Container(
                                      constraints: const BoxConstraints(
                                        minWidth: 16,
                                        minHeight: 16,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _kXNotificationBlue,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                        border: Border.all(
                                          color: palette.surface,
                                          width: 1.5,
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: Text(
                                        cnt > 99 ? '99+' : '$cnt',
                                        style: const TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          color: Colors.white,
                                          height: 1.0,
                                          fontFeatures: XTheme.tabularFigures,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Tooltip(
              message: '直达 / 快捷搜索 (/)',
              child: FilledButton(
                onPressed: onQuickJump,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.inkPrimary,
                  foregroundColor: palette.surface,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(48, 48),
                  shape: const CircleBorder(),
                ),
                child: const Icon(Icons.bolt_rounded, size: 24),
              ),
            ),
            const Spacer(),
            Tooltip(
              message: _hepanStatusLabel(session),
              child: GestureDetector(
                onTap: () {
                  if (!session.isAuthenticated && !session.isDemoMode) {
                    context.push('/login');
                  } else {
                    onSelect(4);
                  }
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    XAvatar(
                      name: user?.username ?? '未登录',
                      authorId: session.boundBbsUid,
                      avatarUrl: user?.avatarUrl,
                    ),
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.surface,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopRightSidebar extends ConsumerStatefulWidget {
  const _DesktopRightSidebar({
    required this.searchController,
    required this.searchFocusNode,
  });

  final TextEditingController searchController;
  final FocusNode searchFocusNode;

  @override
  ConsumerState<_DesktopRightSidebar> createState() =>
      _DesktopRightSidebarState();
}

class _DesktopRightSidebarState extends ConsumerState<_DesktopRightSidebar> {
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.searchController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final next = widget.searchController.text;
    if (next != _query) {
      setState(() => _query = next);
    }
  }

  void _submit() {
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return;
    final jump = parseThreadJumpTarget(trimmed);
    if (jump != null) {
      context.push(jump.toAppRoute());
      return;
    }
    context.go('/explore?q=${Uri.encodeQueryComponent(trimmed)}');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final hotAsync = ref.watch(hotlistProvider('now'));
    final jumpTarget = parseThreadJumpTarget(_query);
    final dotColor = _hepanDotColor(palette, session);
    final binding = session.bbsBinding;
    final cloudSavedReady = binding?.savedPasswordEnabled == true;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 10, 8, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // X-style Crisp Bordered Search Pill
            TextField(
              controller: widget.searchController,
              focusNode: widget.searchFocusNode,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
              style: TextStyle(fontSize: 14.5, color: palette.inkPrimary),
              decoration: InputDecoration(
                filled: true,
                fillColor: palette.surface,
                hintText: '搜索帖子或粘贴河畔链接 (/)',
                hintStyle: TextStyle(
                  fontSize: 14.5,
                  color: palette.inkSecondary,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: palette.borderStrong),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: palette.borderStrong),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: palette.accent, width: 1.5),
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 19,
                  color: palette.inkSecondary,
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () {
                          widget.searchController.clear();
                        },
                      )
                    : null,
              ),
            ),

            // Instant Jump Tile when URL / tid detected
            if (jumpTarget != null) ...<Widget>[
              const SizedBox(height: 8),
              Material(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => context.push(jumpTarget.toAppRoute()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.bolt_rounded,
                          size: 18,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '直达归档帖 #${jumpTarget.threadId} →',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Card 1: 今日热榜 (pure surface + 1px divider + 20px X title)
            Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Text(
                      '今日热榜',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                  hotAsync.when(
                    data: (items) {
                      if (items.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                          child: Text(
                            '登录后实时查看清水河畔今日热榜',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.inkSecondary,
                            ),
                          ),
                        );
                      }
                      final top = items.take(5).toList(growable: false);
                      return Column(
                        children: <Widget>[
                          for (final item in top)
                            XHoverSurface(
                              onTap: () =>
                                  context.push('/thread/${item.threadId}'),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      item.forumName.isEmpty
                                          ? '热议趋势'
                                          : '${item.forumName} · 趋势',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: palette.inkSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.subject,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: palette.inkPrimary,
                                        height: 1.32,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${item.replyCount} 条回复',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: palette.inkSecondary,
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          InkWell(
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(16),
                            ),
                            onTap: () => context.go('/explore'),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '显示更多',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                    loading: () => const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                    error: (_, __) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                      child: Text(
                        '热榜加载失败，请稍后刷新',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Card 2: 河畔直连状态 (pure surface + X monochrome black pill CTA)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '河畔直连状态',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '外观显示',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => showXDisplayDialog(context),
                        icon: Icon(
                          Icons.palette_outlined,
                          size: 18,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (session.hepanSession == null && cloudSavedReady)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: palette.statusConnected.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '云端河畔已就绪',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: palette.statusConnected,
                          ),
                        ),
                      ),
                    ),
                  Text(
                    session.hepanSession != null
                        ? '本机 IP 直连：@${session.hepanSession!.bbsUsername} · UID ${session.hepanSession!.bbsUid}'
                        : (cloudSavedReady
                            ? '云端河畔已就绪：@${binding!.bbsUsername} · UID ${binding.bbsUid}'
                            : (binding != null
                                ? '已绑定 @${binding.bbsUsername} · UID ${binding.bbsUid}'
                                : '赞 / 踩 / 回复优先由本机 IP 直发原站。')),
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton(
                        onPressed: () => context.push('/hepan-connect'),
                        style: FilledButton.styleFrom(
                          backgroundColor: palette.inkPrimary,
                          foregroundColor: palette.surface,
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Text(
                          session.hepanSession != null
                              ? '管理直连'
                              : (cloudSavedReady
                                  ? '管理绑定'
                                  : (binding != null ? '开启直连' : '连接河畔')),
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => context.push('/tools'),
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                          side: BorderSide(color: palette.divider),
                          foregroundColor: palette.inkPrimary,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: const Text('河畔助手'),
                      ),
                      if (session.hasMultipleHepanAccounts)
                        OutlinedButton(
                          onPressed: () =>
                              showHepanAccountSwitcherSheet(context),
                          style: OutlinedButton.styleFrom(
                            shape: const StadiumBorder(),
                            side: BorderSide(color: palette.divider),
                            foregroundColor: palette.inkPrimary,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            textStyle: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: Text(
                            '切换 (${session.totalDistinctHepanAccounts})',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                children: <Widget>[
                  GestureDetector(
                    onTap: () => context.push('/tools'),
                    child: Text(
                      '河畔助手',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => context.push('/uptime'),
                    child: Text(
                      '服务状态',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => context.push('/changelog'),
                    child: Text(
                      '版本记录',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => showXDisplayDialog(context),
                    child: Text(
                      '外观显示',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  Text(
                    '© 清水河畔',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.inkTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MobileBottomTabBar extends StatelessWidget {
  const _MobileBottomTabBar({
    required this.selectedIndex,
    required this.onSelect,
    required this.onQuickJump,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onQuickJump;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 50,
          child: Row(
            children: <Widget>[
              for (final dest in _kMobileBottomDestinations)
                Expanded(
                  child: dest.branchIndex == -1
                      ? Semantics(
                          button: true,
                          label: '直达帖子 / 快捷搜索',
                          child: Tooltip(
                            message: '直达帖子 / 快捷搜索',
                            child: InkWell(
                              key: const Key('mobile_quick_jump_nav_btn'),
                              onTap: onQuickJump,
                              child: Center(
                                child: Container(
                                  width: 38,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: palette.accentSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    dest.icon,
                                    size: 21,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : Semantics(
                          button: true,
                          selected: selectedIndex == dest.branchIndex,
                          label: dest.label,
                          child: Tooltip(
                            message: dest.label,
                            child: InkWell(
                              key: Key('mobile_nav_${dest.branchIndex}'),
                              onTap: () => onSelect(dest.branchIndex),
                              child: Center(
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: <Widget>[
                                    Icon(
                                      selectedIndex == dest.branchIndex
                                          ? dest.activeIcon
                                          : dest.icon,
                                      size: 25,
                                      color: selectedIndex == dest.branchIndex
                                          ? palette.inkPrimary
                                          : palette.inkSecondary,
                                    ),
                                    if (dest.branchIndex == 6)
                                      Positioned(
                                        right: -6,
                                        top: -4,
                                        child: Consumer(
                                          builder: (context, innerRef, _) {
                                            final cnt = innerRef.watch(
                                              unreadNotificationCountProvider,
                                            );
                                            final otherCnt = innerRef.watch(
                                              otherBindingsUnreadCountProvider,
                                            );
                                            if (cnt <= 0 && otherCnt <= 0) {
                                              return const SizedBox.shrink();
                                            }
                                            if (cnt > 0) {
                                              return Container(
                                                key: const Key(
                                                  'mobile_notif_blue_dot',
                                                ),
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 16,
                                                  minHeight: 16,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: _kXNotificationBlue,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    999,
                                                  ),
                                                  border: Border.all(
                                                    color: palette.surface,
                                                    width: 1.5,
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  cnt > 99 ? '99+' : '$cnt',
                                                  style: const TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: Colors.white,
                                                    height: 1.0,
                                                    fontFeatures:
                                                        XTheme.tabularFigures,
                                                  ),
                                                ),
                                              );
                                            }
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                top: 3,
                                                right: 3,
                                              ),
                                              child: Container(
                                                key: const Key(
                                                  'mobile_notif_blue_dot',
                                                ),
                                                width: 9,
                                                height: 9,
                                                decoration: BoxDecoration(
                                                  color: _kXNotificationBlue,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: palette.surface,
                                                    width: 1.5,
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileXDrawer extends ConsumerWidget {
  const _MobileXDrawer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final boot = session.bootstrap;
    final dotColor = _hepanDotColor(palette, session);

    return Drawer(
      width: 296,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      XAvatar(
                        name: boot?.user.username ?? '访客',
                        authorId: session.boundBbsUid,
                        avatarUrl: boot?.user.avatarUrl,
                        size: 46,
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '外观显示',
                        onPressed: () {
                          Navigator.of(context).pop();
                          showXDisplayDialog(context);
                        },
                        icon: Icon(
                          Icons.dark_mode_outlined,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    boot?.user.username ??
                        (session.isDemoMode ? '演示访客' : '未登录'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _hepanStatusLabel(session),
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.inkSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (session.hasMultipleHepanAccounts)
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () {
                            final navCtx = Navigator.of(context).context;
                            Navigator.of(context).pop();
                            showHepanAccountSwitcherSheet(navCtx);
                          },
                          child: const Text('切号'),
                        ),
                    ],
                  ),
                  if (boot != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      children: <Widget>[
                        _DrawerStat(
                          value: boot.followingCount,
                          label: '关注',
                        ),
                        _DrawerStat(
                          value: boot.bookmarkCount,
                          label: '收藏',
                        ),
                        _DrawerStat(
                          value: boot.likedCount,
                          label: '赞过',
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Divider(color: palette.divider, height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: <Widget>[
                  ListTile(
                    leading: Icon(
                      Icons.person_outline_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('个人主页'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/profile');
                    },
                  ),
                  Consumer(
                    builder: (context, innerRef, _) {
                      final unread =
                          innerRef.watch(unreadNotificationCountProvider);
                      return ListTile(
                        leading: Icon(
                          Icons.notifications_none_rounded,
                          color: palette.inkPrimary,
                        ),
                        title: const Text('消息通知'),
                        trailing: unread > 0
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: _kXNotificationBlue,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  unread > 99 ? '99+' : '$unread',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              )
                            : null,
                        onTap: () {
                          Navigator.of(context).pop();
                          context.go('/notifications');
                        },
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.bookmark_border_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('我的收藏'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/bookmarks');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.grid_view_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('版面目录'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/forums');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.cable_rounded,
                      color: dotColor,
                    ),
                    title: const Text('河畔直连管理'),
                    subtitle: Text(
                      _hepanStatusLabel(session),
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/hepan-connect');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.history_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('阅读历史'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/bookmarks?tab=history');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.palette_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('外观显示（三态主题）'),
                    onTap: () {
                      Navigator.of(context).pop();
                      showXDisplayDialog(context);
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.bolt_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('河畔助手'),
                    subtitle: Text(
                      '在线时长挂机与大红楼自动水水',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/tools');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.monitor_heart_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('服务状态'),
                    subtitle: Text(
                      '爬虫、AI 打标与核心服务实时状态',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/uptime');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.settings_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('设置与双通道代理'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/settings');
                    },
                  ),
                ],
              ),
            ),
            Divider(color: palette.divider, height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: session.isAuthenticated
                  ? OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await ref
                            .read(authSessionProvider.notifier)
                            .signOutFuckuestc();
                        if (context.mounted) context.go('/login');
                      },
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: const Text('退出账号'),
                    )
                  : FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        context.push('/login');
                      },
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('登录清水河畔'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerStat extends StatelessWidget {
  const _DrawerStat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 13.5,
          color: palette.inkSecondary,
          fontFeatures: XTheme.tabularFigures,
        ),
        children: <InlineSpan>[
          TextSpan(
            text: formatCompactCount(value).isEmpty
                ? '0'
                : formatCompactCount(value),
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: palette.inkPrimary,
            ),
          ),
          TextSpan(text: ' $label'),
        ],
      ),
    );
  }
}

/// Quick Jump / Search modal opened by desktop CTA button or mobile blue FAB.
Future<void> showQuickJumpDialog(BuildContext context) {
  final reduced = kReducedMotionGate(context);
  final controller = TextEditingController();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '直达帖子',
    barrierColor: context.xPalette.scrim,
    transitionDuration: reduced ? Duration.zero : kStandardDuration,
    pageBuilder: (ctx, _, __) {
      return StatefulBuilder(
        builder: (ctx, setModalState) {
          final palette = ctx.xPalette;
          final target = parseThreadJumpTarget(controller.text);
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Material(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Text(
                              '直达归档帖 / 检索',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: palette.inkPrimary,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: controller,
                          autofocus: true,
                          onChanged: (_) => setModalState(() {}),
                          onSubmitted: (raw) {
                            final t = parseThreadJumpTarget(raw);
                            Navigator.of(ctx).pop();
                            if (t != null) {
                              context.push(t.toAppRoute());
                            } else if (raw.trim().isNotEmpty) {
                              context.go(
                                '/explore?q=${Uri.encodeQueryComponent(raw.trim())}',
                              );
                            }
                          },
                          decoration: const InputDecoration(
                            hintText: '粘贴河畔链接、tid=2513226 或关键词…',
                            prefixIcon: Icon(Icons.search_rounded),
                          ),
                        ),
                        if (target != null) ...<Widget>[
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              context.push(target.toAppRoute());
                            },
                            icon: const Icon(Icons.bolt_rounded, size: 18),
                            label: Text('直达归档帖 #${target.threadId} →'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
    transitionBuilder: (ctx, animation, _, child) {
      if (reduced) return child;
      final curved = CurvedAnimation(parent: animation, curve: kEaseOut);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: kModalEntryScale, end: 1.0)
              .animate(curved),
          child: child,
        ),
      );
    },
  ).whenComplete(controller.dispose);
}
