part of 'feed_screen.dart';

mixin _FeedTabPaneActionsMixin on _FeedTabPaneStateBase {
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
}
