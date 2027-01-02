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

part 'thread_op_card.dart';
part 'thread_reply_card.dart';
part 'thread_screen_actions.dart';
part 'thread_screen_read_sync.dart';
part 'thread_screen_view.dart';
part 'thread_sheets.dart';

const int _maxMultiSelectFloors = 18;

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

abstract class _ThreadScreenStateBase extends ConsumerState<ThreadScreen>
    with WidgetsBindingObserver {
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

  bool _triedPidFallback = false;

  void _onThreadScroll();
  void _flushPendingReadWatermarkOnExit();
  Future<void> _syncReadWatermark({
    required ThreadDetailResponse detail,
    required int floor,
    required int page,
  });
  Future<void> _overlayLiveHepanPage({required bool forceRefresh});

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
      if (err.isNotFound &&
          widget.threadId > 0 &&
          !_triedPidFallback &&
          _detail == null &&
          (widget.highlightPid ?? '').isEmpty &&
          widget.targetFloor == null) {
        _triedPidFallback = true;
        final redirected = await _tryResolveBarePidFallback(reqSeq);
        if (redirected || !mounted || _loadSeq != reqSeq) return;
      }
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

  Future<bool> _tryResolveBarePidFallback(int reqSeq) async {
    final router = GoRouter.maybeOf(context);
    if (router == null) return false;
    final pidStr = '${widget.threadId}';
    try {
      final res =
          await ref.read(fuckUestcClientProvider).resolveGotoPost(pidStr);
      if (!mounted || _loadSeq != reqSeq) return false;
      if (res != null &&
          res.threadId > 0 &&
          res.threadId != widget.threadId) {
        final targetPid = res.postId.isNotEmpty ? res.postId : pidStr;
        if (!res.archived &&
            res.localUrl.isEmpty &&
            res.sourceUrl.isNotEmpty) {
          unawaited(router.pushReplacement<void>('/goto/$targetPid'));
        } else {
          unawaited(
            router.pushReplacement<void>(
              '/thread/${res.threadId}?pid=$targetPid',
            ),
          );
        }
        return true;
      }
    } catch (_) {
      // Fall through to optional direct-mode lookup or standard 404 UI.
    }
    if (!mounted || _loadSeq != reqSeq) return false;
    final session = ref.read(authSessionProvider);
    if (session.hepanSession != null && session.hepanSession!.isValid) {
      try {
        final direct = await ref
            .read(hepanDirectClientProvider)
            .findPostLocation(widget.threadId);
        if (!mounted || _loadSeq != reqSeq) return false;
        if (direct != null &&
            direct.threadId > 0 &&
            direct.threadId != widget.threadId) {
          unawaited(
            router.pushReplacement<void>(
              '/thread/${direct.threadId}?pid=$pidStr',
            ),
          );
          return true;
        }
      } catch (_) {
        // Fall back to standard 404 error UI.
      }
    }
    return false;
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

  bool _isFloorHighlighted(PostItem post) {
    final matchesPid = (_activeHighlightPid ?? '').isNotEmpty &&
        _activeHighlightPid == post.sourcePostId;
    final matchesFloor =
        _activeHighlightFloor != null && _activeHighlightFloor == post.sequenceNo;
    return _pulseHighlighted && (matchesPid || matchesFloor);
  }
}

class _ThreadScreenState extends _ThreadScreenStateBase
    with
        _ThreadScreenReadSyncMixin,
        _ThreadScreenActionsMixin,
        _ThreadScreenSheetsMixin,
        _ThreadScreenViewMixin {
  @override
  Widget build(BuildContext context) => _buildThreadScaffold(context);
}

bool _isDirectReplyTo(PostItem reply, PostItem target) {
  final r = reply.replyTo;
  if (r == null) return false;
  if (r.pid.isNotEmpty) {
    return r.pid == target.sourcePostId;
  }
  return r.floor != null &&
      target.sequenceNo > 0 &&
      r.floor == target.sequenceNo;
}
