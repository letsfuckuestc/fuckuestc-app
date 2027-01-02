import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../state/app_state.dart';
import '../x_brand_icon.dart';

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

const Color kXNotificationBlue = Color(0xFF1D9BF0);

class ShellNavDestination {
  const ShellNavDestination({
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

const List<ShellNavDestination> kAllShellDestinations = <ShellNavDestination>[
  ShellNavDestination(
    label: '首页',
    path: '/',
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
    branchIndex: 0,
  ),
  ShellNavDestination(
    label: '探索',
    path: '/explore',
    icon: Icons.search_rounded,
    activeIcon: Icons.saved_search_rounded,
    branchIndex: 1,
  ),
  ShellNavDestination(
    label: '通知',
    path: '/notifications',
    icon: Icons.notifications_none_rounded,
    activeIcon: Icons.notifications_rounded,
    branchIndex: 6,
  ),
  ShellNavDestination(
    label: '版面',
    path: '/forums',
    icon: Icons.grid_view_outlined,
    activeIcon: Icons.grid_view_rounded,
    branchIndex: 2,
  ),
  ShellNavDestination(
    label: '收藏',
    path: '/bookmarks',
    icon: Icons.bookmark_border_rounded,
    activeIcon: Icons.bookmark_rounded,
    branchIndex: 3,
  ),
  ShellNavDestination(
    label: '个人主页',
    path: '/profile',
    icon: Icons.person_outline_rounded,
    activeIcon: Icons.person_rounded,
    branchIndex: 4,
  ),
  ShellNavDestination(
    label: '设置',
    path: '/settings',
    icon: Icons.settings_outlined,
    activeIcon: Icons.settings_rounded,
    branchIndex: 5,
  ),
];

const List<ShellNavDestination> kMobileBottomShellDestinations =
    <ShellNavDestination>[
  ShellNavDestination(
    label: '首页',
    path: '/',
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
    branchIndex: 0,
  ),
  ShellNavDestination(
    label: '探索',
    path: '/explore',
    icon: Icons.search_rounded,
    activeIcon: Icons.saved_search_rounded,
    branchIndex: 1,
  ),
  ShellNavDestination(
    label: '直达',
    path: '__quick_jump__',
    icon: Icons.bolt_rounded,
    activeIcon: Icons.bolt_rounded,
    branchIndex: -1,
  ),
  ShellNavDestination(
    label: '通知',
    path: '/notifications',
    icon: Icons.notifications_none_rounded,
    activeIcon: Icons.notifications_rounded,
    branchIndex: 6,
  ),
  ShellNavDestination(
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

class XBrandMark extends StatelessWidget {
  const XBrandMark({super.key, this.compact = false});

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

Color hepanDotColor(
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

String hepanStatusLabel(AuthSessionState session) {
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

/// Formats the action label for an instant jump target (post-only `/goto/<pid>`
/// vs archived thread `/thread/<tid>`).
String formatJumpTargetLabel(ThreadJumpTarget target) {
  if (target.isPostOnly) {
    return '按帖子编号定位楼层 #${target.pid}';
  }
  return '直达归档帖 #${target.threadId} →';
}
