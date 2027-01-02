part of 'feed_screen.dart';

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

abstract class _FeedTabPaneStateBase extends ConsumerState<_FeedTabPane>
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

  bool get _isActiveCurrentTab {
    if (widget.tabController.index != widget.tabIndex) return false;
    final route = ModalRoute.of(context);
    return route == null || route.isCurrent;
  }
}

class _FeedTabPaneState extends _FeedTabPaneStateBase
    with _FeedTabPaneActionsMixin, _FeedTabPaneViewMixin {
  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _buildFeedTabPane(context);
  }
}
