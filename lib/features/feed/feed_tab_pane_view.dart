part of 'feed_screen.dart';

mixin _FeedTabPaneViewMixin
    on _FeedTabPaneStateBase, _FeedTabPaneActionsMixin {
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

  Widget _buildFeedTabPane(BuildContext context) {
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
