import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

/// Faithful X Profile screen:
/// - `150px` accent banner + overlapping `80px` circular avatar with `4px` surface ring
/// - Verified Hepan badge + direct connection dot
/// - Stats row (`正在关注 · 收藏 · 赞过`) with `tabular-nums`
/// - Sticky 5-Tab (`帖子 / 回复 / 赞过 / 收藏 / 关注`) with direct unlike in `赞过`
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final boot = session.bootstrap;
    final user = boot?.user;
    final binding = boot?.bbsBinding;
    final hepan = session.hepanSession;

    final statusColor = switch (session.hepanHealth) {
      HepanHealthStatus.connectedMatched => palette.statusConnected,
      HepanHealthStatus.connectedWarning => palette.statusWarning,
      HepanHealthStatus.disconnected => palette.statusError,
    };

    return NestedScrollView(
      headerSliverBuilder: (context, _) => <Widget>[
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 150px Accent Banner + Overlapping 80px Avatar with 4px surface ring
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Container(
                    height: 150,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          palette.accent,
                          palette.accentPressed,
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    bottom: -44,
                    child: XAvatar(
                      name: user?.username ?? '访客',
                      authorId: binding?.bbsUid ?? hepan?.bbsUid,
                      avatarUrl: user?.avatarUrl,
                      size: 80,
                      borderWidth: 4,
                      borderColor: palette.surface,
                    ),
                  ),
                ],
              ),

              // Action buttons row aligned to right of overlapping avatar
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    OutlinedButton.icon(
                      onPressed: () => context.push('/hepan-connect'),
                      icon: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      label: Text(
                        hepan != null ? '河畔已直连' : '连接河畔',
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: '设置',
                      onPressed: () => context.go('/settings'),
                      icon: Icon(
                        Icons.settings_outlined,
                        size: 20,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),

              // Identity & Verified Hepan Badge
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            user?.username ??
                                (session.isDemoMode ? '演示访客' : '未登录'),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: palette.inkPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (binding != null || hepan != null) ...<Widget>[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.verified_rounded,
                            size: 19,
                            color: palette.accent,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      user != null ? '@${user.username}' : '请先登录 FuckUESTC 账号',
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.inkSecondary,
                      ),
                    ),
                    if (binding != null || hepan != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: palette.divider),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              binding != null
                                  ? '清水河畔 · @${binding.bbsUsername} · UID ${binding.bbsUid}'
                                  : '本机直连 · @${hepan!.bbsUsername} · UID ${hepan.bbsUid}',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: palette.inkPrimary,
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),

                    // Stats row: 正在关注 · 收藏 · 赞过
                    Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      children: <Widget>[
                        _ProfileStatItem(
                          count: boot?.followingCount ?? 0,
                          label: '正在关注',
                        ),
                        _ProfileStatItem(
                          count: boot?.bookmarkCount ?? 0,
                          label: '收藏',
                        ),
                        _ProfileStatItem(
                          count: boot?.likedCount ?? 0,
                          label: '赞过',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Sticky 5-Tab Bar (帖子 / 回复 / 赞过 / 收藏 / 关注)
        SliverPersistentHeader(
          pinned: true,
          delegate: _StickyTabBarDelegate(
            backgroundColor: palette.surface,
            dividerColor: palette.divider,
            tabBar: TabBar(
              controller: _tabController,
              tabs: const <Tab>[
                Tab(text: '帖子'),
                Tab(text: '回复'),
                Tab(text: '赞过'),
                Tab(text: '收藏'),
                Tab(text: '关注'),
              ],
            ),
          ),
        ),
      ],
      body: TabBarView(
        controller: _tabController,
        children: <Widget>[
          _ProfileAuthorTab(uid: binding?.bbsUid ?? hepan?.bbsUid, tab: 'threads'),
          _ProfileAuthorTab(uid: binding?.bbsUid ?? hepan?.bbsUid, tab: 'posts'),
          const _ProfileLikesTab(),
          const _ProfileBookmarksTab(),
          const _ProfileFollowingTab(),
        ],
      ),
    );
  }
}

