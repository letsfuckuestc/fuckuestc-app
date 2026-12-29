import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/widgets/x_adaptive_shell.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_display_dialog.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_toast.dart';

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
/// - Swipeable [TabBarView] with [PageStorageKey] scroll preservation
/// - Pull-to-refresh & infinite scroll pagination
/// - Direct optimistic like/dislike via [reactionCoordinatorProvider]
/// - Not-interested menu + bookmark toggle
/// - 0ms instant desktop `J`/`K` keyboard navigation
class FeedScreen extends ConsumerStatefulWidget {
  const FeedScreen({super.key});

  @override
  ConsumerState<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends ConsumerState<FeedScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _FeedTabKind.values.length,
      vsync: this,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < kTabletShellBreakpoint;
    final session = ref.watch(authSessionProvider);
    final user = session.bootstrap?.user;

    return Column(
      children: <Widget>[
        if (isMobile)
          SafeArea(
            bottom: false,
            child: SizedBox(
              height: 52,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: <Widget>[
                    XAvatar(
                      name: user?.username ?? '访客',
                      authorId: session.boundBbsUid,
                      avatarUrl: user?.avatarUrl,
                      size: 32,
                      onTap: () => XShellScope.openDrawerOf(context),
                    ),
                    const Spacer(),
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '畔',
                        style: TextStyle(
                          color: palette.onAccent,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '外观显示',
                      onPressed: () => showXDisplayDialog(context),
                      icon: Icon(
                        Icons.palette_outlined,
                        size: 21,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SafeArea(
            bottom: false,
            child: SizedBox(
              height: 0,
              child: Container(),
            ),
          ),

        // Sticky X 4-Tab Bar
        Container(
          decoration: BoxDecoration(
            color: palette.surface.withValues(alpha: 0.94),
            border: Border(bottom: BorderSide(color: palette.divider)),
          ),
          child: TabBar(
            controller: _tabController,
            tabs: <Tab>[
              for (final kind in _FeedTabKind.values) Tab(text: kind.label),
            ],
          ),
        ),

        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: <Widget>[
              for (final kind in _FeedTabKind.values)
                _FeedTabPane(
                  kind: kind,
                  tabController: _tabController,
                  tabIndex: kind.index,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FeedTabPane extends ConsumerStatefulWidget {
  const _FeedTabPane({
    required this.kind,
    required this.tabController,
    required this.tabIndex,
  });

  final _FeedTabKind kind;
  final TabController tabController;
  final int tabIndex;

  @override
  ConsumerState<_FeedTabPane> createState() => _FeedTabPaneState();
}

class _FeedTabPaneState extends ConsumerState<_FeedTabPane>
    with AutomaticKeepAliveClientMixin<_FeedTabPane> {
  final ScrollController _scrollController = ScrollController();

  List<FeedCardItem> _items = const <FeedCardItem>[];
  bool _loadingInitial = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  String? _error;
  int _selectedIdx = -1;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_hydrateAndLoad());
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(_loadPage(_page + 1, append: true));
    }
  }

  Future<void> _hydrateAndLoad() async {
    final cached = await ref
        .read(localStoreProvider)
        .readFeedCache(widget.kind.cacheKey);
    if (mounted && cached.isNotEmpty) {
      setState(() {
        _items = cached;
        _loadingInitial = false;
      });
    }
    await _loadPage(1, append: false);
  }

  Future<void> _loadPage(int page, {required bool append}) async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _items = DemoFixtures.feedCards;
        _page = 1;
        _hasMore = false;
        _loadingInitial = false;
        _loadingMore = false;
        _error = null;
      });
      return;
    }

    if (!session.isAuthenticated) {
      if (!mounted) return;
      setState(() {
        _loadingInitial = false;
        _loadingMore = false;
        _hasMore = false;
      });
      return;
    }

    if (append) {
      setState(() => _loadingMore = true);
    } else if (_items.isEmpty) {
      setState(() {
        _loadingInitial = true;
        _error = null;
      });
    }

    try {
      final client = ref.read(fuckUestcClientProvider);
      final FeedPageResponse resp = switch (widget.kind) {
        _FeedTabKind.forYou => await client.fetchForYouFeed(page: page),
        _FeedTabKind.following => await client.fetchFollowingFeed(page: page),
        _FeedTabKind.latest => await client.fetchLatestFeed(page: page),
        _FeedTabKind.quality => await client.fetchQualityFeed(page: page),
      };

      if (!mounted) return;
      final merged = append
          ? <FeedCardItem>[..._items, ...resp.items]
          : resp.items;
      setState(() {
        _items = merged;
        _page = resp.page;
        _hasMore = resp.hasMore;
        _loadingInitial = false;
        _loadingMore = false;
        _error = null;
      });
      if (!append) {
        unawaited(
          ref
              .read(localStoreProvider)
              .writeFeedCache(widget.kind.cacheKey, resp.items),
        );
      }
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _loadingInitial = false;
        _loadingMore = false;
        _error = err.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingInitial = false;
        _loadingMore = false;
        _error = '加载时间线失败，请检查网络连接。';
      });
    }
  }

  void _updateItemAt(int index, FeedCardItem next) {
    if (index < 0 || index >= _items.length) return;
    final copy = List<FeedCardItem>.from(_items);
    copy[index] = next;
    setState(() => _items = copy);
  }

  Future<void> _handleReaction(
    int index,
    bool support, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    final item = _items[index];
    final postId = int.tryParse(item.opPostId ?? '') ?? 0;
    if (postId <= 0) {
      if (mounted) {
        await context.push('/thread/${item.threadId}');
      }
      return;
    }

    final session = ref.read(authSessionProvider);
    final coordinator = ref.read(reactionCoordinatorProvider);
    final currentSnap = ReactionSnapshot(
      reaction: item.userReaction,
      supportCount: item.supportCount,
      opposeCount: item.opposeCount,
    );

    final result = await coordinator.toggleReaction(
      threadId: item.threadId,
      postId: postId,
      support: support,
      current: currentSnap,
      boundBbsUid: session.boundBbsUid,
      boundBbsUsername: session.boundBbsUsername,
      allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
      onOptimistic: (opt) {
        if (!mounted) return;
        _updateItemAt(
          index,
          item.copyWith(
            userReaction: opt.reaction,
            clearUserReaction: opt.reaction == null,
            supportCount: opt.supportCount,
            opposeCount: opt.opposeCount,
          ),
        );
      },
      onRollback: (restored) {
        if (!mounted) return;
        _updateItemAt(
          index,
          item.copyWith(
            userReaction: restored.reaction,
            clearUserReaction: restored.reaction == null,
            supportCount: restored.supportCount,
            opposeCount: restored.opposeCount,
          ),
        );
      },
    );

    if (!mounted) return;

    switch (result.kind) {
      case ReactionActionKind.succeeded:
        _updateItemAt(
          index,
          item.copyWith(
            userReaction: result.snapshot.reaction,
            clearUserReaction: result.snapshot.reaction == null,
            supportCount: result.snapshot.supportCount,
            opposeCount: result.snapshot.opposeCount,
          ),
        );
      case ReactionActionKind.needsHepanLogin:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '请先连接清水河畔账号',
              kind: XToastKind.warning,
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      case ReactionActionKind.accountMismatch:
        final match = result.accountMatch;
        if (match != null) {
          final choice = await showAccountMismatchDialog(context, match: match);
          if (!mounted) return;
          if (choice == MismatchResolution.reloginBoundAccount) {
            await context.push('/hepan-connect');
          } else if (choice == MismatchResolution.directOnlyWithoutSync) {
            await _handleReaction(
              index,
              support,
              allowDirectOnlyOnMismatch: true,
            );
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '操作失败',
              kind: XToastKind.error,
            );
    }
  }

  Future<void> _handleBookmark(int index) async {
    final item = _items[index];
    final nextVal = !item.bookmarked;
    _updateItemAt(index, item.copyWith(bookmarked: nextVal));
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已添加到收藏（演示）' : '已取消收藏（演示）',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(threadId: item.threadId);
      if (mounted) {
        _updateItemAt(index, item.copyWith(bookmarked: serverVal));
      }
    } catch (_) {
      if (mounted) {
        _updateItemAt(index, item);
        ref.read(xToastProvider.notifier).show(
              '收藏操作失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _handleNotInterested(int index) async {
    final item = _items[index];
    final next = List<FeedCardItem>.from(_items)..removeAt(index);
    setState(() => _items = next);
    ref.read(xToastProvider.notifier).show('已减少此类内容推荐');
    if (!ref.read(authSessionProvider).isDemoMode) {
      try {
        await ref
            .read(fuckUestcClientProvider)
            .markNotInterested(threadId: item.threadId);
      } catch (_) {
        // Non-blocking feedback.
      }
    }
  }

  void _applyKeyboardDelta(int delta) {
    if (widget.tabController.index != widget.tabIndex) return;
    if (_items.isEmpty) return;
    final next = (_selectedIdx + delta).clamp(0, _items.length - 1);
    setState(() => _selectedIdx = next);
    // 0ms instant jump per /animate 100+/day frequency gate!
    if (_scrollController.hasClients) {
      final target = (next * 150.0).clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );
      _scrollController.jumpTo(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);

    ref.listen<KeyboardNavSignal?>(keyboardNavSignalProvider, (_, next) {
      if (next != null) {
        _applyKeyboardDelta(next.delta);
      }
    });

    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_loadPage(1, append: false));
      }
    });

    if (!session.canBrowse && _items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.waves_rounded, size: 44, color: palette.accent),
              const SizedBox(height: 12),
              Text(
                '登录 FuckUESTC 浏览时间线',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '3790 万清水河畔归档帖毫秒检索，赞踩回帖由本机直发原站。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: palette.inkSecondary),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  FilledButton(
                    onPressed: () => context.push('/login'),
                    child: const Text('登录账号'),
                  ),
                  OutlinedButton(
                    onPressed: () =>
                        ref.read(authSessionProvider.notifier).enterDemoMode(),
                    child: const Text('离线演示预览'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (_loadingInitial && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }

    if (_error != null && _items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.inkSecondary),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _loadPage(1, append: false),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _loadPage(1, append: false),
        child: ListView(
          key: PageStorageKey<String>('feed_tab_${widget.kind.cacheKey}'),
          physics: const AlwaysScrollableScrollPhysics(),
          children: <Widget>[
            SizedBox(
              height: 300,
              child: Center(
                child: Text(
                  '暂无内容，下拉刷新试试',
                  style: TextStyle(color: palette.inkSecondary),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadPage(1, append: false),
      child: ListView.builder(
        key: PageStorageKey<String>('feed_tab_${widget.kind.cacheKey}'),
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: _items.length + (_loadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _items.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          final item = _items[index];
          return XFeedCard(
            item: item,
            highlighted: index == _selectedIdx,
            onLikeTap: () => _handleReaction(index, true),
            onDislikeTap: () => _handleReaction(index, false),
            onBookmarkTap: () => _handleBookmark(index),
            onNotInterested: () => _handleNotInterested(index),
          );
        },
      ),
    );
  }
}
