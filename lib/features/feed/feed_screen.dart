import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/keyboard_signals.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/widgets/x_adaptive_shell.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_brand_icon.dart';
import '../../shared/widgets/x_display_dialog.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_toast.dart';
import 'feed_filter_sheet.dart';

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

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _FeedTabKind.values.length,
      vsync: this,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(xNetworkImagesEnabledProvider)) {
        unawaited(ref.read(avatarPreheaterProvider).preheatDefaultAvatar());
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _openFilterSheet() async {
    final taxonomy = ref.read(feedTaxonomyProvider).valueOrNull ??
        FeedTaxonomy.defaults;
    final picked = await showFeedFilterSheet(
      context,
      taxonomy: taxonomy,
      initial: _filters,
    );
    if (picked != null && picked != _filters && mounted) {
      setState(() => _filters = picked);
    }
  }

  Widget _buildFilterButton(XPalette palette) {
    final count = _filters.activeFilterCount;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        key: const Key('x_feed_filter_button'),
        borderRadius: BorderRadius.circular(999),
        onTap: _openFilterSheet,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: count > 0 ? palette.accentSoft : palette.surfaceElevated,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: count > 0 ? palette.accent : palette.divider,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.tune_rounded,
                size: 16,
                color: count > 0 ? palette.accent : palette.inkSecondary,
              ),
              const SizedBox(width: 5),
              Text(
                count > 0 ? '筛选 · $count' : '筛选',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: count > 0 ? palette.accent : palette.inkPrimary,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveFilterStrip(XPalette palette, FeedTaxonomy taxonomy) {
    if (!_filters.hasAnyCustomFilter) return const SizedBox.shrink();

    final chips = <Widget>[];
    if (_filters.topic != null && _filters.topic!.isNotEmpty) {
      final label = taxonomy.topicLabelFor(_filters.topic) ?? _filters.topic!;
      chips.add(
        _ActiveFilterChip(
          label: '话题：$label',
          onRemove: () =>
              setState(() => _filters = _filters.copyWith(clearTopic: true)),
        ),
      );
    }
    if (_filters.lens != null && _filters.lens!.isNotEmpty) {
      final label = taxonomy.lensLabelFor(_filters.lens) ?? _filters.lens!;
      chips.add(
        _ActiveFilterChip(
          label: '透镜：$label',
          onRemove: () =>
              setState(() => _filters = _filters.copyWith(clearLens: true)),
        ),
      );
    }
    if (_filters.guardMask != 0) {
      for (final g in taxonomy.guards) {
        if ((_filters.guardMask & g.bit) != 0) {
          chips.add(
            _ActiveFilterChip(
              label: g.label,
              onRemove: () => setState(
                () => _filters = _filters.copyWith(
                  guardMask: _filters.guardMask & ~g.bit,
                ),
              ),
            ),
          );
        }
      }
    }
    if (_filters.hideMask != null &&
        _filters.hideMask != FeedTaxonomy.kDefaultHideMask) {
      final hideLabel = _filters.hideMask == FeedTaxonomy.kCleanStreamHideMask
          ? '净流过滤'
          : (_filters.hideMask == 0 ? '隐藏标签：关闭' : '自定义隐藏标签');
      chips.add(
        _ActiveFilterChip(
          label: hideLabel,
          onRemove: () => setState(
            () => _filters = _filters.copyWith(clearHideMask: true),
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            ...chips,
            TextButton(
              onPressed: () =>
                  setState(() => _filters = const FeedFilterSelection()),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('清空', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBarRow(XPalette palette, {required bool includeFilterBtn}) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: 0.96),
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: TabBar(
              controller: _tabController,
              tabs: <Tab>[
                for (final kind in _FeedTabKind.values) Tab(text: kind.label),
              ],
            ),
          ),
          if (includeFilterBtn) _buildFilterButton(palette),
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
    final taxonomy = ref.watch(feedTaxonomyProvider).valueOrNull ??
        FeedTaxonomy.defaults;

    final tabView = XAnimatedTabView(
      controller: _tabController,
      children: <Widget>[
        for (final kind in _FeedTabKind.values)
          _FeedTabPane(
            kind: kind,
            tabController: _tabController,
            tabIndex: kind.index,
            filters: _filters,
            usePrimaryScroll: isMobile,
          ),
      ],
    );

    if (isMobile) {
      return NestedScrollView(
        floatHeaderSlivers: true,
        headerSliverBuilder: (context, innerBoxIsScrolled) => <Widget>[
          SliverAppBar(
            floating: true,
            snap: true,
            automaticallyImplyLeading: false,
            toolbarHeight: 52,
            backgroundColor: palette.surface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            titleSpacing: 14,
            title: Row(
              children: <Widget>[
                XAvatar(
                  name: user?.username ?? '访客',
                  authorId: session.boundBbsUid,
                  avatarUrl: user?.avatarUrl,
                  size: 32,
                  onTap: () => XShellScope.openDrawerOf(context),
                ),
                const Spacer(),
                const XBrandIcon(size: 30),
                const Spacer(),
                _buildFilterButton(palette),
                IconButton(
                  tooltip: '外观显示',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => showXDisplayDialog(context),
                  icon: Icon(
                    Icons.palette_outlined,
                    size: 20,
                    color: palette.inkPrimary,
                  ),
                ),
              ],
            ),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _StickyTabBarDelegate(
              height: 48,
              child: _buildTabBarRow(palette, includeFilterBtn: false),
            ),
          ),
        ],
        body: Column(
          children: <Widget>[
            _buildActiveFilterStrip(palette, taxonomy),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: tabView,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: <Widget>[
        SafeArea(
          bottom: false,
          child: _buildTabBarRow(palette, includeFilterBtn: true),
        ),
        _buildActiveFilterStrip(palette, taxonomy),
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

class _StickyTabBarDelegate extends SliverPersistentHeaderDelegate {
  const _StickyTabBarDelegate({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  bool shouldRebuild(covariant _StickyTabBarDelegate oldDelegate) {
    return oldDelegate.height != height || oldDelegate.child != child;
  }
}

class _ActiveFilterChip extends StatelessWidget {
  const _ActiveFilterChip({
    required this.label,
    required this.onRemove,
  });

  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InputChip(
        label: Text(label),
        visualDensity: VisualDensity.compact,
        backgroundColor: palette.accentSoft,
        side: BorderSide(color: palette.accent.withValues(alpha: 0.45)),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: palette.accent,
        ),
        deleteIcon: Icon(Icons.close_rounded, size: 14, color: palette.accent),
        onDeleted: onRemove,
      ),
    );
  }
}

class _FeedTabPane extends ConsumerStatefulWidget {
  const _FeedTabPane({
    required this.kind,
    required this.tabController,
    required this.tabIndex,
    required this.filters,
    required this.usePrimaryScroll,
  });

  final _FeedTabKind kind;
  final TabController tabController;
  final int tabIndex;
  final FeedFilterSelection filters;
  final bool usePrimaryScroll;

  @override
  ConsumerState<_FeedTabPane> createState() => _FeedTabPaneState();
}

class _FeedTabPaneState extends ConsumerState<_FeedTabPane>
    with AutomaticKeepAliveClientMixin<_FeedTabPane> {
  final ScrollController _scrollController = ScrollController();

  List<FeedCardItem> _items = const <FeedCardItem>[];
  FeedExhaustionMeta? _exhaustionMeta;
  FeedPrefsSummary? _feedPrefs;

  bool _loadingInitial = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  String? _error;
  int _selectedIdx = -1;

  // Per-tab Web-parity sub-controls
  String _qualityWindow = '30d'; // 7d | 30d | all
  String _latestSort = 'latest'; // latest | created
  bool _unreadOnly = false;
  bool _showRead = false;
  bool _relaxSkips = false;
  String _stage = 'auto'; // auto | h1 | h2 | h3
  bool _dismissingRead = false;

  int _lastPreheatedStart = -1;
  final Set<int> _reportedImpressions = <int>{};

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onDesktopScroll);
    unawaited(_hydrateAndLoad());
  }

  @override
  void didUpdateWidget(covariant _FeedTabPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filters != widget.filters) {
      _selectedIdx = -1;
      unawaited(_loadPage(1, append: false));
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onDesktopScroll)
      ..dispose();
    super.dispose();
  }

  void _onDesktopScroll() {
    if (!_scrollController.hasClients) return;
    _handleScrollMetrics(_scrollController.position);
  }

  void _handleScrollMetrics(ScrollMetrics metrics) {
    if (!_loadingMore &&
        _hasMore &&
        metrics.pixels >= metrics.maxScrollExtent - 360) {
      unawaited(_loadPage(_page + 1, append: true));
    }
    if (_items.isNotEmpty) {
      final approxStart = (metrics.pixels / 170.0).floor().clamp(
            0,
            _items.length - 1,
          );
      if ((approxStart - _lastPreheatedStart).abs() >= 3) {
        _lastPreheatedStart = approxStart;
        _preheatAvatarsAround(approxStart);
      }
    }
  }

  void _preheatAvatarsAround(int startIndex) {
    if (!ref.read(xNetworkImagesEnabledProvider) || _items.isEmpty) return;
    final authorIds = _items.map((e) => e.authorId).toList(growable: false);
    ref.read(avatarPreheaterProvider).preheatWindow(
          authorIds,
          startIndex: startIndex,
          count: 10,
        );
  }

  void _reportImpressions(List<FeedCardItem> batch) {
    if (!ref.read(xNetworkImagesEnabledProvider)) return;
    if (widget.kind != _FeedTabKind.forYou &&
        widget.kind != _FeedTabKind.quality) {
      return;
    }
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated || session.isDemoMode) return;
    final payload = <Map<String, dynamic>>[];
    for (var i = 0; i < batch.length; i++) {
      final tid = batch[i].threadId;
      if (tid <= 0 || _reportedImpressions.contains(tid)) continue;
      _reportedImpressions.add(tid);
      payload.add(<String, dynamic>{
        'tid': tid,
        'surface': widget.kind.cacheKey,
        'pos': i,
      });
    }
    if (payload.isNotEmpty) {
      unawaited(
        ref
            .read(fuckUestcClientProvider)
            .sendFeedImpressions(payload)
            .catchError((_) {}),
      );
    }
  }

  bool get _isDefaultUnfiltered {
    return !widget.filters.hasAnyCustomFilter &&
        !_unreadOnly &&
        !_showRead &&
        !_relaxSkips &&
        _stage == 'auto' &&
        _latestSort == 'latest' &&
        _qualityWindow == '30d';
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
      _preheatAvatarsAround(0);
    }
    await _loadPage(1, append: false);
  }

  Future<void> _refreshWithAvatarProbe() async {
    if (ref.read(xNetworkImagesEnabledProvider) && _items.isNotEmpty) {
      final visibleUids = _items
          .take(20)
          .map((e) => e.authorId)
          .whereType<int>()
          .where((id) => id > 0);
      unawaited(
        ref.read(avatarNegativeCacheProvider).clearForUids(visibleUids),
      );
    }
    await _loadPage(1, append: false);
  }

  Future<void> _loadPage(int page, {required bool append}) async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      final demoItems = DemoFixtures.feedCards;
      setState(() {
        _items = demoItems;
        _page = 1;
        _hasMore = false;
        _loadingInitial = false;
        _loadingMore = false;
        _error = null;
        _exhaustionMeta = widget.kind == _FeedTabKind.forYou
            ? const FeedExhaustionMeta(
                caughtUp: true,
                hiddenReadCount: 3,
                demotedSkipCount: 2,
                primaryCount: 3,
              )
            : null;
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
      final f = widget.filters;
      final FeedPageResponse resp = switch (widget.kind) {
        _FeedTabKind.forYou => await client.fetchForYouFeed(
            page: page,
            topic: f.topic,
            hideMask: f.hideMask,
            guardMask: f.guardMask > 0 ? f.guardMask : null,
            lens: f.lens,
            showRead: _showRead ? true : null,
            relaxSkips: _relaxSkips ? true : null,
            stage: _stage != 'auto' ? _stage : null,
          ),
        _FeedTabKind.following => await client.fetchFollowingFeed(
            page: page,
            sort: _latestSort,
            topic: f.topic,
            unreadOnly: _unreadOnly ? true : null,
            hideMask: f.hideMask,
            guardMask: f.guardMask > 0 ? f.guardMask : null,
            lens: f.lens,
          ),
        _FeedTabKind.latest => await client.fetchLatestFeed(
            page: page,
            sort: _latestSort,
            topic: f.topic,
            unreadOnly: _unreadOnly ? true : null,
            hideMask: f.hideMask,
            guardMask: f.guardMask > 0 ? f.guardMask : null,
            lens: f.lens,
          ),
        _FeedTabKind.quality => await client.fetchQualityFeed(
            page: page,
            topic: f.topic,
            window: _qualityWindow,
            hideMask: f.hideMask,
            guardMask: f.guardMask > 0 ? f.guardMask : null,
            lens: f.lens,
            showRead: _showRead ? true : null,
            relaxSkips: _relaxSkips ? true : null,
            stage: _stage != 'auto' ? _stage : null,
          ),
      };

      if (!mounted) return;
      final startIdx = append ? _items.length : 0;
      final merged = append
          ? <FeedCardItem>[..._items, ...resp.items]
          : resp.items;
      setState(() {
        _items = merged;
        _page = resp.page;
        _hasMore = resp.hasMore;
        _exhaustionMeta = resp.exhaustionMeta;
        _feedPrefs = resp.feedPrefs ?? _feedPrefs;
        _loadingInitial = false;
        _loadingMore = false;
        _error = null;
      });
      _preheatAvatarsAround(startIdx);
      _reportImpressions(resp.items);
      if (!append && _isDefaultUnfiltered) {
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

  Future<void> _markAllRead() async {
    if (_dismissingRead) return;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '已全部标为已读（演示）',
            kind: XToastKind.success,
            actionLabel: '撤销',
            onAction: () {
              ref.read(xToastProvider.notifier).show('已撤销标为已读（演示）');
            },
          );
      return;
    }
    setState(() => _dismissingRead = true);
    try {
      final res =
          await ref.read(fuckUestcClientProvider).dismissReadProgress();
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已将当前未读全部标为已读',
            kind: XToastKind.success,
            actionLabel: '撤销',
            onAction: () {
              unawaited(_undoMarkAllRead(res.previousDismissedBeforeTs));
            },
          );
      unawaited(_loadPage(1, append: false));
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '标为已读失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _dismissingRead = false);
    }
  }

  Future<void> _undoMarkAllRead(int previousTs) async {
    try {
      await ref.read(fuckUestcClientProvider).dismissReadProgress(
            undo: true,
            beforeTs: previousTs,
          );
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '已恢复之前的未读状态',
              kind: XToastKind.success,
            );
        unawaited(_loadPage(1, append: false));
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '撤销失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  void _cycleHistoricalStage() {
    final nextStage = switch (_stage) {
      'auto' => _exhaustionMeta?.nextStage ?? 'h1',
      'h1' => 'h2',
      'h2' => 'h3',
      _ => 'auto',
    };
    setState(() => _stage = nextStage);
    unawaited(_loadPage(1, append: false));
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
    if (index < 0 || index >= _items.length) return;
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
      allowServerFallback: session.hasServerHepanFallback,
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
    if (index < 0 || index >= _items.length) return;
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

  GlobalObjectKey _cardKeyFor(FeedCardItem item) =>
      GlobalObjectKey('feed_${widget.kind.cacheKey}_${item.threadId}');

  bool get _isActiveCurrentTab {
    if (widget.tabController.index != widget.tabIndex) return false;
    final route = ModalRoute.of(context);
    return route == null || route.isCurrent;
  }

  void _applyKeyboardDelta(int delta) {
    if (!_isActiveCurrentTab || _items.isEmpty) return;
    final next = _selectedIdx < 0
        ? 0
        : (_selectedIdx + delta).clamp(0, _items.length - 1);
    setState(() => _selectedIdx = next);
    // 0ms instant exact scroll using GlobalObjectKey + Scrollable.ensureVisible!
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || next < 0 || next >= _items.length) return;
      final keyCtx = _cardKeyFor(_items[next]).currentContext;
      if (keyCtx != null) {
        unawaited(
          Scrollable.ensureVisible(
            keyCtx,
            alignmentPolicy: delta >= 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
                : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          ),
        );
      } else if (_scrollController.hasClients) {
        final target = (next * 165.0).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        _scrollController.jumpTo(target);
      }
    });
  }

  void _applyDesktopAction(DesktopActionKind kind) {
    if (!_isActiveCurrentTab) return;
    switch (kind) {
      case DesktopActionKind.refresh:
        unawaited(_refreshWithAvatarProbe());
      case DesktopActionKind.toggleLike:
        if (_items.isEmpty) return;
        final idx = _selectedIdx >= 0 ? _selectedIdx : 0;
        if (_selectedIdx < 0) setState(() => _selectedIdx = 0);
        unawaited(_handleReaction(idx, true));
      case DesktopActionKind.toggleBookmark:
        if (_items.isEmpty) return;
        final idx = _selectedIdx >= 0 ? _selectedIdx : 0;
        if (_selectedIdx < 0) setState(() => _selectedIdx = 0);
        unawaited(_handleBookmark(idx));
      case DesktopActionKind.openSelected:
        if (_items.isEmpty) return;
        final idx = _selectedIdx >= 0 ? _selectedIdx : 0;
        context.push('/thread/${_items[idx].threadId}');
    }
  }

  Widget _buildSubControlBar(XPalette palette) {
    if (widget.kind == _FeedTabKind.quality) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: Row(
          children: <Widget>[
            for (final opt in const <(String, String)>[
              ('7d', '7天'),
              ('30d', '30天'),
              ('all', '全部'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(opt.$2),
                  selected: _qualityWindow == opt.$1,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  selectedColor: palette.accentSoft,
                  backgroundColor: palette.surfaceElevated,
                  side: BorderSide(
                    color: _qualityWindow == opt.$1
                        ? palette.accent
                        : palette.divider,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _qualityWindow == opt.$1
                        ? palette.accent
                        : palette.inkSecondary,
                  ),
                  onSelected: (_) {
                    if (_qualityWindow == opt.$1) return;
                    setState(() => _qualityWindow = opt.$1);
                    unawaited(_loadPage(1, append: false));
                  },
                ),
              ),
            const Spacer(),
            Text(
              '高信息密度精选',
              style: TextStyle(fontSize: 12, color: palette.inkTertiary),
            ),
          ],
        ),
      );
    }

    if (widget.kind == _FeedTabKind.latest ||
        widget.kind == _FeedTabKind.following) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (final opt in const <(String, String)>[
                ('latest', '最新回复'),
                ('created', '最新发布'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(opt.$2),
                    selected: _latestSort == opt.$1,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    selectedColor: palette.accentSoft,
                    backgroundColor: palette.surfaceElevated,
                    side: BorderSide(
                      color: _latestSort == opt.$1
                          ? palette.accent
                          : palette.divider,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _latestSort == opt.$1
                          ? palette.accent
                          : palette.inkSecondary,
                    ),
                    onSelected: (_) {
                      if (_latestSort == opt.$1) return;
                      setState(() => _latestSort = opt.$1);
                      unawaited(_loadPage(1, append: false));
                    },
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: const Text('仅看未读'),
                  selected: _unreadOnly,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  selectedColor: palette.accentSoft,
                  backgroundColor: palette.surfaceElevated,
                  side: BorderSide(
                    color: _unreadOnly ? palette.accent : palette.divider,
                  ),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color:
                        _unreadOnly ? palette.accent : palette.inkSecondary,
                  ),
                  onSelected: (val) {
                    setState(() => _unreadOnly = val);
                    unawaited(_loadPage(1, append: false));
                  },
                ),
              ),
              TextButton.icon(
                onPressed: _dismissingRead ? null : _markAllRead,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                icon: Icon(
                  Icons.done_all_rounded,
                  size: 16,
                  color: palette.inkSecondary,
                ),
                label: Text(
                  '全部标为已读',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: palette.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildRecommendedStatusCard(XPalette palette) {
    if (widget.kind != _FeedTabKind.forYou &&
        widget.kind != _FeedTabKind.quality) {
      return const SizedBox.shrink();
    }
    final meta = _exhaustionMeta;
    final hasOverrides = _showRead || _relaxSkips || _stage != 'auto';
    final hiddenRead = meta?.hiddenReadCount ?? 0;
    final demotedSkips = meta?.demotedSkipCount ?? 0;
    if (!hasOverrides && hiddenRead == 0 && demotedSkips == 0) {
      return const SizedBox.shrink();
    }

    final parts = <String>[];
    if (hiddenRead > 0) parts.add('已跳过 $hiddenRead 条已读');
    if (demotedSkips > 0) parts.add('$demotedSkips 条划过降权');
    if (_showRead) parts.add('临时显示已读中');
    if (_relaxSkips) parts.add('已放宽划过');
    if (_stage != 'auto') parts.add('历史探索 $_stage');
    final prefsHint = _feedPrefs != null && !_feedPrefs!.hideReadInRecommended
        ? ' · 已读保留模式'
        : '';

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: palette.surfaceElevated.withValues(alpha: 0.65),
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.auto_awesome_outlined,
                size: 15,
                color: palette.accent,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${parts.join(' · ')}$prefsHint',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkSecondary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              _QuickActionPill(
                label: _showRead ? '恢复隐藏已读' : '临时显示已读',
                active: _showRead,
                onTap: () {
                  setState(() => _showRead = !_showRead);
                  unawaited(_loadPage(1, append: false));
                },
              ),
              _QuickActionPill(
                label: _relaxSkips ? '恢复划过降权' : '放宽划过',
                active: _relaxSkips,
                onTap: () {
                  setState(() => _relaxSkips = !_relaxSkips);
                  unawaited(_loadPage(1, append: false));
                },
              ),
              _QuickActionPill(
                label: _stage == 'auto'
                    ? '探索历史神贴'
                    : (_stage == 'h3' ? '返回近期推荐' : '探索更早神贴 ($_stage)'),
                active: _stage != 'auto',
                onTap: _cycleHistoricalStage,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCaughtUpDivider(XPalette palette, {bool isInline = false}) {
    final meta = _exhaustionMeta;
    final subtitle = meta != null &&
            (meta.hiddenReadCount > 0 || meta.demotedSkipCount > 0)
        ? '已自动过滤 ${meta.hiddenReadCount} 条已读与 ${meta.demotedSkipCount} 条划过'
        : (isInline
            ? '以下为你扩展了更早的高质量历史讨论'
            : '近期推荐已全部看完，试试放宽条件或探索历史神贴');

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.check_circle_outline_rounded,
                size: 18,
                color: palette.statusConnected,
              ),
              const SizedBox(width: 8),
              Text(
                isInline ? '近期新帖已刷完' : '你已刷完当前推荐',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 13,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _QuickActionPill(
                label: _showRead ? '恢复隐藏已读' : '临时显示已读',
                active: _showRead,
                onTap: () {
                  setState(() => _showRead = !_showRead);
                  unawaited(_loadPage(1, append: false));
                },
              ),
              _QuickActionPill(
                label: _relaxSkips ? '恢复划过降权' : '放宽划过',
                active: _relaxSkips,
                onTap: () {
                  setState(() => _relaxSkips = !_relaxSkips);
                  unawaited(_loadPage(1, append: false));
                },
              ),
              _QuickActionPill(
                label: _stage == 'h3' ? '返回近期推荐' : '探索历史神贴',
                active: _stage != 'auto',
                onTap: _cycleHistoricalStage,
              ),
            ],
          ),
        ],
      ),
    );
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

    ref.listen<DesktopActionSignal?>(desktopActionSignalProvider, (_, next) {
      if (next != null) {
        _applyDesktopAction(next.kind);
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
              const XBrandIcon(size: 48, withSurfaceBadge: true),
              const SizedBox(height: 14),
              Text(
                '登录清水河畔浏览时间线',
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
      return Column(
        children: <Widget>[
          _buildSubControlBar(palette),
          const Expanded(child: XFeedSkeletonList()),
        ],
      );
    }

    if (_error != null && _items.isEmpty) {
      return Column(
        children: <Widget>[
          _buildSubControlBar(palette),
          Expanded(
            child: Center(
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
            ),
          ),
        ],
      );
    }

    if (_items.isEmpty) {
      return Column(
        children: <Widget>[
          _buildSubControlBar(palette),
          _buildRecommendedStatusCard(palette),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refreshWithAvatarProbe,
              child: ListView(
                key: PageStorageKey<String>('feed_tab_${widget.kind.cacheKey}'),
                padding: EdgeInsets.zero,
                physics: const AlwaysScrollableScrollPhysics(),
                children: <Widget>[
                  if (_exhaustionMeta?.caughtUp == true)
                    _buildCaughtUpDivider(palette)
                  else
                    SizedBox(
                      height: 280,
                      child: Center(
                        child: Text(
                          '暂无符合当前筛选条件的帖子',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final dividerIdx = _exhaustionMeta?.dividerIndex;
    final showEndCaughtUp =
        _exhaustionMeta?.caughtUp == true && !_hasMore && dividerIdx == null;

    return Column(
      children: <Widget>[
        _buildSubControlBar(palette),
        _buildRecommendedStatusCard(palette),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollUpdateNotification) {
                _handleScrollMetrics(notification.metrics);
              }
              return false;
            },
            child: RefreshIndicator(
              onRefresh: _refreshWithAvatarProbe,
              child: ListView.builder(
                key: PageStorageKey<String>('feed_tab_${widget.kind.cacheKey}'),
                controller: widget.usePrimaryScroll ? null : _scrollController,
                padding: EdgeInsets.zero,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: _items.length +
                    (_loadingMore ? 1 : 0) +
                    (showEndCaughtUp ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index >= _items.length) {
                    if (_loadingMore && index == _items.length) {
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
                    return _buildCaughtUpDivider(palette);
                  }
                  final item = _items[index];
                  final card = XStaggerReveal(
                    index: index,
                    child: XFeedCard(
                      key: _cardKeyFor(item),
                      item: item,
                      highlighted: index == _selectedIdx,
                      onLikeTap: () => _handleReaction(index, true),
                      onDislikeTap: () => _handleReaction(index, false),
                      onBookmarkTap: () => _handleBookmark(index),
                      onNotInterested: () => _handleNotInterested(index),
                    ),
                  );
                  if (dividerIdx != null && index == dividerIdx) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _buildCaughtUpDivider(palette, isInline: true),
                        card,
                      ],
                    );
                  }
                  return card;
                },
              ),
            ),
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