class _ProfileStatItem extends StatelessWidget {
  const _ProfileStatItem({required this.count, required this.label});

  final int count;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 14,
          color: palette.inkSecondary,
          fontFeatures: XTheme.tabularFigures,
        ),
        children: <InlineSpan>[
          TextSpan(
            text: '$count',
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

class _StickyTabBarDelegate extends SliverPersistentHeaderDelegate {
  const _StickyTabBarDelegate({
    required this.tabBar,
    required this.backgroundColor,
    required this.dividerColor,
  });

  final TabBar tabBar;
  final Color backgroundColor;
  final Color dividerColor;

  @override
  double get minExtent => tabBar.preferredSize.height + 1;

  @override
  double get maxExtent => tabBar.preferredSize.height + 1;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border(bottom: BorderSide(color: dividerColor)),
      ),
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _StickyTabBarDelegate oldDelegate) {
    return backgroundColor != oldDelegate.backgroundColor ||
        dividerColor != oldDelegate.dividerColor;
  }
}

class _ProfileAuthorTab extends ConsumerStatefulWidget {
  const _ProfileAuthorTab({required this.uid, required this.tab});

  final int? uid;
  final String tab;

  @override
  ConsumerState<_ProfileAuthorTab> createState() => _ProfileAuthorTabState();
}

