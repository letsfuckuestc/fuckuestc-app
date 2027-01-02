import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import '../../state/app_state.dart';
import '../../state/notifications_keepalive_providers.dart';
import '../x_account_switcher_sheet.dart';
import '../x_avatar.dart';
import '../x_pressable.dart';
import 'shell_nav_config.dart';

class DesktopLeftNav extends ConsumerWidget {
  const DesktopLeftNav({
    super.key,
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
    final dotColor = hepanDotColor(palette, session);
    final isHepanReady =
        session.hepanHealth == HepanHealthStatus.connectedMatched ||
            session.hepanHealth == HepanHealthStatus.cloudRelayReady ||
            session.bbsBinding?.savedPasswordEnabled == true;
    final displayName =
        user?.username ?? (session.isDemoMode ? '演示访客' : '登录清水河畔');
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
                        child: XBrandMark(),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // X-proportion navigation capsules (52px height, 26px icon, 19px label)
                  for (final dest in kAllShellDestinations) ...<Widget>[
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
                                color: palette.surface.withValues(alpha: 0.16),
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

  final ShellNavDestination destination;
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
                          color: kXNotificationBlue,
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
                          color: kXNotificationBlue,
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

class TabletIconRail extends ConsumerWidget {
  const TabletIconRail({
    super.key,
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
    final dotColor = hepanDotColor(palette, session);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: <Widget>[
            GestureDetector(
              onTap: () => onSelect(0),
              child: const XBrandMark(compact: true),
            ),
            const SizedBox(height: 16),
            for (final dest in kAllShellDestinations)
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
                                          color: kXNotificationBlue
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
                                        color: kXNotificationBlue,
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
              message: hepanStatusLabel(session),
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
