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

class _FeedTabPane extends ConsumerStatefulWidget {
  const _FeedTabPane({
    required this.kind,
    required this.tabController,
    required this.tabIndex,
    required this.filters,
    required this.mobileTopPadding,
    required this.mobileBottomPadding,
    required this.onUpdateFilters,
    required this.onExhaustionMeta,
  });

  final _FeedTabKind kind;
  final TabController tabController;
  final int tabIndex;
  final FeedFilterSelection filters;
  final double mobileTopPadding;
  final double mobileBottomPadding;
  final ValueChanged<FeedFilterSelection> onUpdateFilters;
  final ValueChanged<FeedExhaustionMeta?> onExhaustionMeta;

  @override
  ConsumerState<_FeedTabPane> createState() => _FeedTabPaneState();
}

class _FeedTabPaneState extends ConsumerState<_FeedTabPane>
    with AutomaticKeepAliveClientMixin<_FeedTabPane> {
  final ScrollController _scrollController = ScrollController();

  List<FeedCardItem> _items = const <FeedCardItem>[];
  FeedExhaustionMeta? _exhaustionMeta;
  int? _caughtUpDividerIndex;

  bool _loadingInitial = true;
  bool _refreshing = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  int _loadSeq = 0;
  String? _error;
  int _selectedIdx = -1;

  // Per-tab Web-parity sub-controls
  String _qualityWindow = '30d'; // 7d | 30d | all
  String _latestSort = 'latest'; // latest | created
  bool _unreadOnly = false;
  bool _dismissingRead = false;

  int _lastPreheatedStart = -1;
  int _lastApproxScrollIndex = 0;

  // P0-4 Web-parity viewport skip/impression tracking:
  // Only cards that become >=50% visible, dwell >=600ms, leave viewport,
  // and were NOT clicked/liked/bookmarked/not-interested are reported as skips.
  Set<int> _reportedImpressions = <int>{};
  final Set<int> _engagedThreadIds = <int>{};
  final Map<int, DateTime> _visibleCardSince = <int, DateTime>{};
  int _forYouRefreshEpoch = 0;
  final Map<int, int> _visibleCardReplies = <int, int>{};
  final Map<int, Map<String, dynamic>> _pendingSkipPayloads =
      <int, Map<String, dynamic>>{};
  final Map<int, GlobalKey> _cardKeys = <int, GlobalKey>{};
  Timer? _skipFlushTimer;
  Timer? _impressionThrottleTimer;
  DateTime? _lastImpressionSampleAt;
  FuckUestcClient? _cachedClient;
  bool _canFlushSkipsOnDispose = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    widget.tabController.addListener(_onHostTabChanged);
    unawaited(_hydrateAndLoad());
  }

  @override
  void didUpdateWidget(covariant _FeedTabPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabController != widget.tabController) {
      oldWidget.tabController.removeListener(_onHostTabChanged);
      widget.tabController.addListener(_onHostTabChanged);
    }
    if (oldWidget.kind != widget.kind) {
      _selectedIdx = -1;
      _items = const <FeedCardItem>[];
      _cardKeys.clear();
      _page = 1;
      _hasMore = true;
      _error = null;
      _exhaustionMeta = null;
      _caughtUpDividerIndex = null;
      unawaited(_hydrateAndLoad());
      return;
    }
    if (oldWidget.filters != widget.filters) {
      _selectedIdx = -1;
      unawaited(_loadPage(1, append: false));
    }
  }

  @override
  void dispose() {
    _impressionThrottleTimer?.cancel();
    _skipFlushTimer?.cancel();
    _collectAndFlushSkips(forceLeaveAll: true, fromDispose: true);
    widget.tabController.removeListener(_onHostTabChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onHostTabChanged() {
    if (widget.tabController.index != widget.tabIndex) {
      _collectAndFlushSkips(forceLeaveAll: true);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sampleViewportImpressions();
      });
    }
  }

  void _scrollToTop() {
    if (!_isActiveCurrentTab) return;
    ref.read(mobileChromeCollapseProvider).value = 0.0;
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    if (offset <= 0.5) return;
    final duration = xMotionDuration(
      context,
      const Duration(milliseconds: 260),
    );
    if (duration == Duration.zero) {
      _scrollController.jumpTo(0.0);
      return;
    }
    if (offset > 2200.0) {
      _scrollController.jumpTo(700.0);
    }
    unawaited(
      _scrollController.animateTo(
        0.0,
        duration: duration,
        curve: kEaseOut,
      ),
    );
  }

  void _scheduleThrottledImpressionSample() {
    if (!_supportsSkipImpressions || !_isActiveCurrentTab) return;
    final now = DateTime.now();
    final last = _lastImpressionSampleAt;
    if (last == null || now.difference(last).inMilliseconds >= 500) {
      _lastImpressionSampleAt = now;
      _impressionThrottleTimer?.cancel();
      _impressionThrottleTimer = null;
      _sampleViewportImpressions();
      return;
    }
    _impressionThrottleTimer ??= Timer(
      const Duration(milliseconds: 500),
      () {
        _impressionThrottleTimer = null;
        if (!mounted) return;
        _lastImpressionSampleAt = DateTime.now();
        _sampleViewportImpressions();
      },
    );
  }

  void _handleScrollMetrics(ScrollMetrics metrics, {bool isScrollEnd = false}) {
    if (!_loadingMore &&
        !_refreshing &&
        _hasMore &&
        metrics.pixels >= metrics.maxScrollExtent - 360) {
      unawaited(_loadPage(_page + 1, append: true));
    }
    if (_items.isNotEmpty) {
      final approxStart = (metrics.pixels / 170.0).floor().clamp(
            0,
            _items.length - 1,
          );
      _lastApproxScrollIndex = approxStart;
      if ((approxStart - _lastPreheatedStart).abs() >= 3) {
        _lastPreheatedStart = approxStart;
        _preheatAvatarsAround(approxStart);
      }
      if (isScrollEnd) {
        _impressionThrottleTimer?.cancel();
        _impressionThrottleTimer = null;
        _lastImpressionSampleAt = DateTime.now();
        _sampleViewportImpressions();
      } else {
        _scheduleThrottledImpressionSample();
      }
    }
  }

  void _preheatAvatarsAround(int startIndex) {
    if (!ref.read(xNetworkImagesEnabledProvider) || _items.isEmpty) return;
    final safeStart = startIndex.clamp(0, _items.length - 1);
    final end = (safeStart + 10).clamp(safeStart, _items.length);
    final windowIds = <int?>[
      for (var i = safeStart; i < end; i++) _items[i].authorId,
    ];
    ref.read(avatarPreheaterProvider).preheatWindow(
          windowIds,
          count: windowIds.length,
        );
  }

  bool get _supportsSkipImpressions =>
      widget.kind == _FeedTabKind.forYou ||
      widget.kind == _FeedTabKind.quality;

  void _sampleViewportImpressions() {
    if (!_supportsSkipImpressions || !_isActiveCurrentTab) return;
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated || session.isDemoMode) {
      _canFlushSkipsOnDispose = false;
      return;
    }
    _cachedClient = ref.read(fuckUestcClientProvider);
    _canFlushSkipsOnDispose = true;
    final viewportHeight = MediaQuery.maybeSizeOf(context)?.height ?? 0.0;
    if (viewportHeight <= 0) return;

    final now = DateTime.now();
    final currentlyVisible = <int>{};
    final winStart = (_lastApproxScrollIndex - 6).clamp(0, _items.length);
    final winEnd = (_lastApproxScrollIndex + 18).clamp(winStart, _items.length);
    for (var i = winStart; i < winEnd; i++) {
      final item = _items[i];
      final tid = item.threadId;
      if (tid <= 0 ||
          _engagedThreadIds.contains(tid) ||
          _reportedImpressions.contains(tid)) {
        continue;
      }
      final ctx = _cardKeys[tid]?.currentContext;
      final ro = ctx?.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize || !ro.attached) continue;
      final height = ro.size.height;
      if (height <= 0) continue;
      final top = ro.localToGlobal(Offset.zero).dy;
      final bottom = top + height;
      final visTop = top < 0 ? 0.0 : top;
      final visBottom = bottom > viewportHeight ? viewportHeight : bottom;
      final visibleFraction =
          visBottom > visTop ? (visBottom - visTop) / height : 0.0;
      if (visibleFraction >= 0.5) {
        currentlyVisible.add(tid);
        _visibleCardSince.putIfAbsent(tid, () => now);
        _visibleCardReplies[tid] = item.replyCount;
      }
    }

    final leftTids = _visibleCardSince.keys
        .where((tid) => !currentlyVisible.contains(tid))
        .toList(growable: false);
    for (final tid in leftTids) {
      final started = _visibleCardSince.remove(tid);
      final rc = _visibleCardReplies.remove(tid) ?? 0;
      if (started == null ||
          _engagedThreadIds.contains(tid) ||
          _reportedImpressions.contains(tid)) {
        continue;
      }
      final elapsedMs = now.difference(started).inMilliseconds;
      if (elapsedMs >= 350) {
        _pendingSkipPayloads[tid] = <String, dynamic>{
          'tid': tid,
          'weight': elapsedMs >= 1800 ? 1.0 : 0.7,
          'reply_count': rc,
        };
      }
    }
    if (_pendingSkipPayloads.isNotEmpty) {
      _scheduleSkipFlush();
    }
  }

  void _scheduleSkipFlush() {
    if (_skipFlushTimer != null) return;
    _skipFlushTimer = Timer(const Duration(seconds: 2), () {
      _skipFlushTimer = null;
      _collectAndFlushSkips(forceLeaveAll: false);
    });
  }

  void _collectAndFlushSkips({
    required bool forceLeaveAll,
    bool fromDispose = false,
  }) {
    if (!_supportsSkipImpressions) return;
    FuckUestcClient? client = _cachedClient;
    if (!fromDispose && mounted) {
      final session = ref.read(authSessionProvider);
      if (!session.isAuthenticated || session.isDemoMode) {
        _canFlushSkipsOnDispose = false;
        return;
      }
      client = ref.read(fuckUestcClientProvider);
      _cachedClient = client;
      _canFlushSkipsOnDispose = true;
    } else if (!_canFlushSkipsOnDispose) {
      return;
    }
    final activeClient = client;
    if (activeClient == null) return;

    if (forceLeaveAll && _visibleCardSince.isNotEmpty) {
      final now = DateTime.now();
      for (final entry in _visibleCardSince.entries) {
        final tid = entry.key;
        final rc = _visibleCardReplies[tid] ?? 0;
        if (_engagedThreadIds.contains(tid) ||
            _reportedImpressions.contains(tid)) {
          continue;
        }
        final elapsedMs = now.difference(entry.value).inMilliseconds;
        if (elapsedMs >= 350) {
          _pendingSkipPayloads[tid] = <String, dynamic>{
            'tid': tid,
            'weight': elapsedMs >= 1800 ? 1.0 : 0.7,
            'reply_count': rc,
          };
        }
      }
      _visibleCardSince.clear();
      _visibleCardReplies.clear();
    }

    if (_pendingSkipPayloads.isEmpty) return;
    final batchEntries = _pendingSkipPayloads.entries
        .where((e) =>
            !_engagedThreadIds.contains(e.key) &&
            !_reportedImpressions.contains(e.key))
        .take(50)
        .toList(growable: false);
    for (final e in batchEntries) {
      _pendingSkipPayloads.remove(e.key);
    }
    if (batchEntries.isEmpty) return;

    final batch = batchEntries.map((e) => e.value).toList(growable: false);
    final tids = batchEntries.map((e) => e.key).toList(growable: false);
    final generationReported = _reportedImpressions;
    unawaited(
      activeClient.sendFeedImpressions(batch).then((_) {
        generationReported.addAll(tids);
      }).catchError((_) {
        // Keep unreported on transient failure so valid skips are not lost.
      }),
    );
  }

  bool get _isDefaultUnfiltered {
    return !widget.filters.hasAnyCustomFilter &&
        !_unreadOnly &&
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
    _collectAndFlushSkips(forceLeaveAll: true);
    if (widget.kind == _FeedTabKind.forYou) {
      _forYouRefreshEpoch++;
    }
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
    final reqSeq = ++_loadSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted || _loadSeq != reqSeq) return;
      final demoItems = DemoFixtures.feedCards;
      final demoMeta = widget.kind == _FeedTabKind.forYou
          ? const FeedExhaustionMeta(
              caughtUp: true,
              hiddenReadCount: 3,
              demotedSkipCount: 2,
              primaryCount: 3,
            )
          : null;
      setState(() {
        _items = demoItems;
        _page = 1;
        _hasMore = false;
        _loadingInitial = false;
        _loadingMore = false;
        _error = null;
        _exhaustionMeta = demoMeta;
        _caughtUpDividerIndex = demoMeta?.dividerIndex;
      });
      widget.onExhaustionMeta(demoMeta);
      return;
    }

    if (!session.isAuthenticated) {
      if (!mounted || _loadSeq != reqSeq) return;
      _cardKeys.clear();
      setState(() {
        _items = const <FeedCardItem>[];
        _page = 1;
        _loadingInitial = false;
        _refreshing = false;
        _loadingMore = false;
        _hasMore = false;
        _exhaustionMeta = null;
        _caughtUpDividerIndex = null;
      });
      return;
    }

    if (append) {
      if (_refreshing) return;
      setState(() => _loadingMore = true);
    } else {
      _refreshing = true;
      if (_items.isEmpty) {
        setState(() {
          _loadingInitial = true;
          _error = null;
        });
      }
    }

    try {
      final client = ref.read(fuckUestcClientProvider);
      final f = widget.filters;
      final FeedPageResponse resp = switch (widget.kind) {
        _FeedTabKind.forYou => await client.fetchForYouFeed(
            page: page,
            topic: f.topic,
            hideMask: f.hideMask,
            guardMask: f.guardMask,
            lens: f.lens,
            showRead: f.showRead ? true : null,
            relaxSkips: f.relaxSkips ? true : null,
            stage: f.stage != 'auto' ? f.stage : null,
            refreshEpoch:
                (page == 1 && _forYouRefreshEpoch > 0)
                    ? _forYouRefreshEpoch
                    : null,
          ),
        _FeedTabKind.following => await client.fetchFollowingFeed(
            page: page,
            sort: _latestSort,
            topic: f.topic,
            unreadOnly: _unreadOnly ? true : null,
            hideMask: f.hideMask,
            guardMask: f.guardMask,
            lens: f.lens,
          ),
        _FeedTabKind.latest => await client.fetchLatestFeed(
            page: page,
            sort: _latestSort,
            topic: f.topic,
            unreadOnly: _unreadOnly ? true : null,
            hideMask: f.hideMask,
            guardMask: f.guardMask,
            lens: f.lens,
          ),
        _FeedTabKind.quality => await client.fetchQualityFeed(
            page: page,
            topic: f.topic,
            window: _qualityWindow,
            hideMask: f.hideMask,
            guardMask: f.guardMask,
            lens: f.lens,
            showRead: f.showRead ? true : null,
            relaxSkips: f.relaxSkips ? true : null,
            stage: f.stage != 'auto' ? f.stage : null,
          ),
      };

      if (!mounted || _loadSeq != reqSeq) return;
      if (!append) {
        _collectAndFlushSkips(forceLeaveAll: true);
        ref.read(mobileChromeCollapseProvider).value = 0.0;
        _visibleCardSince.clear();
        _visibleCardReplies.clear();
        _reportedImpressions = <int>{};
        if (_engagedThreadIds.length > 400) {
          _engagedThreadIds.clear();
        }
      }
      final startIdx = append ? _items.length : 0;
      final merged = append
          ? <FeedCardItem>[..._items, ...resp.items]
          : resp.items;
      final liveTids = merged.map((e) => e.threadId).toSet();
      _cardKeys.removeWhere((tid, _) => !liveTids.contains(tid));
      // P1-03: Backend `divider_index` is page-relative (`div_int - page_start`),
      // so offset by `startIdx` when appending page 2+ to place the caught-up
      // divider accurately in the global merged list.
      final relDiv = resp.exhaustionMeta?.dividerIndex;
      final nextDividerIdx = append
          ? (_caughtUpDividerIndex ??
              (relDiv != null ? startIdx + relDiv : null))
          : relDiv;
      setState(() {
        _items = merged;
        _page = resp.page;
        _hasMore = resp.hasMore;
        _exhaustionMeta = resp.exhaustionMeta;
        _caughtUpDividerIndex = nextDividerIdx;
        _loadingInitial = false;
        _refreshing = false;
        _loadingMore = false;
        _error = null;
      });
      widget.onExhaustionMeta(resp.exhaustionMeta);
      _preheatAvatarsAround(startIdx);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sampleViewportImpressions();
      });
      if (!append && _isDefaultUnfiltered) {
        unawaited(
          ref
              .read(localStoreProvider)
              .writeFeedCache(widget.kind.cacheKey, resp.items),
        );
      }
    } on FuckUestcApiException catch (err) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _loadingInitial = false;
        _loadingMore = false;
        _error = err.message;
      });
    } catch (_) {
      if (!mounted || _loadSeq != reqSeq) return;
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
    final nextStage = switch (widget.filters.stage) {
      'auto' => _exhaustionMeta?.nextStage ?? 'h1',
      'h1' => 'h2',
      'h2' => 'h3',
      _ => 'auto',
    };
    widget.onUpdateFilters(widget.filters.copyWith(stage: nextStage));
  }

  void _updateItemByThreadId(
    int threadId,
    FeedCardItem Function(FeedCardItem current) updater,
  ) {
    final idx = _items.indexWhere((e) => e.threadId == threadId);
    if (idx < 0) return;
    final copy = List<FeedCardItem>.from(_items);
    copy[idx] = updater(copy[idx]);
    setState(() => _items = copy);
  }

  Future<void> _handleReaction(
    int index,
    bool support, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];
    final tid = item.threadId;
    _engagedThreadIds.add(tid);
    final postId = int.tryParse(item.opPostId ?? '') ?? 0;
    if (postId <= 0) {
      if (mounted) {
        await context.push('/thread/$tid');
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
      threadId: tid,
      postId: postId,
      support: support,
      current: currentSnap,
      fuckuestcUserId: session.bootstrap?.user.id,
      boundBbsUid: session.boundBbsUid,
      bindingId: session.bbsBinding?.id,
      boundBbsUsername: session.boundBbsUsername,
      allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
      allowServerFallback: session.hasServerHepanFallback,
      onOptimistic: (opt) {
        if (!mounted) return;
        _updateItemByThreadId(
          tid,
          (cur) => cur.copyWith(
            userReaction: opt.reaction,
            clearUserReaction: opt.reaction == null,
            supportCount: opt.supportCount,
            opposeCount: opt.opposeCount,
          ),
        );
      },
      onRollback: (restored) {
        if (!mounted) return;
        _updateItemByThreadId(
          tid,
          (cur) => cur.copyWith(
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
        _updateItemByThreadId(
          tid,
          (cur) => cur.copyWith(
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
            final retryIdx = _items.indexWhere((e) => e.threadId == tid);
            if (retryIdx >= 0) {
              await _handleReaction(
                retryIdx,
                support,
                allowDirectOnlyOnMismatch: true,
              );
            }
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
    final tid = item.threadId;
    final prevVal = item.bookmarked;
    final nextVal = !prevVal;
    _engagedThreadIds.add(tid);
    _updateItemByThreadId(tid, (cur) => cur.copyWith(bookmarked: nextVal));
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已添加到收藏（演示）' : '已取消收藏（演示）',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(threadId: tid);
      if (mounted) {
        _updateItemByThreadId(
          tid,
          (cur) => cur.copyWith(bookmarked: serverVal),
        );
      }
    } catch (_) {
      if (mounted) {
        _updateItemByThreadId(tid, (cur) => cur.copyWith(bookmarked: prevVal));
        ref.read(xToastProvider.notifier).show(
              '收藏操作失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _handleNotInterested(int index) async {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];
    final tid = item.threadId;
    _engagedThreadIds.add(tid);
    final next = List<FeedCardItem>.from(_items)..removeAt(index);
    setState(() => _items = next);
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show('已减少此类内容推荐');
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).markNotInterested(
            threadId: tid,
            replyCount: item.replyCount,
          );
      if (mounted) {
        ref.read(xToastProvider.notifier).show('已减少此类内容推荐');
      }
    } catch (_) {
      if (mounted && !_items.any((e) => e.threadId == tid)) {
        final restored = List<FeedCardItem>.from(_items);
        final insertAt = index.clamp(0, restored.length);
        restored.insert(insertAt, item);
        setState(() => _items = restored);
        ref.read(xToastProvider.notifier).show(
              '提交不感兴趣失败，已恢复卡片，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  GlobalKey _cardKeyFor(FeedCardItem item) => _cardKeys.putIfAbsent(
        item.threadId,
        () => GlobalKey(
          debugLabel: 'feed_${widget.kind.cacheKey}_${item.threadId}',
        ),
      );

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

  void _openThreadAt(int index) {
    if (index < 0 || index >= _items.length) return;
    final item = _items[index];
    _engagedThreadIds.add(item.threadId);
    unawaited(context.push('/thread/${item.threadId}'));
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
        _openThreadAt(idx);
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
        width: double.infinity,
        alignment: Alignment.centerLeft,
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

  Widget _buildCaughtUpDivider(XPalette palette, {bool isInline = false}) {
    final meta = _exhaustionMeta;
    final f = widget.filters;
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
                label: f.showRead ? '恢复隐藏已读' : '临时显示已读',
                active: f.showRead,
                onTap: () => widget.onUpdateFilters(
                  f.copyWith(showRead: !f.showRead),
                ),
              ),
              _QuickActionPill(
                label: f.relaxSkips ? '恢复划过降权' : '放宽划过',
                active: f.relaxSkips,
                onTap: () => widget.onUpdateFilters(
                  f.copyWith(relaxSkips: !f.relaxSkips),
                ),
              ),
              _QuickActionPill(
                label: f.stage == 'h3' ? '返回近期推荐' : '探索历史神贴',
                active: f.stage != 'auto',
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

    ref.listen<int>(homeScrollToTopSignalProvider, (_, __) {
      _scrollToTop();
    });

    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_loadPage(1, append: false));
      }
    });

    // Clear unread reply badge ONLY after ThreadScreen confirms a genuine load
    // & read-progress sync (prevents clearing badges on offline/failed loads).
    ref.listen<({int threadId, int lastFloor, int seq})?>(
      threadReadSyncedProvider,
      (_, next) {
        if (next == null) return;
        _updateItemByThreadId(next.threadId, (cur) {
          final rp = cur.readProgress;
          if (rp == null && cur.latestPostAt == null) return cur;
          final nextFloor = (rp != null && rp.lastFloor > next.lastFloor)
              ? rp.lastFloor
              : next.lastFloor;
          return cur.copyWith(
            readProgress: (rp ?? ReadProgressInfo(lastFloor: nextFloor))
                .copyWith(
              lastFloor: nextFloor,
              unreadReplies: 0,
              lastReadTs: cur.latestPostAt,
            ),
          );
        });
      },
    );

    final isMobileOverlay = widget.mobileTopPadding > 0.0;
    final listPadding = EdgeInsets.only(
      top: widget.mobileTopPadding,
      bottom: widget.mobileBottomPadding,
    );
    final hasSubControlBar = widget.kind == _FeedTabKind.quality ||
        widget.kind == _FeedTabKind.latest ||
        widget.kind == _FeedTabKind.following;

    if (!session.canBrowse && _items.isEmpty) {
      return Padding(
        padding: listPadding,
        child: Center(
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
                      onPressed: () => ref
                          .read(authSessionProvider.notifier)
                          .enterDemoMode(),
                      child: const Text('离线演示预览'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_loadingInitial && _items.isEmpty) {
      return Padding(
        padding: listPadding,
        child: Column(
          children: <Widget>[
            _buildSubControlBar(palette),
            const Expanded(child: XFeedSkeletonList()),
          ],
        ),
      );
    }

    if (_error != null && _items.isEmpty) {
      return Padding(
        padding: listPadding,
        child: Column(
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
        ),
      );
    }

    if (_items.isEmpty) {
      return Column(
        children: <Widget>[
          if (!isMobileOverlay) _buildSubControlBar(palette),
          Expanded(
            child: RefreshIndicator(
              edgeOffset: widget.mobileTopPadding,
              onRefresh: _refreshWithAvatarProbe,
              child: ListView(
                key: PageStorageKey<String>('feed_tab_${widget.kind.cacheKey}'),
                controller: _scrollController,
                padding: listPadding,
                physics: const AlwaysScrollableScrollPhysics(),
                children: <Widget>[
                  if (isMobileOverlay && hasSubControlBar)
                    _buildSubControlBar(palette),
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

    final dividerIdx = _caughtUpDividerIndex;
    final showEndCaughtUp =
        (_exhaustionMeta?.caughtUp == true && !_hasMore && dividerIdx == null) ||
            (dividerIdx != null && dividerIdx == _items.length);
    final leadingHeaderCount = (isMobileOverlay && hasSubControlBar) ? 1 : 0;

    return Column(
      children: <Widget>[
        if (!isMobileOverlay) _buildSubControlBar(palette),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              // P1-02: Ignore nested horizontal PageView media carousels so
              // swiping images never triggers feed pagination or corrupts
              // viewport impression/preheat indices.
              if (notification.depth != 0 ||
                  notification.metrics.axis != Axis.vertical) {
                return false;
              }
              if (notification is ScrollUpdateNotification) {
                _handleScrollMetrics(notification.metrics);
              } else if (notification is ScrollEndNotification) {
                _handleScrollMetrics(notification.metrics, isScrollEnd: true);
              }
              return false;
            },
            child: RefreshIndicator(
              edgeOffset: widget.mobileTopPadding,
              onRefresh: _refreshWithAvatarProbe,
              child: ListView.builder(
                key: PageStorageKey<String>('feed_tab_${widget.kind.cacheKey}'),
                controller: _scrollController,
                padding: listPadding,
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: leadingHeaderCount +
                    _items.length +
                    (_loadingMore ? 1 : 0) +
                    (showEndCaughtUp ? 1 : 0),
                itemBuilder: (context, rawIndex) {
                  if (leadingHeaderCount > 0 && rawIndex == 0) {
                    return _buildSubControlBar(palette);
                  }
                  final index = rawIndex - leadingHeaderCount;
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
                  final card = XFeedCard(
                    key: _cardKeyFor(item),
                    item: item,
                    highlighted: index == _selectedIdx,
                    onTap: () => _openThreadAt(index),
                    onLikeTap: () => _handleReaction(index, true),
                    onDislikeTap: () => _handleReaction(index, false),
                    onBookmarkTap: () => _handleBookmark(index),
                    onNotInterested: () => _handleNotInterested(index),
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
