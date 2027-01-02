part of 'thread_screen.dart';

mixin _ThreadScreenSheetsMixin
    on _ThreadScreenStateBase, _ThreadScreenActionsMixin {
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
