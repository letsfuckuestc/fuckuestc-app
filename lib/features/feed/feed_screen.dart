import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/keyboard_signals.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/widgets/x_adaptive_shell.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_brand_icon.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_toast.dart';
import 'feed_filter_sheet.dart';

part 'feed_tab_pane.dart';
part 'feed_tab_pane_actions.dart';
part 'feed_tab_pane_view.dart';

enum _FeedTabKind {
  forYou('for_you', '为你推荐'),
  following('following', '关注'),
  latest('latest', '最新'),
  quality('quality', '精华');

  const _FeedTabKind(this.cacheKey, this.label);

  final String cacheKey;
  final String label;
}

/// X Home 4-Tab timeline (`为你推荐 / 关注 / 最新 / 精华`):
/// - Full Web-parity filter sheet (9 groups / 22 topics, 7-bit `hide_mask`,
///   5-item `guard_mask`, 7 discovery `lens`)
/// - Per-tab sub-sort, quality time window (`7d/30d/all`), `unread=1`, and
///   one-tap mark-all-read + undo toast
/// - Recommended/Quality status card & Caught-Up divider (`exhaustion_meta` / `feed_prefs`)
/// - Throttled [AvatarPreheater] warming of visible + next 10 avatars
/// - Mobile collapsing/floating [SliverAppBar]
/// - 0ms instant desktop `J`/`K`/`R`/`L`/`B`/`Enter` keyboard navigation
class FeedScreen extends ConsumerStatefulWidget {
  const FeedScreen({super.key});

