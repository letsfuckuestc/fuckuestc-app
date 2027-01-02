part of 'thread_screen.dart';

final Map<String, DateTime> _lastReportedPageAt = <String, DateTime>{};

mixin _ThreadScreenReadSyncMixin on _ThreadScreenStateBase {
  @override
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

  @override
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

  @override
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

  @override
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
}
