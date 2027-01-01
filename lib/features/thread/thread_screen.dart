import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../core/network/thread_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_bbcode_view.dart';
import '../../shared/widgets/x_lightbox.dart';
import '../../shared/widgets/x_media_grid.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_share_sheet.dart';
import '../../shared/widgets/x_toast.dart';
import 'thread_widgets.dart';

/// X Conversation Thread screen with full Web parity:
/// - Clean X 5-slot OP action bar (`回复`, `赞`, `踩`, `收藏`, `分享`) with
///   secondary actions tucked in the flush-right `···` menu
/// - Combinable borderless sort tabs (`正序` / `热门` / `倒序`) + tonal filter
///   capsules (`只看楼主` / `只看 TA` / `只看有图` / `精华摘要`)
/// - Compact collapsible Topic Map, in-thread search (local highlight + full
///   thread `/api/search?thread_id=`), `#楼层 / YYYY-MM-DD` cross-page locate
///   (BUG-6) with restrained 1.2s highlight pulse
/// - Multi-floor collage mode (`多选楼层拼图`) generating rich-media PNGs
/// - Authenticated non-image attachment downloads on ALL floors (BUG-5)
/// - Edit revisions viewer & collapsible muted-author placeholders
/// - Enhanced borderless reply composer with emoji picker, format shortcuts,
///   and explicit `本机直连` vs `云端河畔代发` channel badge
class ThreadScreen extends ConsumerStatefulWidget {
  const ThreadScreen({
    super.key,
    required this.threadId,
    this.initialPage = 1,
    this.highlightPid,
    this.targetFloor,
    this.initialDetail,
  });

  final int threadId;
  final int initialPage;
  final String? highlightPid;
  final int? targetFloor;

  /// Optional pre-loaded detail (used by widget tests or warm handoff).
  final ThreadDetailResponse? initialDetail;