  @override
  ConsumerState<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends ConsumerState<FeedScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  FeedFilterSelection _filters = const FeedFilterSelection();
  final Map<_FeedTabKind, FeedExhaustionMeta?> _exhaustionByTab =
      <_FeedTabKind, FeedExhaustionMeta?>{};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _FeedTabKind.values.length,
      vsync: this,
    )..addListener(_onTabChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(xNetworkImagesEnabledProvider)) {
        unawaited(ref.read(avatarPreheaterProvider).preheatDefaultAvatar());
      }
    });
  }

  void _onTabChanged() {
    if (!mounted) return;
    ref.read(mobileChromeCollapseProvider).value = 0.0;
    ref.read(homeFeedTabIndexProvider.notifier).state = _tabController.index;
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  Future<void> _openFilterSheet() async {
    final taxonomy = ref.read(feedTaxonomyProvider).valueOrNull ??
        FeedTaxonomy.defaults;
    final activeKind = _FeedTabKind.values[
        _tabController.index.clamp(0, _FeedTabKind.values.length - 1)];
    final picked = await showFeedFilterSheet(
      context,
      taxonomy: taxonomy,
      initial: _filters,
      exhaustionMeta: _exhaustionByTab[activeKind],
    );
    if (picked != null && picked != _filters && mounted) {
      ref.read(mobileChromeCollapseProvider).value = 0.0;
      setState(() => _filters = picked);
    }
  }

  Widget _buildAdjustIconButton(XPalette palette) {
    final count = _filters.activeFilterCount;
    return IconButton(
      key: const Key('x_feed_filter_button'),
      tooltip: count > 0 ? '调整信息流与筛选（已启 $count 项）' : '调整信息流与筛选',
      visualDensity: VisualDensity.compact,
      onPressed: _openFilterSheet,
      icon: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Icon(
            Icons.tune_rounded,
            size: 21,
            color: count > 0 ? palette.accent : palette.inkPrimary,
          ),
          if (count > 0)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: palette.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: palette.surface, width: 1.2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTabBarRow(
    XPalette palette, {
    required bool includeAdjustBtn,
    double height = 54,
  }) {
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TabBar(
              controller: _tabController,
              dividerColor: Colors.transparent,
              tabs: <Tab>[
                for (final kind in _FeedTabKind.values)
                  Tab(height: height - 1, text: kind.label),
              ],
            ),
          ),
          if (includeAdjustBtn)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _buildAdjustIconButton(palette),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < kTabletShellBreakpoint;
    final session = ref.watch(authSessionProvider);
    final user = session.bootstrap?.user;
    final chromeCollapse = ref.watch(mobileChromeCollapseProvider);

    ref.listen<int>(homeSelectFirstTabSignalProvider, (_, __) {
      if (!mounted) return;
      if (_tabController.index != 0) {
        _tabController.animateTo(0);
      }
      ref.read(mobileChromeCollapseProvider).value = 0.0;
    });

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final mobileTopPadding = isMobile ? topInset + kMobileFeedTopBarHeight : 0.0;
    final mobileBottomPadding = isMobile ? bottomInset : 0.0;

    final tabView = XAnimatedTabView(
      controller: _tabController,
      children: <Widget>[
        for (final kind in _FeedTabKind.values)
          _FeedTabPane(
            kind: kind,
            tabController: _tabController,
            tabIndex: kind.index,
            filters: _filters,
            mobileTopPadding: mobileTopPadding,
            mobileBottomPadding: mobileBottomPadding,
            onUpdateFilters: (next) {
              if (mounted && next != _filters) {
                ref.read(mobileChromeCollapseProvider).value = 0.0;
                setState(() => _filters = next);
              }
            },
            onExhaustionMeta: (meta) {
              if (mounted) {
                _exhaustionByTab[kind] = meta;
              }
            },
          ),
      ],
    );

    if (isMobile) {
      return Stack(
        children: <Widget>[
          // Layer 0: Full-height feed viewport (NEVER resizes during collapse!)
          Positioned.fill(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              removeBottom: true,
              child: tabView,
            ),
          ),
          // Layer 1: Pure GPU Transform.translate top bar (48px AppBar + 48px Tabs)
          Positioned(
            top: topInset,
            left: 0,
            right: 0,
            child: ClipRect(
              child: ValueListenableBuilder<double>(
                valueListenable: chromeCollapse,
                builder: (context, collapse, child) {
                  return IgnorePointer(
                    ignoring: collapse > 0.9,
                    child: Transform.translate(
                      key: const Key('mobile_top_bar_collapse'),
                      offset: Offset(0, -collapse * kMobileFeedTopBarHeight),
                      child: Opacity(
                        opacity: (1.0 - collapse * 0.25).clamp(0.0, 1.0),
                        child: child,
                      ),
                    ),
                  );
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      height: 48,
                      color: palette.surface,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: Row(
                        children: <Widget>[
                          Consumer(
                            builder: (context, innerRef, _) {
                              final hasUnread = innerRef.watch(
                                        unreadNotificationCountProvider,
                                      ) >
                                      0 ||
                                  innerRef.watch(
                                        otherBindingsUnreadCountProvider,
                                      ) >
                                      0;
                              return Stack(
                                clipBehavior: Clip.none,
                                children: <Widget>[
                                  XAvatar(
                                    name: user?.username ?? '访客',
                                    authorId: session.boundBbsUid,
                                    avatarUrl: user?.avatarUrl,
                                    size: 30,
                                    onTap: () =>
                                        XShellScope.openDrawerOf(context),
                                  ),
                                  if (hasUnread)
                                    Positioned(
                                      right: -1,
                                      top: -1,
                                      child: Container(
                                        key: const Key(
                                          'mobile_avatar_notif_blue_dot',
                                        ),
                                        width: 9,
                                        height: 9,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF1D9BF0),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: palette.surface,
                                            width: 1.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                          const Spacer(),
                          const XBrandIcon(size: 28),
                          const Spacer(),
                          _buildAdjustIconButton(palette),
                        ],
                      ),
                    ),
                    _buildTabBarRow(
                      palette,
                      includeAdjustBtn: false,
                      height: 48,
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Layer 2: Pinned opaque status-bar shield so cards sliding under the
          // top bar never bleed into the system clock, network, or battery icons.
          if (topInset > 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: topInset,
              child: ColoredBox(color: palette.surface),
            ),
        ],
      );
    }

    return Column(
      children: <Widget>[
        SafeArea(
          bottom: false,
          child: _buildTabBarRow(palette, includeAdjustBtn: true),
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: tabView,
          ),
        ),
      ],
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  const _QuickActionPill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? palette.accentSoft : palette.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? palette.accent : palette.divider),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: active ? palette.accent : palette.inkPrimary,
          ),
        ),
      ),
    );
  }
}