class _ProfileAuthorTabState extends ConsumerState<_ProfileAuthorTab> {
  bool _loading = true;
  List<FeedCardItem> _threads = const <FeedCardItem>[];
  List<AuthorPostItem> _posts = const <AuthorPostItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _threads = DemoFixtures.feedCards;
        _posts = const <AuthorPostItem>[
          AuthorPostItem(
            threadId: 2513226,
            sourcePostId: '41912201',
            sequenceNo: 3,
            subject: '2026 成电秋招 IC / 后端 / 算法真实薪资与面试复盘汇总',
            forumName: '就业创业',
            author: '演示访客',
            excerpt: '收到，今晚晚饭后我把成都 / 深圳 / 上海三地的总包情况补齐。',
          ),
        ];
        _loading = false;
      });
      return;
    }

    final uid = widget.uid;
    if (!session.isAuthenticated || uid == null || uid <= 0) {
      setState(() => _loading = false);
      return;
    }

    try {
      final resp = await ref
          .read(fuckUestcClientProvider)
          .fetchAuthorProfile(uid, tab: widget.tab);
      if (!mounted) return;
      setState(() {
        _threads = resp.threads;
        _posts = resp.posts;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load());
      }
    });
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (widget.tab == 'threads') {
      if (_threads.isEmpty) {
        return Center(
          child: Text(
            '暂无归档主帖',
            style: TextStyle(color: palette.inkSecondary),
          ),
        );
      }
      return ListView.builder(
        itemCount: _threads.length,
        itemBuilder: (context, index) => XFeedCard(item: _threads[index]),
      );
    }

    if (_posts.isEmpty) {
      return Center(
        child: Text(
          '暂无归档回复',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }
    return ListView.builder(
      itemCount: _posts.length,
      itemBuilder: (context, index) {
        final item = _posts[index];
        return XHoverSurface(
          onTap: () => context.push(
            '/thread/${item.threadId}?pid=${item.sourcePostId}',
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.subject,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.excerpt.isNotEmpty ? item.excerpt : item.content,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: palette.inkSecondary,
                  ),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ProfileLikesTab extends ConsumerStatefulWidget {
  const _ProfileLikesTab();

  @override
  ConsumerState<_ProfileLikesTab> createState() => _ProfileLikesTabState();
}

class _ProfileLikesTabState extends ConsumerState<_ProfileLikesTab> {
  bool _loading = true;
  List<LikedPostItem> _likes = const <LikedPostItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _likes = const <LikedPostItem>[
          LikedPostItem(
            threadId: 2513226,
            sourcePostId: '41912102',
            sequenceNo: 1,
            subject: '2026 成电秋招 IC / 后端 / 算法真实薪资与面试复盘汇总',
            forumName: '就业创业',
            author: 'cheems',
            excerpt: '整理了身边三十多位同学的秋招面经和真实定级…',
            supportCount: 164,
          ),
        ];
        _loading = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() => _loading = false);
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchLikes();
      if (!mounted) return;
      setState(() {
        _likes = resp.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _unlike(
    int index, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    final item = _likes[index];
    final pid = int.tryParse(item.sourcePostId) ?? 0;
    if (pid <= 0) return;

    final session = ref.read(authSessionProvider);
    final current = ReactionSnapshot(
      reaction: 'support',
      supportCount: item.supportCount,
      opposeCount: item.opposeCount,
    );

    final result = await ref.read(reactionCoordinatorProvider).toggleReaction(
          threadId: item.threadId,
          postId: pid,
          support: true,
          current: current,
          boundBbsUid: session.boundBbsUid,
          boundBbsUsername: session.boundBbsUsername,
          allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
        );

    if (!mounted) return;
    switch (result.kind) {
      case ReactionActionKind.succeeded:
        setState(() {
          _likes = List<LikedPostItem>.from(_likes)..removeAt(index);
        });
        ref.read(xToastProvider.notifier).show(
              '已在河畔取消点赞',
              kind: XToastKind.success,
            );
      case ReactionActionKind.needsHepanLogin:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '请先连接清水河畔',
              kind: XToastKind.warning,
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      case ReactionActionKind.accountMismatch:
        final match = result.accountMatch;
        if (match != null) {
          final res = await showAccountMismatchDialog(context, match: match);
          if (!mounted) return;
          if (res == MismatchResolution.reloginBoundAccount) {
            await context.push('/hepan-connect');
          } else if (res == MismatchResolution.directOnlyWithoutSync) {
            await _unlike(index, allowDirectOnlyOnMismatch: true);
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '取消点赞失败',
              kind: XToastKind.error,
            );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load());
      }
    });
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_likes.isEmpty) {
      return Center(
        child: Text(
          '还没有赞过的帖子',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        itemCount: _likes.length,
        itemBuilder: (context, index) {
          final item = _likes[index];
          return XHoverSurface(
            onTap: () => context.push(
              '/thread/${item.threadId}?pid=${item.sourcePostId}',
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${item.author} · ${item.forumName}${item.sequenceNo != null ? ' · #${item.sequenceNo}楼' : ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.subject,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                        if (item.excerpt.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            item.excerpt,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  XActionIconButton(
                    icon: Icons.favorite_border_rounded,
                    activeIcon: Icons.favorite_rounded,
                    activeColor: palette.actionLike,
                    count: item.supportCount,
                    active: true,
                    tooltip: '取消点赞',
                    semanticLabel: '取消点赞',
                    onTap: () => _unlike(index),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ProfileBookmarksTab extends ConsumerWidget {
  const _ProfileBookmarksTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.bookmark_border_rounded, size: 36, color: palette.accent),
          const SizedBox(height: 10),
          Text(
            '在完整收藏页支持标签、置顶与笔记管理',
            style: TextStyle(color: palette.inkSecondary),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => context.go('/bookmarks'),
            child: const Text('打开收藏与阅读历史'),
          ),
        ],
      ),
    );
  }
}

class _ProfileFollowingTab extends ConsumerStatefulWidget {
  const _ProfileFollowingTab();

  @override
  ConsumerState<_ProfileFollowingTab> createState() =>
      _ProfileFollowingTabState();
}

class _ProfileFollowingTabState extends ConsumerState<_ProfileFollowingTab> {
  bool _loading = true;
  List<FeedCardItem> _items = const <FeedCardItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _items = DemoFixtures.feedCards;
        _loading = false;
      });
      return;
    }
    if (!session.isAuthenticated) {
      setState(() => _loading = false);
      return;
    }
    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchFollowingFeed();
      if (!mounted) return;
      setState(() {
        _items = resp.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load());
      }
    });
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          '暂未关注作者或版面',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }
    return ListView.builder(
      itemCount: _items.length,
      itemBuilder: (context, index) => XFeedCard(item: _items[index]),
    );
  }
}
