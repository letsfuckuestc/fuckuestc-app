part of 'thread_screen.dart';

mixin _ThreadScreenViewMixin
    on
        _ThreadScreenStateBase,
        _ThreadScreenReadSyncMixin,
        _ThreadScreenActionsMixin,
        _ThreadScreenSheetsMixin {
  Widget _buildThreadScaffold(BuildContext context) {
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
}
