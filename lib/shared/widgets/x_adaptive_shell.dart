import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../state/app_state.dart';
import '../state/keyboard_signals.dart';
import '../state/notifications_keepalive_providers.dart';
import 'adaptive_shell/desktop_nav_rail.dart';
import 'adaptive_shell/desktop_right_sidebar.dart';
import 'adaptive_shell/mobile_chrome.dart';
import 'adaptive_shell/quick_jump_dialog.dart';
import 'adaptive_shell/shell_nav_config.dart';
import 'x_toast.dart';

export 'adaptive_shell/quick_jump_dialog.dart' show showQuickJumpDialog;
export 'adaptive_shell/shell_nav_config.dart'
    show
        XShellScope,
        kDesktopLeftNavBreakpoint,
        kDesktopShellBreakpoint,
        kMobileBottomBarHeight,
        kMobileFeedTopBarHeight,
        kTabletShellBreakpoint;

/// Authentic X (Twitter) 3-breakpoint adaptive shell:
/// - Desktop `>=1280px`: `275px` left nav + `600px` main column (`1px` vertical dividers)
///   + `378px` sticky right Explore/Quick-Jump + 今日热榜 + 河畔直连快捷状态卡
/// - Tablet `720–959px`: `76px` icon-only left rail + `600px` centered main column
/// - Mobile `<720px`: bottom 5-tab bar (`>=48dp` targets, filled active / outlined
///   inactive icons, center quick-jump slot) + left slide-in X Drawer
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

  /// When `true` (e.g. `/thread/:tid`), mobile hides bottom bar so the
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
    unawaited(
      _chromeSettleController.animateTo(
        target,
        duration: const Duration(milliseconds: 160),
        curve: kEaseOut,
      ),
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
      unawaited(SystemNavigator.pop());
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
    unawaited(showQuickJumpDialog(context));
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
                    child: DesktopLeftNav(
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
                      child: DesktopRightSidebar(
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
                child: TabletIconRail(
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
          drawer: const MobileXDrawer(),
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
                    child: MobileBottomTabBar(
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