  @override
  ConsumerState<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends ConsumerState<ThreadScreen>
    with WidgetsBindingObserver {
  static const int _maxMultiSelectFloors = 18;

  final TextEditingController _replyController = TextEditingController();
  final FocusNode _replyFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  final Map<String, GlobalKey> _floorKeys = <String, GlobalKey>{};
  final Set<String> _expandedMutedPids = <String>{};

  ThreadDetailResponse? _detail;
  bool _loading = true;
  bool _liveRefreshing = false;
  bool _hasLiveOverlay = false;
  bool _sendingReply = false;
  bool _isAnonymous = false;
  bool _composerExpanded = false;
  bool _replyEmojiPanelOpen = false;
  bool _keyboardWasVisible = false;
  String? _error;
  late int _page;
  ThreadFilterState _filter = const ThreadFilterState();
  PostItem? _replyTarget;

  // BUG-6 highlight & scroll state
  String? _activeHighlightPid;
  int? _activeHighlightFloor;
  bool _pulseHighlighted = false;
  Timer? _pulseTimer;

  // In-thread search state
  bool _searchVisible = false;
  String _searchQuery = '';
  int _activeLocalMatchIndex = 0;
  bool _searchingRemote = false;
  bool _remoteSearchHasMore = false;
  List<SearchHit> _remoteSearchHits = const <SearchHit>[];

  // Request generation & viewport read-watermark tracking (P0-2 / P1-4 / P1-5)
  int _loadSeq = 0;
  int _searchSeq = 0;
  int _highestViewedFloor = 0;
  int _highestViewedPage = 1;
  int _lastSyncedFloor = 0;
  int _lastSyncedPage = 0;
  Timer? _readSyncTimer;
  Timer? _scrollMeasureThrottleTimer;
  DateTime? _lastScrollMeasureAt;
  int _readSignalSeq = 0;
  FuckUestcClient? _cachedClient;
  bool _canFlushOnDispose = false;

  // Multi-select collage state
  bool _multiSelectMode = false;
  final Map<String, PostItem> _selectedPosts = <String, PostItem>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _page = widget.initialPage;
    _activeHighlightPid = widget.highlightPid;
    _activeHighlightFloor = widget.targetFloor;
    _scrollController.addListener(_onThreadScroll);

    if (widget.initialDetail != null) {
      _detail = widget.initialDetail;
      _loading = false;
      if (_hasPendingTarget) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToHighlightedFloor();
        });
      }
    } else if (_hasPendingTarget) {
      unawaited(
        _locateAndLoad(
          floor: widget.targetFloor,
          pid: widget.highlightPid,
        ),
      );
    } else {
      unawaited(_loadThread(page: _page));
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    final view = View.maybeOf(context);
    final bottomInset = view != null
        ? view.viewInsets.bottom / view.devicePixelRatio
        : 0.0;
    // Latch keyboard-open across multi-frame Android IME animations
    // (e.g. 300 -> 150 -> 60 -> 10 -> 0) so dismissing via OS Back/hide always
    // clears Flutter's FocusNode and prevents zombie keyboard resurrection.
    if (bottomInset > 80.0) {
      _keyboardWasVisible = true;
      return;
    }
    if (_keyboardWasVisible && bottomInset < 20.0) {
      _keyboardWasVisible = false;
      if (_replyFocusNode.hasFocus) {
        _replyFocusNode.unfocus();
        if (!_replyEmojiPanelOpen && _composerExpanded) {
          setState(() => _composerExpanded = false);
        }
      }
    }
  }

  void _expandComposer({PostItem? quoteTarget}) {
    if (_searchVisible) {
      _closeInThreadSearch();
    }
    setState(() {
      if (quoteTarget != null) {
        _replyTarget = quoteTarget;
      }
      _composerExpanded = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _composerExpanded && !_replyEmojiPanelOpen) {
        _replyFocusNode.requestFocus();
      }
    });
  }

  void _collapseComposer() {
    _keyboardWasVisible = false;
    _replyFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    if (_composerExpanded || _replyEmojiPanelOpen) {
      setState(() {
        _composerExpanded = false;
        _replyEmojiPanelOpen = false;
      });
    }
  }

  void _closeInThreadSearch() {
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    if (_searchVisible) {
      setState(() {
        _searchVisible = false;
        _searchQuery = '';
        _searchController.clear();
        _remoteSearchHits = const <SearchHit>[];
        _remoteSearchHasMore = false;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollMeasureThrottleTimer?.cancel();
    _readSyncTimer?.cancel();
    _flushPendingReadWatermarkOnExit();
    _pulseTimer?.cancel();
    _scrollController.removeListener(_onThreadScroll);
    _replyController.dispose();
    _replyFocusNode.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onThreadScroll() {
    final now = DateTime.now();
    final last = _lastScrollMeasureAt;
    if (last == null || now.difference(last).inMilliseconds >= 200) {
      _lastScrollMeasureAt = now;
      _scrollMeasureThrottleTimer?.cancel();
      _scrollMeasureThrottleTimer = null;
      _measureVisibleFloors();
      return;
    }
    _scrollMeasureThrottleTimer ??= Timer(
      const Duration(milliseconds: 200),
      () {
        _scrollMeasureThrottleTimer = null;
        if (!mounted) return;
        _lastScrollMeasureAt = DateTime.now();
        _measureVisibleFloors();
      },
    );
  }

  void _measureVisibleFloors() {
    final detail = _detail;
    if (detail == null || !_filter.isDefault || detail.posts.isEmpty) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final viewportHeight = MediaQuery.maybeSizeOf(context)?.height ?? 800.0;

    var visibleMaxFloor = 0;
    for (final post in detail.posts) {
      final ctx = _floorKeys[post.sourcePostId]?.currentContext;
      final ro = ctx?.findRenderObject();
      if (ro is RenderBox && ro.hasSize && ro.attached) {
        final top = ro.localToGlobal(Offset.zero).dy;
        if (top <= viewportHeight - 60.0 && post.sequenceNo > visibleMaxFloor) {
          visibleMaxFloor = post.sequenceNo;
        }
      }
    }

    if (visibleMaxFloor <= 0) {
      final minFloor = detail.posts.first.sequenceNo;
      final maxFloor = detail.posts.last.sequenceNo;
      final totalExtent = pos.maxScrollExtent + pos.viewportDimension;
      final ratio = totalExtent > 0
          ? ((pos.pixels + pos.viewportDimension) / totalExtent).clamp(0.0, 1.0)
          : 1.0;
      visibleMaxFloor =
          (minFloor + ((maxFloor - minFloor) * ratio)).round().clamp(
                minFloor,
                maxFloor,
              );
    }

    if (visibleMaxFloor > _highestViewedFloor) {
      _highestViewedFloor = visibleMaxFloor;
      _highestViewedPage = detail.page;
      _scheduleReadWatermarkSync(detail);
    }
  }

  void _scheduleReadWatermarkSync(ThreadDetailResponse detail) {
    if (_readSyncTimer != null) return;
    _readSyncTimer = Timer(const Duration(milliseconds: 800), () {
      _readSyncTimer = null;
      if (!mounted) return;
      final latestDetail = _detail;
      if (latestDetail == null || !_filter.isDefault) return;
      if (_highestViewedFloor > _lastSyncedFloor ||
          (_highestViewedFloor == _lastSyncedFloor &&
              _highestViewedPage > _lastSyncedPage)) {
        unawaited(
          _syncReadWatermark(
            detail: latestDetail,
            floor: _highestViewedFloor,
            page: _highestViewedPage,
          ),
        );
      }
    });
  }

  void _flushPendingReadWatermarkOnExit() {
    final detail = _detail;
    final client = _cachedClient;
    if (detail == null ||
        client == null ||
        !_canFlushOnDispose ||
        !_filter.isDefault ||
        detail.posts.isEmpty) {
      return;
    }
    if (_highestViewedFloor <= _lastSyncedFloor) return;
    final floorToSend = _highestViewedFloor;
    final pageToSend = _highestViewedPage > 0 ? _highestViewedPage : detail.page;
    final payload = _buildReadProgressParams(detail, floorToSend);
    unawaited(
      client
          .syncReadProgress(
            threadId: widget.threadId,
            lastFloor: floorToSend,
            lastPage: pageToSend,
            lastReadTs: payload.lastReadTs,
            totalPosts: payload.totalPosts,
            lastReadReplyCount: payload.lastReadReplyCount,
            updatedAt: payload.updatedAt,
          )
          .catchError((_) => 0),
    );
  }

  ({int lastReadTs, int totalPosts, int lastReadReplyCount, int updatedAt})
      _buildReadProgressParams(ThreadDetailResponse detail, int floor) {
    final maxPostTs = detail.posts
        .map((p) => p.postedAt ?? 0)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final nowSec = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final threadLatestTs = detail.thread.latestPostAt ?? 0;
    final threadCreatedTs = detail.thread.createdAt ?? 0;
    var effectiveLatestTs = threadLatestTs;
    if (maxPostTs > effectiveLatestTs) effectiveLatestTs = maxPostTs;
    if (threadCreatedTs > effectiveLatestTs) {
      effectiveLatestTs = threadCreatedTs;
    }
    final archivedReplies = detail.totalPosts > 1 ? detail.totalPosts - 1 : 0;
    final effectiveReplyCount = detail.thread.replyCount > archivedReplies
        ? detail.thread.replyCount
        : archivedReplies;
    final effectiveTotalPosts = detail.totalPosts > effectiveReplyCount + 1
        ? detail.totalPosts
        : effectiveReplyCount + 1;
    return (
      lastReadTs: effectiveLatestTs > 0 ? effectiveLatestTs : nowSec,
      totalPosts: effectiveTotalPosts,
      lastReadReplyCount: effectiveReplyCount,
      updatedAt: nowSec,
    );
  }

  Future<void> _syncReadWatermark({
    required ThreadDetailResponse detail,
    required int floor,
    required int page,
  }) async {
    final session = ref.read(authSessionProvider);
    if (!_filter.isDefault || session.isDemoMode || !session.isAuthenticated) {
      return;
    }
    final client = ref.read(fuckUestcClientProvider);
    _cachedClient = client;
    _canFlushOnDispose = true;
    final targetFloor = floor > 0 ? floor : 1;
    final targetPage = page > 0 ? page : detail.page;
    final payload = _buildReadProgressParams(detail, targetFloor);
    try {
      final accepted = await client.syncReadProgress(
        threadId: widget.threadId,
        lastFloor: targetFloor,
        lastPage: targetPage,
        lastReadTs: payload.lastReadTs,
        totalPosts: payload.totalPosts,
        lastReadReplyCount: payload.lastReadReplyCount,
        updatedAt: payload.updatedAt,
      );
      if (accepted > 0) {
        if (targetFloor > _lastSyncedFloor) {
          _lastSyncedFloor = targetFloor;
          _lastSyncedPage = targetPage;
        }
        if (mounted) {
          ref.read(threadReadSyncedProvider.notifier).state = (
            threadId: widget.threadId,
            lastFloor: _lastSyncedFloor,
            seq: ++_readSignalSeq,
          );
        }
      }
    } catch (_) {
      // Non-fatal: keep _lastSyncedFloor unadvanced so next scroll/exit retries.
    }
  }

  bool get _hasPendingTarget =>
      (_activeHighlightFloor != null && _activeHighlightFloor! > 0) ||
      (_activeHighlightPid != null && _activeHighlightPid!.trim().isNotEmpty);

  GlobalKey _keyForFloor(String sourcePostId) {
    return _floorKeys.putIfAbsent(
      sourcePostId,
      () => GlobalKey(debugLabel: 'floor_$sourcePostId'),
    );
  }

  Future<void> _locateAndLoad({
    int? floor,
    String? pid,
    String? date,
  }) async {
    final navSeq = ++_loadSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      await _loadThread(page: 1, scrollToTarget: true, reuseSeq: navSeq);
      return;
    }

    setState(() {
      _loading = _detail == null;
      _error = null;
    });

    int resolvedPage = _page;
    int? resolvedFloor;
    String? resolvedPid;
    final readingPrefs =
        await ref.read(readingPreferencesProvider.notifier).ensureLoaded();
    if (!mounted || _loadSeq != navSeq) return;
    final postsPerPage = readingPrefs.postsPerPage;
    var fellBackToAll = false;
    var located = false;

    try {
      final loc = await ref.read(fuckUestcClientProvider).locateThreadFloor(
            widget.threadId,
            floor: floor,
            pid: pid,
            date: date,
            filter: _filter,
            pageSize: postsPerPage,
          );
      if (!mounted || _loadSeq != navSeq) return;
      if (loc.found) {
        located = true;
        resolvedPage = loc.page;
        resolvedFloor = loc.floor ?? floor;
        resolvedPid = loc.sourcePostId ?? pid;
        fellBackToAll = loc.fellBack;
      }
    } catch (_) {
      // Fall back to loading the requested/current page if locate fails.
    }

    if (!mounted || _loadSeq != navSeq) return;
    if (!located && (floor != null || (pid ?? '').isNotEmpty)) {
      ref.read(xToastProvider.notifier).show('未找到目标楼层，已停留在当前页');
    }
    if (fellBackToAll && !_filter.isDefault) {
      setState(() => _filter = const ThreadFilterState());
      ref.read(xToastProvider.notifier).show(
            '目标楼层不在当前筛选内，已切回全部楼层',
          );
    }
    _activeHighlightFloor = located ? resolvedFloor : null;
    _activeHighlightPid = located ? resolvedPid : null;
    await _loadThread(
      page: resolvedPage,
      scrollToTarget: located,
      reuseSeq: navSeq,
    );
  }

  Future<void> _loadThread({
    required int page,
    bool scrollToTarget = false,
    bool scrollToTop = false,
    bool refreshLive = false,
    int? reuseSeq,
  }) async {
    final reqSeq = reuseSeq ?? ++_loadSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _detail = DemoFixtures.threadDetail(widget.threadId);
        _page = 1;
        _loading = false;
        _error = null;
      });
      if (scrollToTarget) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToHighlightedFloor();
        });
      }
      return;
    }

    setState(() {
      _loading = _detail == null;
      _error = null;
    });

    try {
      final readingPrefs =
          await ref.read(readingPreferencesProvider.notifier).ensureLoaded();
      if (!mounted || _loadSeq != reqSeq) return;
      final postsPerPage = readingPrefs.postsPerPage;
      if (_filter.isDefault && postsPerPage == 20) {
        final cached = await ref
            .read(localStoreProvider)
            .readThreadCache(widget.threadId, page);
        if (mounted &&
            _loadSeq == reqSeq &&
            cached != null &&
            _detail == null) {
          setState(() {
            _detail = cached;
            _loading = false;
          });
        }
      }

      final detail = await ref
          .read(fuckUestcClientProvider)
          .fetchThreadDetailFiltered(
            widget.threadId,
            filter: _filter,
            page: page,
            pageSize: postsPerPage,
          );
      if (!mounted || _loadSeq != reqSeq) return;
      final livePids = detail.posts.map((p) => p.sourcePostId).toSet();
      _floorKeys.removeWhere((k, _) => !livePids.contains(k));
      setState(() {
        _detail = detail;
        _page = detail.page;
        _loading = false;
        _error = null;
      });

      if (_filter.isDefault && postsPerPage == 20) {
        unawaited(
          ref
              .read(localStoreProvider)
              .writeThreadCache(widget.threadId, page, detail),
        );
      }

      if (_filter.isDefault &&
          !ref.read(authSessionProvider).isDemoMode &&
          detail.posts.isNotEmpty) {
        // P2-04: Only commit highlight floor when that floor actually exists in
        // the fetched page; never write non-existent floors to read progress.
        final matchedTarget = _activeHighlightFloor != null &&
                _activeHighlightFloor! > 0 &&
                detail.posts.any((p) => p.sequenceNo == _activeHighlightFloor)
            ? _activeHighlightFloor!
            : detail.posts.first.sequenceNo;
        if (matchedTarget > _highestViewedFloor) {
          _highestViewedFloor = matchedTarget;
          _highestViewedPage = detail.page;
        }
        unawaited(
          _syncReadWatermark(
            detail: detail,
            floor: _highestViewedFloor,
            page: _highestViewedPage,
          ),
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _onThreadScroll();
        });
      }

      if (scrollToTarget && _hasPendingTarget) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollToHighlightedFloor();
        });
      } else if (scrollToTop) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients) {
            _scrollController.jumpTo(0);
          }
        });
      }

      if (_filter.isDefault &&
          ref.read(authSessionProvider).hepanSession != null) {
        unawaited(_overlayLiveHepanPage(forceRefresh: refreshLive));
      }
    } on FuckUestcApiException catch (err) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _loading = false;
        _error = err.message;
      });
    } catch (_) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _loading = false;
        _error = '加载帖子失败，请检查网络连接。';
      });
    }
  }

  void _scrollToHighlightedFloor({int attempt = 0}) {
    if (!mounted) return;
    final detail = _detail;
    if (detail == null) return;

    PostItem? target;
    if ((_activeHighlightPid ?? '').isNotEmpty) {
      target = detail.posts
          .where((p) => p.sourcePostId == _activeHighlightPid)
          .firstOrNull;
    }
    if (target == null && _activeHighlightFloor != null) {
      target = detail.posts
          .where((p) => p.sequenceNo == _activeHighlightFloor)
          .firstOrNull;
    }
    if (target == null) return;

    final key = _floorKeys[target.sourcePostId];
    final targetCtx = key?.currentContext;
    if (targetCtx != null) {
      unawaited(
        Scrollable.ensureVisible(
          targetCtx,
          duration: xMotionDuration(
            context,
            const Duration(milliseconds: 300),
          ),
          curve: kEaseOut,
          alignment: 0.12,
        ),
      );
      _triggerHighlightPulse(target.sourcePostId, target.sequenceNo);
      return;
    }

    // Target floor is currently off-screen in the lazy SliverList: jump near
    // its estimated scroll offset so SliverList mounts it, then align cleanly.
    if (attempt < 2 && _scrollController.hasClients && detail.posts.length > 1) {
      final idx = detail.posts.indexOf(target);
      if (idx > 0) {
        final fraction = (idx / (detail.posts.length - 1)).clamp(0.0, 1.0);
        final maxExtent = _scrollController.position.maxScrollExtent;
        if (maxExtent > 0) {
          _scrollController.jumpTo(
            (maxExtent * fraction).clamp(0.0, maxExtent),
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _scrollToHighlightedFloor(attempt: attempt + 1);
          });
          return;
        }
      }
    }
    _triggerHighlightPulse(target.sourcePostId, target.sequenceNo);
  }

  void _triggerHighlightPulse(String pid, int floor) {
    _pulseTimer?.cancel();
    setState(() {
      _activeHighlightPid = pid;
      _activeHighlightFloor = floor;
      _pulseHighlighted = true;
    });
    _pulseTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) {
        setState(() => _pulseHighlighted = false);
      }
    });
  }

  Future<void> _jumpToTarget({
    int? threadId,
    int? floor,
    String? pid,
    String? date,
  }) async {
    if (threadId != null && threadId > 0 && threadId != widget.threadId) {
      final target = ThreadJumpTarget(
        threadId: threadId,
        floor: floor,
        pid: pid,
      );
      if (mounted) {
        await context.push(target.toAppRoute());
      }
      return;
    }

    // Check if the target floor is already loaded on the current page.
    final detail = _detail;
    if (detail != null && date == null) {
      final local = detail.posts.where((p) {
        if (pid != null && pid.isNotEmpty && p.sourcePostId == pid) return true;
        if (floor != null && floor > 0 && p.sequenceNo == floor) return true;
        return false;
      }).firstOrNull;
      if (local != null) {
        _activeHighlightPid = local.sourcePostId;
        _activeHighlightFloor = local.sequenceNo;
        _scrollToHighlightedFloor();
        return;
      }
    }

    await _locateAndLoad(floor: floor, pid: pid, date: date);
  }

  void _applyFilter(ThreadFilterState next) {
    if (next == _filter) return;
    setState(() => _filter = next);
    unawaited(_loadThread(page: 1));
  }

  void _filterByAuthor(int authorId, String authorName) {
    if (authorId <= 0) return;
    _applyFilter(
      _filter.copyWith(
        onlyOp: false,
        authorId: authorId,
        authorName: authorName.trim().isEmpty ? 'UID $authorId' : authorName,
      ),
    );
  }

  Future<void> _muteAuthor(int authorId, String authorName) async {
    if (authorId <= 0) return;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show('演示模式下已模拟屏蔽 @$authorName');
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).setAuthorPreferenceInThread(
            authorId: authorId,
            action: 'mute',
          );
      if (!mounted) return;
      final detail = _detail;
      if (detail != null) {
        final updated = detail.posts
            .map(
              (p) => p.authorId == authorId
                  ? p.copyWith(isAuthorMuted: true)
                  : p,
            )
            .toList(growable: false);
        setState(() => _detail = detail.copyWith(posts: updated));
      }
      ref.read(xToastProvider.notifier).show(
            '已屏蔽 @$authorName（可在设置中取消）',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '屏蔽失败：${err.message}',
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '屏蔽操作失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _exportFullMarkdown() async {
    final detail = _detail;
    if (detail == null) return;
    final session = ref.read(authSessionProvider);
    final config = ref.read(appConfigProvider);
    try {
      String markdown;
      if (session.isDemoMode || !session.isAuthenticated) {
        final payload = XSharePayload.multi(
          thread: detail.thread,
          selectedPosts: detail.posts,
          activeFilter: _filter,
        );
        markdown = payload.toMarkdown(config);
      } else {
        markdown = await ref
            .read(fuckUestcClientProvider)
            .exportThreadMarkdown(widget.threadId, filter: _filter);
      }
      await Clipboard.setData(ClipboardData(text: markdown));
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已导出完整 Markdown 到剪贴板（${markdown.length} 字）',
            kind: XToastKind.success,
          );
    } catch (_) {
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '导出 Markdown 失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  static final Map<String, DateTime> _lastReportedPageAt = <String, DateTime>{};

  static bool _isDirectReplyTo(PostItem reply, PostItem target) {
    final r = reply.replyTo;
    if (r == null) return false;
    if (r.pid.isNotEmpty) {
      return r.pid == target.sourcePostId;
    }
    return r.floor != null &&
        target.sequenceNo > 0 &&
        r.floor == target.sequenceNo;
  }

  void _maybeReportLiveThreadPage(LiveThreadPageSnapshot snapshot) {
    if (snapshot.fromCache || snapshot.rawPosts.isEmpty) return;
    final readingPrefs = ref.read(readingPreferencesProvider);
    if (!readingPrefs.enableClientThreadReport) return;
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated || session.isDemoMode) return;
    final boot = session.bootstrap;
    if (boot != null && (!boot.clientReportEnabled || !boot.isTrustedReporter)) {
      return;
    }
    // Wait until bootstrap confirms trusted reporter status so non-trusted
    // accounts do not waste bandwidth uploading rejected payloads.
    if (boot == null) return;

    final key = '${snapshot.threadId}:${snapshot.page}';
    final now = DateTime.now();
    final prev = _lastReportedPageAt[key];
    if (prev != null && now.difference(prev) < const Duration(seconds: 30)) {
      return;
    }
    _lastReportedPageAt[key] = now;
    if (_lastReportedPageAt.length > 256) {
      final oldestKey = _lastReportedPageAt.keys.first;
      _lastReportedPageAt.remove(oldestKey);
    }

    final client = ref.read(fuckUestcClientProvider);
    unawaited(
      client
          .reportLiveThreadPage(
            threadId: snapshot.threadId,
            page: snapshot.page,
            thread: snapshot.rawThread,
            posts: snapshot.rawPosts,
          )
          .catchError((_) => false),
    );
  }

  Future<void> _overlayLiveHepanPage({required bool forceRefresh}) async {
    final detail = _detail;
    if (detail == null) return;
    if (!_filter.isDefault) {
      if (forceRefresh && mounted) {
        ref.read(xToastProvider.notifier).show(
              '请先切回「全部楼层」再刷新实时回复',
            );
      }
      return;
    }
    if (ref.read(authSessionProvider).hepanSession == null) {
      if (forceRefresh && mounted) {
        ref.read(xToastProvider.notifier).show(
              '连接清水河畔后可直拉实时赞数与最新回复',
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      }
      return;
    }

    final reqSeq = _loadSeq;
    final reqPage = _page;
    final reqFilter = _filter;

    setState(() => _liveRefreshing = true);
    try {
      final snapshot = await ref
          .read(hepanDirectClientProvider)
          .fetchLiveThreadPage(
            threadId: widget.threadId,
            page: reqPage,
            forceRefresh: forceRefresh,
          );
      if (!mounted ||
          _loadSeq != reqSeq ||
          _page != reqPage ||
          _filter != reqFilter ||
          _detail == null) {
        if (mounted) setState(() => _liveRefreshing = false);
        return;
      }

      final currentDetail = _detail!;
      final existingByPid = <String, PostItem>{
        for (final p in currentDetail.posts) p.sourcePostId: p,
      };
      final merged = currentDetail.posts.map((post) {
        final liveCounts = snapshot.counts[post.sourcePostId];
        if (liveCounts == null) return post;
        return post.copyWith(
          supportCount: liveCounts.support,
          opposeCount: liveCounts.oppose,
        );
      }).toList();

      final canAppendNewFloors =
          reqFilter.isDefault && currentDetail.pageSize == 20;
      if (canAppendNewFloors) {
        for (final livePost in snapshot.posts) {
          if (!existingByPid.containsKey(livePost.sourcePostId)) {
            merged.add(livePost);
          }
        }
      }

      setState(() {
        _detail = currentDetail.copyWith(posts: merged);
        _hasLiveOverlay = true;
        _liveRefreshing = false;
      });
      _maybeReportLiveThreadPage(snapshot);
      if (forceRefresh) {
        ref.read(xToastProvider.notifier).show(
              '已直连河畔刷新实时数据',
              kind: XToastKind.success,
            );
      }
    } on HepanSessionExpiredException catch (err) {
      if (!mounted) return;
      setState(() => _liveRefreshing = false);
      await ref.read(authSessionProvider.notifier).refreshHepanSession();
      if (forceRefresh && mounted) {
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.warning,
              actionLabel: '重登',
              onAction: () => context.push('/hepan-connect'),
            );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _liveRefreshing = false);
      }
    }
  }

  void _updatePost(String sourcePostId, PostItem nextPost) {
    final detail = _detail;
    if (detail == null) return;
    final updated = detail.posts
        .map((p) => p.sourcePostId == sourcePostId ? nextPost : p)
        .toList(growable: false);
    setState(() => _detail = detail.copyWith(posts: updated));
  }

  Future<void> _handlePostReaction(
    PostItem post,
    bool support, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    final pid = post.numericPostId ?? 0;
    if (pid <= 0) return;

    final session = ref.read(authSessionProvider);
    final coordinator = ref.read(reactionCoordinatorProvider);
    final current = ReactionSnapshot(
      reaction: post.userReaction,
      supportCount: post.supportCount,
      opposeCount: post.opposeCount,
    );

    final result = await coordinator.toggleReaction(
      threadId: widget.threadId,
      postId: pid,
      support: support,
      current: current,
      fuckuestcUserId: session.bootstrap?.user.id,
      boundBbsUid: session.boundBbsUid,
      bindingId: session.bbsBinding?.id,
      boundBbsUsername: session.boundBbsUsername,
      allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
      allowServerFallback: session.hasServerHepanFallback,
      onOptimistic: (opt) {
        if (!mounted) return;
        _updatePost(
          post.sourcePostId,
          post.copyWith(
            userReaction: opt.reaction,
            clearUserReaction: opt.reaction == null,
            supportCount: opt.supportCount,
            opposeCount: opt.opposeCount,
          ),
        );
      },
      onRollback: (restored) {
        if (!mounted) return;
        _updatePost(
          post.sourcePostId,
          post.copyWith(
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
        _updatePost(
          post.sourcePostId,
          post.copyWith(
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
          final hasMatchCloud =
              session.bbsBindings.any((b) => b.bbsUid == match.directUid);
          final choice = await showAccountMismatchDialog(
            context,
            match: match,
            canSwitchBoundToDirect: hasMatchCloud,
          );
          if (!mounted) return;
          if (choice == MismatchResolution.switchBoundAccount &&
              hasMatchCloud) {
            await ref
                .read(authSessionProvider.notifier)
                .switchActiveHepanAccount(bbsUid: match.directUid);
            if (!mounted) return;
            await _handlePostReaction(post, support);
          } else if (choice == MismatchResolution.reloginBoundAccount) {
            await context.push('/hepan-connect');
          } else if (choice == MismatchResolution.directOnlyWithoutSync) {
            await _handlePostReaction(
              post,
              support,
              allowDirectOnlyOnMismatch: true,
            );
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '评价操作失败',
              kind: XToastKind.error,
            );
    }
  }

  Future<void> _toggleThreadBookmark() async {
    final detail = _detail;
    if (detail == null) return;
    final nextVal = !detail.thread.bookmarked;
    setState(() {
      _detail = detail.copyWith(
        thread: detail.thread.copyWith(bookmarked: nextVal),
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已收藏帖子（演示）' : '已取消收藏（演示）',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(threadId: widget.threadId);
      if (mounted && _detail != null) {
        setState(() {
          _detail = _detail!.copyWith(
            thread: _detail!.thread.copyWith(bookmarked: serverVal),
          );
        });
      }
    } catch (_) {
      if (mounted && _detail != null) {
        // P2-05: Roll back only the bookmarked flag on the latest detail
        // instead of overwriting newer pages/reactions with a stale snapshot.
        setState(() {
          _detail = _detail!.copyWith(
            thread: _detail!.thread.copyWith(bookmarked: !nextVal),
          );
        });
        ref.read(xToastProvider.notifier).show(
              '收藏操作失败',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _togglePostBookmark(PostItem post) async {
    final nextVal = !post.bookmarked;
    _updatePost(post.sourcePostId, post.copyWith(bookmarked: nextVal));
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已收藏楼层 #${post.sequenceNo}' : '已取消楼层收藏',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(
            threadId: widget.threadId,
            sourcePostId: post.sourcePostId,
          );
      if (mounted) {
        _updatePost(post.sourcePostId, post.copyWith(bookmarked: serverVal));
      }
    } catch (_) {
      if (mounted) {
        _updatePost(post.sourcePostId, post);
      }
    }
  }

  void _quoteFloor(PostItem post) {
    _expandComposer(quoteTarget: post);
  }

  Future<void> _submitReply({bool allowDirectOnlyOnMismatch = false}) async {
    final submittedRaw = _replyController.text;
    final text = submittedRaw.trim();
    if (text.isEmpty || _sendingReply) return;
    final detail = _detail;
    if (detail == null) return;

    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '离线演示模式不支持真实发帖回复，请登录后操作',
            kind: XToastKind.warning,
          );
      return;
    }
    final hasDirect =
        session.hepanSession != null && session.hepanSession!.isValid;
    final hasServerFallback = session.hasServerHepanFallback;
    final allowCloudFallback = hasServerFallback &&
        !allowDirectOnlyOnMismatch &&
        session.accountMatch?.isMismatch != true;
    if (!hasDirect && !allowCloudFallback) {
      ref.read(xToastProvider.notifier).show(
            '请先连接清水河畔账号再发布回复',
            kind: XToastKind.warning,
            actionLabel: '去连接',
            onAction: () => context.push('/hepan-connect'),
          );
      return;
    }

    // P0-1 / P1-3: Enforce the exact same Hepan account mismatch guard on
    // replies as reactions so mismatched local sessions never silently post
    // under the wrong public Hepan identity.
    if (hasDirect && !allowDirectOnlyOnMismatch) {
      final match = session.accountMatch;
      if (match != null && match.isMismatch) {
        final hasMatchCloud =
            session.bbsBindings.any((b) => b.bbsUid == match.directUid);
        final choice = await showAccountMismatchDialog(
          context,
          match: match,
          canSwitchBoundToDirect: hasMatchCloud,
        );
        if (!mounted) return;
        if (choice == MismatchResolution.switchBoundAccount && hasMatchCloud) {
          await ref
              .read(authSessionProvider.notifier)
              .switchActiveHepanAccount(bbsUid: match.directUid);
          if (!mounted) return;
          await _submitReply();
        } else if (choice == MismatchResolution.reloginBoundAccount) {
          await context.push('/hepan-connect');
        } else if (choice == MismatchResolution.directOnlyWithoutSync) {
          await _submitReply(allowDirectOnlyOnMismatch: true);
        }
        return;
      }
    }

    final reqSeq = _loadSeq;
    final reqFilter = _filter;
    final reqPage = _page;
    final submittedAnon = _isAnonymous;
    final quoted = _replyTarget;
    final allowAnon = detail.thread.allowAnonymous ||
        detail.thread.forumId == AppConfig.secretGardenForumId;
    final idempotencyKey =
        'app-${DateTime.now().toUtc().millisecondsSinceEpoch}-${widget.threadId}';

    setState(() => _sendingReply = true);

    try {
      int? createdPid;
      int? createdPos;
      var usedDirect = hasDirect;
      if (hasDirect) {
        try {
          final result = await ref.read(hepanDirectClientProvider).postReply(
                threadId: widget.threadId,
                message: text,
                replyToPostId: quoted?.numericPostId,
                isAnonymous: allowAnon && submittedAnon,
              );
          createdPid = result.postId;
          createdPos = result.position;
        } on HepanSessionExpiredException {
          // P0-01: Never fall back to a different cloud-bound account when the
          // user explicitly selected direct-only or local/cloud accounts differ.
          if (allowCloudFallback) {
            usedDirect = false;
            final resp =
                await ref.read(fuckUestcClientProvider).postReplyViaServer(
                      threadId: widget.threadId,
                      message: text,
                      replyToPostId: quoted?.numericPostId,
                      isAnonymous: allowAnon && submittedAnon,
                      idempotencyKey: idempotencyKey,
                      bindingId: session.bbsBinding?.id,
                    );
            createdPid = jsonInt(resp['post_id'] ?? resp['pid']);
            createdPos = jsonInt(resp['position'] ?? resp['sequence_no']);
          } else {
            rethrow;
          }
        }
      } else {
        final resp = await ref.read(fuckUestcClientProvider).postReplyViaServer(
              threadId: widget.threadId,
              message: text,
              replyToPostId: quoted?.numericPostId,
              isAnonymous: allowAnon && submittedAnon,
              idempotencyKey: idempotencyKey,
              bindingId: session.bbsBinding?.id,
            );
        createdPid = jsonInt(resp['post_id'] ?? resp['pid']);
        createdPos = jsonInt(resp['position'] ?? resp['sequence_no']);
      }
      if (!mounted) return;

      final currentDetail = _detail;
      final isOnLastPage =
          currentDetail != null && currentDetail.page >= currentDetail.totalPages;
      final canAppendInline = currentDetail != null &&
          isOnLastPage &&
          _loadSeq == reqSeq &&
          _filter == reqFilter &&
          _page == reqPage &&
          _filter.isDefault;

      final nextSeq = createdPos ??
          (((currentDetail ?? detail)
                  .posts
                  .map((p) => p.sequenceNo)
                  .fold<int>(1, (a, b) => a > b ? a : b)) +
              1);
      final authorName = (allowAnon && submittedAnon)
          ? '匿名'
          : (usedDirect
              ? session.hepanSession!.bbsUsername
              : session.boundBbsUsername);
      final authorUid = (allowAnon && submittedAnon)
          ? null
          : (usedDirect ? session.hepanSession!.bbsUid : session.boundBbsUid);
      final livePost = PostItem(
        sourcePostId: createdPid != null
            ? '$createdPid'
            : 'pending_${DateTime.now().millisecondsSinceEpoch}',
        sequenceNo: nextSeq,
        author: authorName,
        authorId: authorUid,
        postedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        content: text,
        isAnonymous: allowAnon && submittedAnon,
        isLiveRealtime: true,
        replyTo: quoted != null
            ? ReplyToInfo(
                pid: quoted.sourcePostId,
                floor: quoted.sequenceNo,
                author: quoted.author,
                snippet: quoted.content.replaceAll('\n', ' ').trim(),
              )
            : null,
      );

      // P1-5: Only clear editor if user hasn't typed a new draft while awaiting.
      final clearedDraft = _replyController.text == submittedRaw;
      if (clearedDraft) {
        _replyController.clear();
      }
      _replyFocusNode.unfocus();
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _sendingReply = false;
        if (clearedDraft) {
          _composerExpanded = false;
          _replyEmojiPanelOpen = false;
        }
        if (_replyTarget == quoted) {
          _replyTarget = null;
        }
        if (canAppendInline) {
          _detail = currentDetail.copyWith(
            thread: currentDetail.thread.copyWith(
              replyCount: currentDetail.thread.replyCount + 1,
            ),
            totalPosts: currentDetail.totalPosts + 1,
            posts: <PostItem>[...currentDetail.posts, livePost],
          );
        } else if (currentDetail != null) {
          _detail = currentDetail.copyWith(
            thread: currentDetail.thread.copyWith(
              replyCount: currentDetail.thread.replyCount + 1,
            ),
            totalPosts: currentDetail.totalPosts + 1,
          );
        }
      });
      ref.read(hepanDirectClientProvider).invalidateLivePage(
            widget.threadId,
            reqPage,
          );
      ref.read(xToastProvider.notifier).show(
            usedDirect
                ? '回复已直发清水河畔 (#$nextSeq楼)'
                : '回复已通过云端河畔代发 (#$nextSeq楼)',
            kind: XToastKind.success,
          );
    } on HepanSessionExpiredException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      await ref.read(authSessionProvider.notifier).refreshHepanSession();
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.warning,
            actionLabel: '重登',
            onAction: () => context.push('/hepan-connect'),
          );
    } on HepanDirectException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            '发布回复失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _showQuotedPostModal(ReplyToInfo replyTo) async {
    _collapseComposer();
    final detail = _detail;
    PostItem? localMatch = detail?.posts
        .where((p) => p.sourcePostId == replyTo.pid)
        .firstOrNull;
    if (localMatch == null &&
        !ref.read(authSessionProvider).isDemoMode &&
        replyTo.pid.isNotEmpty) {
      try {
        localMatch = await ref
            .read(fuckUestcClientProvider)
            .fetchThreadPost(widget.threadId, replyTo.pid);
      } catch (_) {
        // Fallback to snippet below.
      }
    }
    if (!mounted) return;
    final palette = context.xPalette;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '引用原楼层 · ${replyTo.floor != null ? '#${replyTo.floor}楼 ' : ''}@${localMatch?.author ?? replyTo.author}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ),
                    if (replyTo.floor != null || replyTo.pid.isNotEmpty)
                      TextButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          unawaited(
                            _jumpToTarget(
                              floor: replyTo.floor,
                              pid: replyTo.pid,
                            ),
                          );
                        },
                        icon: const Icon(Icons.north_east_rounded, size: 15),
                        label: const Text('跳至原楼'),
                      ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SelectionArea(
                  child: XBbCodeView.fromRaw(
                    localMatch?.content ?? replyTo.snippet,
                    scopeTag: 'quote:${replyTo.pid}',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---- In-thread search helpers ----

  List<PostItem> _localMatchingPosts() {
    final q = _searchQuery.trim().toLowerCase();
    final detail = _detail;
    if (q.isEmpty || detail == null) return const <PostItem>[];
    return detail.posts
        .where(
          (p) =>
              p.content.toLowerCase().contains(q) ||
              p.author.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  void _stepLocalMatch(int delta) {
    final matches = _localMatchingPosts();
    if (matches.isEmpty) return;
    final nextIdx = (_activeLocalMatchIndex + delta) % matches.length;
    final safeIdx = nextIdx < 0 ? nextIdx + matches.length : nextIdx;
    setState(() => _activeLocalMatchIndex = safeIdx);
    final post = matches[safeIdx];
    _activeHighlightPid = post.sourcePostId;
    _activeHighlightFloor = post.sequenceNo;
    _scrollToHighlightedFloor();
  }

  Future<void> _runRemoteThreadSearch({bool append = false}) async {
    final q = _searchController.text.trim();
    if (q.isEmpty) return;
    if (append && _searchingRemote) return;
    final reqSeq = ++_searchSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      final matches = _localMatchingPosts();
      setState(() {
        _remoteSearchHasMore = false;
        _remoteSearchHits = matches
            .map(
              (p) => SearchHit(
                threadId: widget.threadId,
                sourcePostId: p.sourcePostId,
                sequenceNo: p.sequenceNo,
                subject: _detail?.thread.subject ?? '',
                snippet: p.content,
                author: p.author,
                postedAt: p.postedAt,
              ),
            )
            .toList(growable: false);
      });
      return;
    }

    setState(() => _searchingRemote = true);
    try {
      final resp = await ref.read(fuckUestcClientProvider).searchInThread(
            widget.threadId,
            query: q,
            filter: _filter,
            opAuthorId: _detail?.thread.authorId,
            offset: append ? _remoteSearchHits.length : 0,
          );
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() {
        _searchingRemote = false;
        _remoteSearchHasMore = resp.hasMore;
        _remoteSearchHits = append
            ? <SearchHit>[..._remoteSearchHits, ...resp.hits]
            : resp.hits;
      });
      if (!append && resp.hits.isEmpty) {
        ref.read(xToastProvider.notifier).show('当前筛选范围内未找到「$q」相关内容');
      }
    } catch (_) {
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() => _searchingRemote = false);
      ref.read(xToastProvider.notifier).show(
            '帖内搜索失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  // ---- Multi-select collage helpers ----

  void _toggleMultiSelectMode({PostItem? seedPost}) {
    setState(() {
      if (_multiSelectMode && seedPost == null) {
        _multiSelectMode = false;
        _selectedPosts.clear();
      } else {
        _multiSelectMode = true;
        if (seedPost != null) {
          _selectedPosts[seedPost.sourcePostId] = seedPost;
        }
      }
    });
  }

  void _togglePostSelected(PostItem post) {
    setState(() {
      if (_selectedPosts.containsKey(post.sourcePostId)) {
        _selectedPosts.remove(post.sourcePostId);
      } else {
        if (_selectedPosts.length >= _maxMultiSelectFloors) {
          ref.read(xToastProvider.notifier).show(
                '单张拼图最多选择 $_maxMultiSelectFloors 个楼层',
                kind: XToastKind.warning,
              );
          return;
        }
        _selectedPosts[post.sourcePostId] = post;
      }
    });
  }

  Future<void> _openCollageShareSheet() async {
    final detail = _detail;
    if (detail == null || _selectedPosts.isEmpty) return;
    final payload = XSharePayload.multi(
      thread: detail.thread,
      selectedPosts: _selectedPosts.values.toList(growable: false),
      activeFilter: _filter,
    );
    await showXShareSheet(context, payload: payload);
  }

  void _handleMentionNameTap(String username) {
    final detail = _detail;
    if (detail != null) {
      final matched = detail.posts
          .where((p) => p.author.trim() == username && (p.authorId ?? 0) > 0)
          .firstOrNull;
      if (matched != null && matched.authorId != null) {
        context.push('/author/${matched.authorId}');
        return;
      }
      final participant = detail.topicMap?.participants
          .where((p) => p.author.trim() == username && (p.authorId ?? 0) > 0)
          .firstOrNull;
      if (participant != null && participant.authorId != null) {
        context.push('/author/${participant.authorId}');
        return;
      }
    }
    final route = Uri(
      path: '/explore',
      queryParameters: <String, String>{'q': '@$username'},
    ).toString();
    context.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final session = ref.watch(authSessionProvider);
    final detail = _detail;

    // Only floor #1 is the opening post; never treat an OP's later reply
    // (e.g. #25 on page 2 where `p.isOp == true`) as the #1 opening post!
    final PostItem? opPost = detail?.posts
        .where((p) => p.sequenceNo == 1)
        .firstOrNull;
    final List<PostItem> replyPosts = detail == null
        ? const <PostItem>[]
        : detail.posts
            .where((p) => opPost == null || p.sourcePostId != opPost.sourcePostId)
            .toList(growable: false);

    final allowAnon = detail != null &&
        (detail.thread.allowAnonymous ||
            detail.thread.forumId == AppConfig.secretGardenForumId);
    final hasDirectSession =
        session.hepanSession != null && session.hepanSession!.isValid;
    final hasCloudRelay = session.hasServerHepanFallback ||
        (session.bbsBinding?.savedPasswordEnabled ?? false);
    final localMatches = _localMatchingPosts();
    final safeMatchIdx = localMatches.isEmpty
        ? 0
        : _activeLocalMatchIndex.clamp(0, localMatches.length - 1);

    return PopScope(
      canPop: !_multiSelectMode && !_searchVisible && !_composerExpanded,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_composerExpanded) {
          _collapseComposer();
          return;
        }
        if (_multiSelectMode) {
          setState(() {
            _multiSelectMode = false;
            _selectedPosts.clear();
          });
          return;
        }
        if (_searchVisible) {
          _closeInThreadSearch();
        }
      },
      child: Scaffold(
      backgroundColor: palette.surface,
      body: Column(
        children: <Widget>[
          // Sticky Top Bar
          SafeArea(
            bottom: false,
            child: Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: palette.surface.withValues(alpha: 0.94),
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    tooltip: '返回',
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/');
                      }
                    },
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _multiSelectMode ? '选择楼层拼图' : '帖子',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: palette.inkPrimary,
                          ),
                        ),
                        if (detail != null &&
                            detail.thread.forumName.isNotEmpty)
                          Text(
                            detail.thread.forumName,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  if (_hasLiveOverlay)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2.5,
                      ),
                      margin: const EdgeInsets.only(right: 2),
                      decoration: BoxDecoration(
                        color: palette.statusConnected.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '实时',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: palette.statusConnected,
                        ),
                      ),
                    ),
                  IconButton(
                    key: const Key('x_thread_search_toggle_btn'),
                    tooltip: '帖内搜索',
                    onPressed: () {
                      if (_searchVisible) {
                        _closeInThreadSearch();
                      } else {
                        _collapseComposer();
                        setState(() => _searchVisible = true);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _searchVisible) {
                            _searchFocusNode.requestFocus();
                          }
                        });
                      }
                    },
                    icon: Icon(
                      Icons.search_rounded,
                      size: 20,
                      color:
                          _searchVisible ? palette.accent : palette.inkSecondary,
                    ),
                  ),
                  IconButton(
                    key: const Key('x_thread_jump_btn'),
                    tooltip: '跳楼 / 按日期定位',
                    onPressed: detail == null
                        ? null
                        : () async {
                            _collapseComposer();
                            final req = await showThreadJumpDialog(
                              context,
                              totalPosts: detail.totalPosts,
                              timelineMeta: detail.timelineMeta,
                            );
                            if (req != null && mounted) {
                              await _jumpToTarget(
                                floor: req.floor,
                                date: req.date,
                              );
                            }
                          },
                    icon: Icon(
                      Icons.tag_rounded,
                      size: 19,
                      color: palette.inkSecondary,
                    ),
                  ),
                  IconButton(
                    key: const Key('x_thread_collage_toggle_btn'),
                    tooltip: _multiSelectMode ? '退出多选拼图' : '多选楼层拼图',
                    onPressed: detail == null ? null : _toggleMultiSelectMode,
                    icon: Icon(
                      _multiSelectMode
                          ? Icons.check_box_rounded
                          : Icons.collections_outlined,
                      size: 19,
                      color: _multiSelectMode
                          ? palette.accent
                          : palette.inkSecondary,
                    ),
                  ),
                  IconButton(
                    tooltip: '直连河畔刷新实时赞数与新楼层',
                    onPressed: _liveRefreshing
                        ? null
                        : () => _overlayLiveHepanPage(forceRefresh: true),
                    icon: _liveRefreshing
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            Icons.sync_rounded,
                            size: 19,
                            color: palette.inkSecondary,
                          ),
                  ),
                ],
              ),
            ),
          ),

          // Collapsible In-Thread Search Bar
          if (_searchVisible)
            ThreadSearchBar(
              controller: _searchController,
              focusNode: _searchFocusNode,
              localMatchCount: localMatches.length,
              activeMatchIndex: safeMatchIdx,
              searchingRemote: _searchingRemote,
              remoteHits: _remoteSearchHits,
              hasMoreRemote: _remoteSearchHasMore,
              onLoadMoreRemote: () => _runRemoteThreadSearch(append: true),
              onQueryChanged: (q) {
                _searchSeq++;
                setState(() {
                  _searchQuery = q;
                  _activeLocalMatchIndex = 0;
                  _searchingRemote = false;
                  _remoteSearchHits = const <SearchHit>[];
                  _remoteSearchHasMore = false;
                });
              },
              onSearchRemote: _runRemoteThreadSearch,
              onPrevMatch: () => _stepLocalMatch(-1),
              onNextMatch: () => _stepLocalMatch(1),
              onHitTap: (hit) {
                unawaited(
                  _jumpToTarget(
                    floor: hit.sequenceNo,
                    pid: hit.sourcePostId,
                  ),
                );
              },
              onClose: _closeInThreadSearch,
            ),

          // Main Scrollable Conversation
          Expanded(
            child: _loading
                ? const XThreadSkeleton()
                : (_error != null && detail == null)
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _error!,
                              style: TextStyle(color: palette.inkSecondary),
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: () => _loadThread(page: _page),
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      )
                    : detail == null
                        ? const SizedBox.shrink()
                        : RefreshIndicator(
                            onRefresh: () async {
                              await _loadThread(
                                page: _page,
                                refreshLive: true,
                              );
                            },
                            child: NotificationListener<UserScrollNotification>(
                              onNotification: (notification) {
                                if (_composerExpanded &&
                                    notification.direction !=
                                        ScrollDirection.idle) {
                                  _collapseComposer();
                                }
                                return false;
                              },
                              child: CustomScrollView(
                                controller: _scrollController,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                slivers: <Widget>[
                                // OP Post Section (page 1) OR Compact Subject Header (page 2+ / filtered)
                                if (opPost != null)
                                  SliverToBoxAdapter(
                                    child: KeyedSubtree(
                                      key: _keyForFloor(opPost.sourcePostId),
                                      child: _OpPostBlock(
                                        thread: detail.thread,
                                        post: opPost,
                                        activeFilter: _filter,
                                        hepanUrl: config
                                            .hepanThreadUrl(widget.threadId),
                                        highlightQuery: _searchQuery,
                                        highlighted: _isFloorHighlighted(opPost),
                                        multiSelectMode: _multiSelectMode,
                                        selectedForCollage: _selectedPosts
                                            .containsKey(opPost.sourcePostId),
                                        onToggleSelect: () =>
                                            _togglePostSelected(opPost),
                                        onReplyTap: () => _quoteFloor(opPost),
                                        onLikeTap: () =>
                                            _handlePostReaction(opPost, true),
                                        onDislikeTap: () =>
                                            _handlePostReaction(opPost, false),
                                        onBookmarkTap: _toggleThreadBookmark,
                                        onStartCollage: () =>
                                            _toggleMultiSelectMode(
                                          seedPost: opPost,
                                        ),
                                        onExportFullMarkdown:
                                            _exportFullMarkdown,
                                        onOnlyThisAuthor:
                                            ((opPost.authorId ??
                                                        detail.thread.authorId) ??
                                                    0) >
                                                0
                                                ? () => _filterByAuthor(
                                                      (opPost.authorId ??
                                                          detail
                                                              .thread.authorId)!,
                                                      opPost.author.isNotEmpty
                                                          ? opPost.author
                                                          : detail.thread.author,
                                                    )
                                                : null,
                                        onMuteAuthor:
                                            !opPost.isAnonymous &&
                                                    ((opPost.authorId ??
                                                            detail.thread
                                                                .authorId) ??
                                                        0) >
                                                        0
                                                ? () => _muteAuthor(
                                                      (opPost.authorId ??
                                                          detail
                                                              .thread.authorId)!,
                                                      opPost.author.isNotEmpty
                                                          ? opPost.author
                                                          : detail.thread.author,
                                                    )
                                                : null,
                                        onShowRevisions: () =>
                                            showPostRevisionsSheet(
                                          context,
                                          threadId: widget.threadId,
                                          post: opPost,
                                        ),
                                        onQuoteJump: _jumpToTarget,
                                        onMentionNameTap: _handleMentionNameTap,
                                      ),
                                    ),
                                  )
                                else
                                  SliverToBoxAdapter(
                                    child: Container(
                                      key: const Key('x_thread_compact_header'),
                                      padding: const EdgeInsets.fromLTRB(
                                        15,
                                        14,
                                        15,
                                        12,
                                      ),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          bottom: BorderSide(
                                            color: palette.divider,
                                          ),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Text(
                                            detail.thread.subject,
                                            style: TextStyle(
                                              fontSize: 17.5,
                                              fontWeight: FontWeight.w800,
                                              height: 1.35,
                                              color: palette.inkPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 8),
                                          Row(
                                            children: <Widget>[
                                              Expanded(
                                                child: Text(
                                                  '${detail.thread.author.isEmpty ? '匿名' : detail.thread.author}'
                                                  ' · 第 $_page / ${detail.totalPages} 页'
                                                  ' · #${detail.thread.threadId}',
                                                  style: TextStyle(
                                                    fontSize: 12.5,
                                                    color: palette.inkSecondary,
                                                    fontFeatures:
                                                        XTheme.tabularFigures,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (_page > 1 ||
                                                  !_filter.isDefault)
                                                TextButton.icon(
                                                  key: const Key(
                                                    'x_thread_back_to_op_btn',
                                                  ),
                                                  onPressed: () {
                                                    if (!_filter.isDefault) {
                                                      setState(
                                                        () => _filter =
                                                            const ThreadFilterState(),
                                                      );
                                                    }
                                                    unawaited(
                                                      _loadThread(
                                                        page: 1,
                                                        scrollToTop: true,
                                                      ),
                                                    );
                                                  },
                                                  icon: const Icon(
                                                    Icons
                                                        .vertical_align_top_rounded,
                                                    size: 15,
                                                  ),
                                                  label: const Text('查看主楼'),
                                                  style: TextButton.styleFrom(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 4,
                                                    ),
                                                    minimumSize: Size.zero,
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),

                                // Compact Collapsible Topic Map
                                if (detail.topicMap != null &&
                                    detail.topicMap!.hasContent)
                                  SliverToBoxAdapter(
                                    child: ThreadTopicMapBar(
                                      topicMap: detail.topicMap!,
                                      timelineMeta: detail.timelineMeta,
                                      replyCount: detail.thread.replyCount,
                                      onSelectAuthor: _filterByAuthor,
                                      onJumpFloor: (floor) =>
                                          _jumpToTarget(floor: floor),
                                      onToggleHasImages: () => _applyFilter(
                                        _filter.copyWith(hasImages: true),
                                      ),
                                    ),
                                  ),

                                // Clean Borderless Combinable Sort Tabs + Filter Capsules
                                SliverToBoxAdapter(
                                  child: _ThreadFilterAndSortBar(
                                    filter: _filter,
                                    onChanged: _applyFilter,
                                  ),
                                ),

                                // Reply Floors
                                if (replyPosts.isEmpty)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 36,
                                      ),
                                      child: Center(
                                        child: Text(
                                          _filter.hasActiveFilters
                                              ? '当前筛选条件下暂无符合的回复'
                                              : '还没有更多回复，来抢沙发吧',
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: palette.inkSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                else
                                  SliverList.builder(
                                    itemCount: replyPosts.length,
                                    itemBuilder: (context, index) {
                                      final post = replyPosts[index];
                                      if (post.isAuthorMuted &&
                                          !_expandedMutedPids
                                              .contains(post.sourcePostId)) {
                                        return KeyedSubtree(
                                          key: _keyForFloor(post.sourcePostId),
                                          child: ThreadMutedFloorPlaceholder(
                                            post: post,
                                            onExpand: () => setState(
                                              () => _expandedMutedPids
                                                  .add(post.sourcePostId),
                                            ),
                                          ),
                                        );
                                      }

                                      final prev = index > 0
                                          ? replyPosts[index - 1]
                                          : null;
                                      final next = index + 1 < replyPosts.length
                                          ? replyPosts[index + 1]
                                          : null;
                                      final hasTopConnector = prev != null &&
                                          _isDirectReplyTo(post, prev);
                                      final hasBottomConnector = next != null &&
                                          _isDirectReplyTo(next, post);

                                      return KeyedSubtree(
                                        key: _keyForFloor(post.sourcePostId),
                                        child: _ReplyPostTile(
                                          thread: detail.thread,
                                          post: post,
                                          activeFilter: _filter,
                                          highlightQuery: _searchQuery,
                                          highlighted:
                                              _isFloorHighlighted(post),
                                          hasTopConnector: hasTopConnector,
                                          hasBottomConnector:
                                              hasBottomConnector,
                                          multiSelectMode: _multiSelectMode,
                                          selectedForCollage: _selectedPosts
                                              .containsKey(post.sourcePostId),
                                          onToggleSelect: () =>
                                              _togglePostSelected(post),
                                          onQuoteExpand: post.replyTo != null
                                              ? () => _showQuotedPostModal(
                                                    post.replyTo!,
                                                  )
                                              : null,
                                          onReplyTap: () => _quoteFloor(post),
                                          onLikeTap: () =>
                                              _handlePostReaction(post, true),
                                          onDislikeTap: () =>
                                              _handlePostReaction(post, false),
                                          onBookmarkTap: () =>
                                              _togglePostBookmark(post),
                                          onStartCollage: () =>
                                              _toggleMultiSelectMode(
                                            seedPost: post,
                                          ),
                                          onExportFullMarkdown:
                                              _exportFullMarkdown,
                                          onOnlyThisAuthor:
                                              (post.authorId ?? 0) > 0
                                                  ? () => _filterByAuthor(
                                                        post.authorId!,
                                                        post.author,
                                                      )
                                                  : null,
                                          onMuteAuthor: !post.isAnonymous &&
                                                  (post.authorId ?? 0) > 0
                                              ? () => _muteAuthor(
                                                    post.authorId!,
                                                    post.author,
                                                  )
                                              : null,
                                          onShowRevisions: () =>
                                              showPostRevisionsSheet(
                                            context,
                                            threadId: widget.threadId,
                                            post: post,
                                          ),
                                          onQuoteJump: _jumpToTarget,
                                          onMentionNameTap:
                                              _handleMentionNameTap,
                                        ),
                                      );
                                    },
                                  ),

                                // Pagination Bar
                                if (detail.totalPages > 1)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 16,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: <Widget>[
                                          OutlinedButton(
                                            onPressed: _page > 1
                                                ? () => _loadThread(
                                                      page: _page - 1,
                                                      scrollToTop: true,
                                                    )
                                                : null,
                                            child: const Text('上一页'),
                                          ),
                                          InkWell(
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            onTap: () async {
                                              final req =
                                                  await showThreadJumpDialog(
                                                context,
                                                totalPosts: detail.totalPosts,
                                                timelineMeta:
                                                    detail.timelineMeta,
                                              );
                                              if (req != null && mounted) {
                                                await _jumpToTarget(
                                                  floor: req.floor,
                                                  date: req.date,
                                                );
                                              }
                                            },
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              child: Text(
                                                '第 $_page / ${detail.totalPages} 页',
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: palette.inkSecondary,
                                                  fontFeatures:
                                                      XTheme.tabularFigures,
                                                ),
                                              ),
                                            ),
                                          ),
                                          OutlinedButton(
                                            onPressed: _page < detail.totalPages
                                                ? () => _loadThread(
                                                      page: _page + 1,
                                                      scrollToTop: true,
                                                    )
                                                : null,
                                            child: const Text('下一页'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),

                                const SliverToBoxAdapter(
                                  child: SizedBox(height: 16),
                                ),
                              ],
                            ),
                            ),
                          ),
          ),

          // Multi-Select Collage Floating Dock OR Borderless Reply Composer
          if (_multiSelectMode)
            _MultiSelectCollageDock(
              selectedCount: _selectedPosts.length,
              onClear: () => setState(_selectedPosts.clear),
              onExit: _toggleMultiSelectMode,
              onGenerate: _selectedPosts.isEmpty ? null : _openCollageShareSheet,
            )
          else
            ThreadReplyComposer(
              controller: _replyController,
              focusNode: _replyFocusNode,
              userName: session.hepanSession?.bbsUsername ??
                  session.bootstrap?.user.username ??
                  '我',
              userUid: session.hepanSession?.bbsUid ?? session.boundBbsUid,
              avatarUrl: session.bootstrap?.user.avatarUrl,
              replyTarget: _replyTarget,
              allowAnonymous: allowAnon,
              isAnonymous: _isAnonymous,
              sending: _sendingReply,
              hasDirectSession: hasDirectSession,
              hasCloudRelay: hasCloudRelay,
              expanded: _composerExpanded,
              onExpand: _expandComposer,
              onCollapse: _collapseComposer,
              onEmojiPanelChanged: (open) => _replyEmojiPanelOpen = open,
              onClearReplyTarget: () => setState(() => _replyTarget = null),
              onToggleAnonymous: (val) => setState(() => _isAnonymous = val),
              onSubmit: _submitReply,
            ),
        ],
      ),
      ),
    );
  }

  bool _isFloorHighlighted(PostItem post) {
    final matchesPid = (_activeHighlightPid ?? '').isNotEmpty &&
        _activeHighlightPid == post.sourcePostId;
    final matchesFloor =
        _activeHighlightFloor != null && _activeHighlightFloor == post.sequenceNo;
    return _pulseHighlighted && (matchesPid || matchesFloor);
  }
}

/// Borderless X-native segmented sort tabs (`正序` / `热门` / `倒序`) paired
/// with lightweight tonal filter capsules (`只看楼主` / `只看有图` / `精华摘要`
/// + dismissible `仅看 @xxx` pill) — all freely combinable!
class _ThreadFilterAndSortBar extends StatelessWidget {
  const _ThreadFilterAndSortBar({
    required this.filter,
    required this.onChanged,
  });

  final ThreadFilterState filter;
  final ValueChanged<ThreadFilterState> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;

    return Container(
      key: const Key('x_thread_filter_sort_bar'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Row 1: Clean borderless sort tabs + active-filter summary
          SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: <Widget>[
                  for (final order in ThreadSortOrder.values)
                    _SortUnderlineTab(
                      key: Key('x_thread_sort_${order.wireValue}'),
                      label: order.label,
                      selected: filter.order == order,
                      onTap: () => onChanged(filter.copyWith(order: order)),
                    ),
                  const Spacer(),
                  if (filter.hasActiveFilters)
                    TextButton(
                      onPressed: () => onChanged(
                        ThreadFilterState(order: filter.order),
                      ),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      child: const Text(
                        '重置筛选',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // Row 2: Lightweight borderless tonal filter capsules (freely combinable)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 9),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  _TonalFilterCapsule(
                    key: const Key('x_thread_filter_only_op'),
                    label: '只看楼主',
                    selected: filter.onlyOp && filter.authorId == null,
                    onTap: () {
                      final nextOnlyOp = !(filter.onlyOp && filter.authorId == null);
                      onChanged(
                        filter.copyWith(
                          onlyOp: nextOnlyOp,
                          clearAuthorFilter: true,
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 8),
                  _TonalFilterCapsule(
                    key: const Key('x_thread_filter_has_images'),
                    label: '只看有图',
                    selected: filter.hasImages,
                    onTap: () => onChanged(
                      filter.copyWith(hasImages: !filter.hasImages),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _TonalFilterCapsule(
                    key: const Key('x_thread_filter_summary'),
                    label: '精华摘要',
                    selected: filter.summary,
                    onTap: () => onChanged(
                      filter.copyWith(summary: !filter.summary),
                    ),
                  ),
                  if (filter.authorId != null && filter.authorId! > 0) ...<Widget>[
                    const SizedBox(width: 8),
                    _TonalFilterCapsule(
                      key: const Key('x_thread_filter_only_author'),
                      label: '仅看 @${filter.authorName ?? 'UID ${filter.authorId}'}',
                      selected: true,
                      showClose: true,
                      onTap: () => onChanged(
                        filter.copyWith(clearAuthorFilter: true),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SortUnderlineTab extends StatelessWidget {
  const _SortUnderlineTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Center(
              child: AnimatedDefaultTextStyle(
                duration: xMotionDuration(context, kFastDuration),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  color: selected ? palette.inkPrimary : palette.inkSecondary,
                ),
                child: Text(label),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedContainer(
                duration: xMotionDuration(context, kFastDuration),
                curve: kEaseOut,
                height: 2.5,
                decoration: BoxDecoration(
                  color: selected ? palette.accent : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TonalFilterCapsule extends StatelessWidget {
  const _TonalFilterCapsule({
    super.key,
    required this.label,
    required this.selected,
    this.showClose = false,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool showClose;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: xMotionDuration(context, kFastDuration),
        curve: kEaseOut,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? palette.accentSoft : palette.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? palette.accent : palette.inkSecondary,
              ),
            ),
            if (showClose) ...<Widget>[
              const SizedBox(width: 4),
              Icon(Icons.close_rounded, size: 13.5, color: palette.accent),
            ],
          ],
        ),
      ),
    );
  }
}

class _MultiSelectCollageDock extends StatelessWidget {
  const _MultiSelectCollageDock({
    required this.selectedCount,
    required this.onClear,
    required this.onExit,
    required this.onGenerate,
  });

  final int selectedCount;
  final VoidCallback onClear;
  final VoidCallback onExit;
  final VoidCallback? onGenerate;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      key: const Key('x_thread_collage_dock'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
          child: Row(
            children: <Widget>[
              Text(
                '已选 $selectedCount 楼',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
              const SizedBox(width: 8),
              if (selectedCount > 0)
                TextButton(
                  onPressed: onClear,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('清空'),
                ),
              const Spacer(),
              OutlinedButton(
                onPressed: onExit,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('退出'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const Key('x_thread_collage_generate_btn'),
                onPressed: onGenerate,
                icon: const Icon(Icons.auto_awesome_mosaic_outlined, size: 17),
                label: const Text('生成拼图'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// OP Post block with flush-right `#1楼` + `···`, full `SelectionArea` copy,
/// authenticated attachment chips (BUG-5), and ONE clean 5-slot X action bar.
class _OpPostBlock extends ConsumerWidget {
  const _OpPostBlock({
    required this.thread,
    required this.post,
    required this.activeFilter,
    required this.hepanUrl,
    required this.highlightQuery,
    required this.highlighted,
    required this.multiSelectMode,
    required this.selectedForCollage,
    required this.onToggleSelect,
    required this.onReplyTap,
    required this.onLikeTap,
    required this.onDislikeTap,
    required this.onBookmarkTap,
    required this.onStartCollage,
    required this.onExportFullMarkdown,
    this.onOnlyThisAuthor,
    this.onMuteAuthor,
    required this.onShowRevisions,
    required this.onQuoteJump,
    required this.onMentionNameTap,
  });

  final ThreadMeta thread;
  final PostItem post;
  final ThreadFilterState activeFilter;
  final String hepanUrl;
  final String highlightQuery;
  final bool highlighted;
  final bool multiSelectMode;
  final bool selectedForCollage;
  final VoidCallback onToggleSelect;
  final VoidCallback onReplyTap;
  final VoidCallback onLikeTap;
  final VoidCallback onDislikeTap;
  final VoidCallback onBookmarkTap;
  final VoidCallback onStartCollage;
  final VoidCallback onExportFullMarkdown;
  final VoidCallback? onOnlyThisAuthor;
  final VoidCallback? onMuteAuthor;
  final VoidCallback onShowRevisions;
  final void Function({int? threadId, int? floor, String? pid}) onQuoteJump;
  final void Function(String username) onMentionNameTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final parsed = BbCodeParser.parse(post.content);
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final scopeTag = 'op:${post.sourcePostId}';
    final extraImages = post.attachments
        .where((a) => a.isImage && !inlineIds.contains(a.attachmentId))
        .map(
          (a) => XMediaItem.fromAttachment(
            a,
            scopeTag: scopeTag,
          ),
        )
        .toList(growable: false);
    final inlineMedia = XBbCodeView.collectInlineMedia(
      parsed,
      scopeTag: scopeTag,
      attachments: post.attachments,
      config: config,
    );
    final fullGallery = <XMediaItem>[...inlineMedia, ...extraImages];
    final nonImageFiles =
        post.attachments.where((a) => !a.isImage).toList(growable: false);
    final fullTime = formatFullTimestamp(post.postedAt ?? thread.createdAt);
    final opAuthor = post.author.isNotEmpty
        ? post.author
        : (thread.author.isNotEmpty ? thread.author : '匿名用户');
    final opAuthorId = post.authorId ?? thread.authorId;
    final opAvatarUrl = post.avatarUrl ?? thread.avatarUrl;
    final sharePayload = XSharePayload(
      threadId: thread.threadId,
      subject: thread.subject,
      forumName: thread.forumName,
      author: opAuthor,
      authorId: opAuthorId,
      avatarUrl: opAvatarUrl,
      isAnonymous: post.isAnonymous,
      sequenceNo: 1,
      postedAt: post.postedAt ?? thread.createdAt,
      rawContent: post.content,
      supportCount: post.supportCount,
      replyCount: thread.replyCount,
      sourcePostId: post.sourcePostId,
      attachments: post.attachments,
      activeFilter: activeFilter,
    );

    final opCard = AnimatedContainer(
      duration: xMotionDuration(context, const Duration(milliseconds: 350)),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      decoration: BoxDecoration(
        color: highlighted
            ? palette.accentSoft.withValues(alpha: 0.38)
            : (selectedForCollage
                ? palette.accentSoft.withValues(alpha: 0.16)
                : palette.surface),
        border: Border(
          left: selectedForCollage
              ? BorderSide(color: palette.accent, width: 3)
              : BorderSide.none,
          bottom: BorderSide(color: palette.divider),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Author header + strictly flush-right #1楼 & more menu
          Row(
            children: <Widget>[
              if (multiSelectMode) ...<Widget>[
                Checkbox(
                  key: Key('x_collage_check_${post.sourcePostId}'),
                  value: selectedForCollage,
                  onChanged: (_) => onToggleSelect(),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 2),
              ],
              XAvatar(
                name: opAuthor,
                authorId: opAuthorId,
                avatarUrl: opAvatarUrl,
                size: 42,
                isAnonymous: post.isAnonymous ||
                    isAnonymousAuthor(name: opAuthor, authorId: opAuthorId),
                onTap: !post.isAnonymous && (opAuthorId ?? 0) > 0
                    ? () => context.push('/author/$opAuthorId')
                    : null,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: MouseRegion(
                            cursor: !post.isAnonymous && (opAuthorId ?? 0) > 0
                                ? SystemMouseCursors.click
                                : MouseCursor.defer,
                            child: GestureDetector(
                              key: const Key('x_op_author_name_tap'),
                              onTap: !post.isAnonymous && (opAuthorId ?? 0) > 0
                                  ? () => context.push('/author/$opAuthorId')
                                  : null,
                              child: Text(
                                opAuthor,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.inkPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '楼主',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      thread.forumName,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '#1楼',
                style: TextStyle(
                  fontSize: 12,
                  color: palette.inkTertiary,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
              _PostMoreMenu(
                payload: sharePayload,
                hepanUrl: hepanUrl,
                isOp: true,
                revisionCount: post.revisionCount,
                onStartCollage: onStartCollage,
                onExportFullMarkdown: onExportFullMarkdown,
                onOnlyThisAuthor: onOnlyThisAuthor,
                onMuteAuthor: onMuteAuthor,
                onShowRevisions: onShowRevisions,
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Full Subject Title + Body inside SelectionArea for native copy
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  thread.subject,
                  style: TextStyle(
                    fontSize: 18.5,
                    fontWeight: FontWeight.w700,
                    height: 1.38,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                XBbCodeView(
                  document: parsed,
                  scopeTag: scopeTag,
                  attachments: post.attachments,
                  extraGalleryItems: extraImages,
                  highlightQuery: highlightQuery,
                  onQuoteJump: onQuoteJump,
                  onMentionNameTap: onMentionNameTap,
                  baseStyle: TextStyle(
                    fontSize: 15.5,
                    height: 1.62,
                    color: palette.inkPrimary,
                  ),
                ),
              ],
            ),
          ),

          if (extraImages.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            XMediaGrid(
              items: extraImages,
              minSingleAspect: 1.0,
              maxSingleHeight: 300.0,
              maxCarouselHeight: 250.0,
              lightboxItems: fullGallery,
              lightboxIndexOffset: inlineMedia.length,
            ),
          ],

          if (nonImageFiles.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            ThreadAttachmentChips(attachments: nonImageFiles),
          ],

          if (thread.poll != null &&
              thread.poll!.options.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _PollCard(poll: thread.poll!),
          ],

          // Timestamp directly below body
          const SizedBox(height: 14),
          Text(
            <String>[
              if (fullTime.isNotEmpty) fullTime,
              if (thread.forumName.isNotEmpty) thread.forumName,
              '#${thread.threadId}',
            ].join(' · '),
            style: TextStyle(
              fontSize: 13,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),

          const SizedBox(height: 10),
          Divider(color: palette.divider, height: 1, thickness: 1),

          // Minimalist X 5-slot OP action bar spanning 100% edge-to-edge
          SizedBox(
            height: 44,
            child: Row(
              key: const Key('x_thread_op_unified_action_bar'),
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Transform.translate(
                  offset: const Offset(-7, 0),
                  child: XActionIconButton(
                    icon: Icons.chat_bubble_outline_rounded,
                    activeColor: palette.actionReply,
                    count: thread.replyCount,
                    tooltip: '回复',
                    semanticLabel: '回复 ${thread.replyCount}',
                    onTap: onReplyTap,
                  ),
                ),
                XActionIconButton(
                  icon: Icons.favorite_border_rounded,
                  activeIcon: Icons.favorite_rounded,
                  activeColor: palette.actionLike,
                  count: post.supportCount,
                  active: post.userReaction == 'support',
                  tooltip: '赞',
                  semanticLabel: '赞 ${post.supportCount}',
                  onTap: onLikeTap,
                ),
                XActionIconButton(
                  icon: Icons.thumb_down_outlined,
                  activeIcon: Icons.thumb_down_rounded,
                  activeColor: palette.actionDislike,
                  count: post.opposeCount,
                  active: post.userReaction == 'against',
                  tooltip: '踩',
                  semanticLabel: '踩 ${post.opposeCount}',
                  onTap: onDislikeTap,
                ),
                XActionIconButton(
                  icon: Icons.bookmark_border_rounded,
                  activeIcon: Icons.bookmark_rounded,
                  activeColor: palette.actionBookmark,
                  active: thread.bookmarked,
                  tooltip: thread.bookmarked ? '取消收藏' : '收藏',
                  semanticLabel: thread.bookmarked ? '已收藏' : '收藏',
                  onTap: onBookmarkTap,
                ),
                Transform.translate(
                  offset: const Offset(7, 0),
                  child: XActionIconButton(
                    icon: Icons.ios_share_rounded,
                    activeColor: palette.actionShare,
                    alignEnd: true,
                    tooltip: '图片分享 / 导出',
                    semanticLabel: '图片分享与导出',
                    onTap: () => showXShareSheet(
                      context,
                      payload: sharePayload,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!multiSelectMode) return opCard;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: Key('x_collage_card_${post.sourcePostId}'),
        behavior: HitTestBehavior.opaque,
        onTap: onToggleSelect,
        child: IgnorePointer(child: opCard),
      ),
    );
  }
}

class _PollCard extends StatelessWidget {
  const _PollCard({required this.poll});

  final PollInfo poll;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final total = poll.options.fold<int>(0, (sum, o) => sum + o.votes);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final opt in poll.options) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          opt.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      if (poll.hasVotes && opt.hasVotes) ...<Widget>[
                        const SizedBox(width: 8),
                        Text(
                          '${opt.votes} 票',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (poll.hasVotes && opt.hasVotes) ...<Widget>[
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: total > 0 ? (opt.votes / total).clamp(0.0, 1.0) : 0,
                        minHeight: 6,
                        backgroundColor: palette.divider,
                        valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          Text(
            '共 ${poll.totalVoters} 人参与 · ${poll.multiple ? '多选（最多 ${poll.maxChoices} 项）' : '单选'}${poll.expired ? ' · 已结束' : ''}',
            style: TextStyle(
              fontSize: 12,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

/// Reply floor tile featuring:
/// - `2px` vertical X conversation connector line (`palette.threadLine`)
/// - Strictly flush-right `#N楼` + `···` menu (solving misalignment!)
/// - Full `SelectionArea` native text selection & copy
/// - Non-image attachment cards with authenticated download (BUG-5!)
/// - Balanced X 5-slot action bar including rich-media Image Share
class _ReplyPostTile extends ConsumerWidget {
  const _ReplyPostTile({
    required this.thread,
    required this.post,
    required this.activeFilter,
    required this.highlightQuery,
    required this.highlighted,
    required this.hasTopConnector,
    required this.hasBottomConnector,
    required this.multiSelectMode,
    required this.selectedForCollage,
    required this.onToggleSelect,
    this.onQuoteExpand,
    required this.onReplyTap,
    required this.onLikeTap,
    required this.onDislikeTap,
    required this.onBookmarkTap,
    required this.onStartCollage,
    required this.onExportFullMarkdown,
    this.onOnlyThisAuthor,
    this.onMuteAuthor,
    required this.onShowRevisions,
    required this.onQuoteJump,
    required this.onMentionNameTap,
  });

  final ThreadMeta thread;
  final PostItem post;
  final ThreadFilterState activeFilter;
  final String highlightQuery;
  final bool highlighted;
  final bool hasTopConnector;
  final bool hasBottomConnector;
  final bool multiSelectMode;
  final bool selectedForCollage;
  final VoidCallback onToggleSelect;
  final VoidCallback? onQuoteExpand;
  final VoidCallback onReplyTap;
  final VoidCallback onLikeTap;
  final VoidCallback onDislikeTap;
  final VoidCallback onBookmarkTap;
  final VoidCallback onStartCollage;
  final VoidCallback onExportFullMarkdown;
  final VoidCallback? onOnlyThisAuthor;
  final VoidCallback? onMuteAuthor;
  final VoidCallback onShowRevisions;
  final void Function({int? threadId, int? floor, String? pid}) onQuoteJump;
  final void Function(String username) onMentionNameTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final parsedRaw = BbCodeParser.parse(post.content);
    final hasDupQuote = post.replyTo != null &&
        parsedRaw.hasDuplicateLeadingQuote(
          pid: post.replyTo!.pid,
          floor: post.replyTo!.floor,
          author: post.replyTo!.author,
          snippet: post.replyTo!.snippet,
        );
    final parsed = hasDupQuote
        ? parsedRaw.mergeLeadingQuoteMetadata(
            pid: post.replyTo!.pid,
            floor: post.replyTo!.floor,
            author: post.replyTo!.author,
          )
        : parsedRaw;
    final showReplyToChip = post.replyTo != null && !hasDupQuote;
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final scopeTag = 'reply:${post.sourcePostId}';
    final extraImages = post.attachments
        .where((a) => a.isImage && !inlineIds.contains(a.attachmentId))
        .map(
          (a) => XMediaItem.fromAttachment(
            a,
            scopeTag: scopeTag,
          ),
        )
        .toList(growable: false);
    final inlineMedia = XBbCodeView.collectInlineMedia(
      parsed,
      scopeTag: scopeTag,
      attachments: post.attachments,
      config: config,
    );
    final fullGallery = <XMediaItem>[...inlineMedia, ...extraImages];
    final nonImageFiles =
        post.attachments.where((a) => !a.isImage).toList(growable: false);
    final timeStr = formatRelativeTime(post.postedAt);
    final isAnon = post.isAnonymous ||
        isAnonymousAuthor(name: post.author, authorId: post.authorId);
    final sharePayload = XSharePayload(
      threadId: thread.threadId,
      subject: thread.subject,
      forumName: thread.forumName,
      author: post.author,
      authorId: post.authorId,
      avatarUrl: post.avatarUrl,
      isAnonymous: isAnon,
      sequenceNo: post.sequenceNo,
      postedAt: post.postedAt,
      rawContent: post.content,
      replyTo: post.replyTo,
      supportCount: post.supportCount,
      sourcePostId: post.sourcePostId,
      attachments: post.attachments,
      activeFilter: activeFilter,
    );

    final replyCard = AnimatedContainer(
      duration: xMotionDuration(context, const Duration(milliseconds: 350)),
      decoration: BoxDecoration(
        color: highlighted
            ? palette.accentSoft.withValues(alpha: 0.40)
            : (selectedForCollage
                ? palette.accentSoft.withValues(alpha: 0.16)
                : null),
        border: Border(
          left: selectedForCollage
              ? BorderSide(color: palette.accent, width: 3)
              : BorderSide.none,
          bottom: BorderSide(color: palette.divider),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (multiSelectMode)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Checkbox(
                key: Key('x_collage_check_${post.sourcePostId}'),
                value: selectedForCollage,
                onChanged: (_) => onToggleSelect(),
                visualDensity: VisualDensity.compact,
              ),
            ),

          // P1-16: Avoid IntrinsicHeight double layout on every reply floor;
          // position the vertical thread connector inside a single-pass Stack.
          Expanded(
            child: Stack(
              children: <Widget>[
                if (hasBottomConnector)
                  Positioned(
                    left: 19,
                    top: hasTopConnector ? 52 : 44,
                    bottom: 0,
                    width: 2,
                    child: Container(
                      key: Key('x_thread_connector_${post.sourcePostId}'),
                      decoration: BoxDecoration(
                        color: palette.threadLine,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 40,
                      child: Column(
                        children: <Widget>[
                          if (hasTopConnector)
                            Container(
                              key: Key(
                                'x_thread_connector_top_${post.sourcePostId}',
                              ),
                              width: 2,
                              height: 8,
                              color: palette.threadLine,
                            ),
                          XAvatar(
                            name: post.author.isEmpty ? '匿名' : post.author,
                            authorId: post.authorId,
                            avatarUrl: post.avatarUrl,
                            isAnonymous: isAnon,
                            onTap: !isAnon && (post.authorId ?? 0) > 0
                                ? () => context.push('/author/${post.authorId}')
                                : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),

                    // Right body column
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                  // Author + badges + relative time + strictly flush-right #N楼 & ···
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Row(
                          children: <Widget>[
                            Flexible(
                              child: MouseRegion(
                                cursor: !isAnon && (post.authorId ?? 0) > 0
                                    ? SystemMouseCursors.click
                                    : MouseCursor.defer,
                                child: GestureDetector(
                                  onTap: !isAnon && (post.authorId ?? 0) > 0
                                      ? () => context
                                          .push('/author/${post.authorId}')
                                      : null,
                                  child: Text(
                                    post.author.isEmpty ? '匿名用户' : post.author,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: palette.inkPrimary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ),
                            if (post.isOp) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '楼主',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ],
                            if (post.isLiveRealtime) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.statusConnected.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '实时',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.statusConnected,
                                  ),
                                ),
                              ),
                            ],
                            if (post.essenceReason != null) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.statusWarning
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  post.essenceReason!,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.statusWarning,
                                  ),
                                ),
                              ),
                            ],
                            if (timeStr.isNotEmpty)
                              Text(
                                ' · $timeStr',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.inkSecondary,
                                  fontFeatures: XTheme.tabularFigures,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '#${post.sequenceNo}楼',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                      _PostMoreMenu(
                        payload: sharePayload,
                        hepanUrl: config.hepanThreadUrl(thread.threadId),
                        revisionCount: post.revisionCount,
                        onStartCollage: onStartCollage,
                        onExportFullMarkdown: onExportFullMarkdown,
                        onOnlyThisAuthor: onOnlyThisAuthor,
                        onMuteAuthor: onMuteAuthor,
                        onShowRevisions: onShowRevisions,
                      ),
                    ],
                  ),

                  // Threaded replyTo chip (suppressed when the post's BBCode body
                  // already starts with a duplicate BbQuoteNode for the same floor)
                  if (showReplyToChip) ...<Widget>[
                    const SizedBox(height: 5),
                    GestureDetector(
                      onTap: onQuoteExpand,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceElevated,
                            border: Border(
                              left: BorderSide(
                                color: palette.threadLine,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            '回复 @${post.replyTo!.author}'
                            '${post.replyTo!.floor != null ? ' · #${post.replyTo!.floor}楼' : ''}'
                            '${post.replyTo!.snippet.isNotEmpty ? '：${post.replyTo!.snippet}' : ''}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 5),

                  // Floor body (fully selectable & copyable via SelectionArea!)
                  SelectionArea(
                    child: XBbCodeView(
                      document: parsed,
                      scopeTag: scopeTag,
                      attachments: post.attachments,
                      extraGalleryItems: extraImages,
                      highlightQuery: highlightQuery,
                      onQuoteJump: onQuoteJump,
                      onMentionNameTap: onMentionNameTap,
                      baseStyle: TextStyle(
                        fontSize: 15,
                        height: 1.58,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),

                  if (extraImages.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 9),
                    XMediaGrid(
                      items: extraImages,
                      minSingleAspect: 1.0,
                      maxSingleHeight: 280.0,
                      lightboxItems: fullGallery,
                      lightboxIndexOffset: inlineMedia.length,
                    ),
                  ],

                  // BUG-5 fix: render non-image attachment cards on reply floors too!
                  if (nonImageFiles.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    ThreadAttachmentChips(attachments: nonImageFiles),
                  ],

                  const SizedBox(height: 5),

                  // Full-width edge-to-edge X 5-slot reply action bar
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Transform.translate(
                        offset: const Offset(-5, 0),
                        child: XActionIconButton(
                          icon: Icons.chat_bubble_outline_rounded,
                          activeColor: palette.actionReply,
                          count: post.crossReplyCount > 0
                              ? post.crossReplyCount
                              : null,
                          iconSize: 17,
                          compact: true,
                          tooltip: '回复此楼层',
                          semanticLabel: '回复 #${post.sequenceNo}楼',
                          onTap: onReplyTap,
                        ),
                      ),
                      XActionIconButton(
                        icon: Icons.favorite_border_rounded,
                        activeIcon: Icons.favorite_rounded,
                        activeColor: palette.actionLike,
                        count: post.supportCount,
                        active: post.userReaction == 'support',
                        iconSize: 17,
                        compact: true,
                        tooltip: '赞',
                        semanticLabel: '赞 ${post.supportCount}',
                        onTap: onLikeTap,
                      ),
                      XActionIconButton(
                        icon: Icons.thumb_down_outlined,
                        activeIcon: Icons.thumb_down_rounded,
                        activeColor: palette.actionDislike,
                        count: post.opposeCount,
                        active: post.userReaction == 'against',
                        iconSize: 17,
                        compact: true,
                        tooltip: '踩',
                        semanticLabel: '踩 ${post.opposeCount}',
                        onTap: onDislikeTap,
                      ),
                      XActionIconButton(
                        icon: Icons.bookmark_border_rounded,
                        activeIcon: Icons.bookmark_rounded,
                        activeColor: palette.actionBookmark,
                        active: post.bookmarked,
                        iconSize: 17,
                        compact: true,
                        tooltip: post.bookmarked ? '取消收藏楼层' : '收藏楼层',
                        semanticLabel: '收藏楼层',
                        onTap: onBookmarkTap,
                      ),
                      Transform.translate(
                        offset: const Offset(5, 0),
                        child: XActionIconButton(
                          icon: Icons.ios_share_rounded,
                          activeColor: palette.actionShare,
                          iconSize: 16.5,
                          compact: true,
                          alignEnd: true,
                          tooltip: '图片分享 / 导出',
                          semanticLabel: '分享 #${post.sequenceNo}楼',
                          onTap: () => showXShareSheet(
                            context,
                            payload: sharePayload,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!multiSelectMode) return replyCard;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: Key('x_collage_card_${post.sourcePostId}'),
        behavior: HitTestBehavior.opaque,
        onTap: onToggleSelect,
        child: IgnorePointer(child: replyCard),
      ),
    );
  }
}

class _PostMoreMenu extends ConsumerWidget {
  const _PostMoreMenu({
    required this.payload,
    required this.hepanUrl,
    this.isOp = false,
    this.revisionCount = 0,
    required this.onStartCollage,
    required this.onExportFullMarkdown,
    this.onOnlyThisAuthor,
    this.onMuteAuthor,
    required this.onShowRevisions,
  });

  final XSharePayload payload;
  final String hepanUrl;
  final bool isOp;
  final int revisionCount;
  final VoidCallback onStartCollage;
  final VoidCallback onExportFullMarkdown;
  final VoidCallback? onOnlyThisAuthor;
  final VoidCallback? onMuteAuthor;
  final VoidCallback onShowRevisions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);

    return PopupMenuButton<String>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.divider),
      ),
      child: SizedBox(
        width: 26,
        height: 20,
        child: Center(
          child: Icon(
            Icons.more_horiz_rounded,
            size: 17,
            color: palette.inkSecondary,
          ),
        ),
      ),
        onSelected: (value) async {
          switch (value) {
            case 'share_image':
              await showXShareSheet(context, payload: payload);
            case 'collage':
              onStartCollage();
            case 'only_author':
              onOnlyThisAuthor?.call();
            case 'revisions':
              onShowRevisions();
            case 'copy_text':
              await Clipboard.setData(ClipboardData(text: payload.plainText));
              ref.read(xToastProvider.notifier).show(
                    '已复制楼层正文',
                    kind: XToastKind.success,
                  );
            case 'export_full_md':
              onExportFullMarkdown();
            case 'copy_link':
              await Clipboard.setData(
                ClipboardData(text: payload.archiveUrl(config)),
              );
              ref.read(xToastProvider.notifier).show(
                    '已复制归档链接',
                    kind: XToastKind.success,
                  );
            case 'open_hepan':
              final uri = Uri.tryParse(hepanUrl);
              if (uri != null) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            case 'mute_author':
              onMuteAuthor?.call();
          }
        },
        itemBuilder: (context) => <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            value: 'share_image',
            child: Row(
              children: <Widget>[
                Icon(Icons.image_outlined, size: 17, color: palette.inkPrimary),
                const SizedBox(width: 10),
                const Text('图片分享'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'collage',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.collections_outlined,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('多选楼层拼图'),
              ],
            ),
          ),
          if (onOnlyThisAuthor != null)
            PopupMenuItem<String>(
              value: 'only_author',
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.person_search_outlined,
                    size: 17,
                    color: palette.inkPrimary,
                  ),
                  const SizedBox(width: 10),
                  const Text('只看 TA'),
                ],
              ),
            ),
          PopupMenuItem<String>(
            value: 'revisions',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.history_rounded,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                Text(
                  revisionCount > 0 ? '查看编辑历史 ($revisionCount)' : '查看编辑历史',
                ),
              ],
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'copy_text',
            child: Row(
              children: <Widget>[
                Icon(Icons.copy_rounded, size: 17, color: palette.inkPrimary),
                const SizedBox(width: 10),
                const Text('复制文字'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'export_full_md',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.description_outlined,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('导出完整 Markdown'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'copy_link',
            child: Row(
              children: <Widget>[
                Icon(Icons.link_rounded, size: 17, color: palette.inkPrimary),
                const SizedBox(width: 10),
                const Text('复制链接'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'open_hepan',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.open_in_new_rounded,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('原站查看'),
              ],
            ),
          ),
          if (onMuteAuthor != null) ...<PopupMenuEntry<String>>[
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'mute_author',
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.block_rounded,
                    size: 17,
                    color: palette.statusError,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    isOp ? '屏蔽楼主' : '屏蔽此作者',
                    style: TextStyle(color: palette.statusError),
                  ),
                ],
              ),
            ),
          ],
        ],
    );
  }
}
