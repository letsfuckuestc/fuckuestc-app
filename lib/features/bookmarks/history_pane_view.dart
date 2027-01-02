part of 'bookmarks_screen.dart';

mixin _HistoryPaneViewMixin on _HistoryListPaneStateBase {
  Widget _buildHistoryPane(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (!next.canBrowse && prev?.canBrowse == true) {
        _historyLoadSeq++;
        setState(() {
          _items = const <HistoryItem>[];
          _selectedThreadIds.clear();
          _batchMode = false;
          _total = 0;
          _hasMore = false;
          _loadError = null;
          _loading = false;
          _loadingMore = false;
        });
      } else if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load(reset: true));
      }
    });

    // Clear unread reply badge ONLY after ThreadScreen confirms a genuine load
    // & read-progress sync (prevents clearing badges on failed/offline loads).
    ref.listen<({int threadId, int lastFloor, int seq})?>(
      threadReadSyncedProvider,
      (_, next) {
        if (next == null || !mounted) return;
        final idx = _items.indexWhere((e) => e.threadId == next.threadId);
        if (idx < 0) return;
        final cur = _items[idx];
        final updatedFloor =
            next.lastFloor > cur.lastFloor ? next.lastFloor : cur.lastFloor;
        setState(() {
          _items = _items
              .map(
                (e) => e.threadId == next.threadId
                    ? e.copyWith(
                        lastFloor: updatedFloor,
                        unreadReplies: 0,
                        hasUpdates: false,
                      )
                    : e,
              )
              .toList(growable: false);
        });
      },
    );

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: Column(
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _load(reset: true),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: palette.surfaceElevated,
                        hintText: '搜索阅读历史…',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(999),
                          borderSide: BorderSide(
                            color: palette.accent,
                            width: 1.5,
                          ),
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: palette.inkSecondary,
                        ),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 16),
                                onPressed: () {
                                  _searchController.clear();
                                  unawaited(_load(reset: true));
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: _batchMode ? '退出批量管理' : '批量管理',
                    onPressed: () {
                      setState(() {
                        _batchMode = !_batchMode;
                        _selectedThreadIds.clear();
                      });
                    },
                    icon: Icon(
                      _batchMode
                          ? Icons.close_rounded
                          : Icons.checklist_rounded,
                      size: 20,
                      color: _batchMode ? palette.accent : palette.inkSecondary,
                    ),
                  ),
                  IconButton(
                    key: const Key('clear_all_history_btn'),
                    tooltip: '清空全部历史',
                    onPressed: _items.isEmpty ? null : _clearAllHistory,
                    icon: Icon(
                      Icons.delete_sweep_outlined,
                      size: 20,
                      color: _items.isEmpty
                          ? palette.inkTertiary
                          : palette.statusError,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  for (final entry in _kHistoryFilterOptions)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: _CompactFilterPill(
                        label: entry.$2,
                        selected: _filter == entry.$1,
                        onTap: () {
                          if (_filter == entry.$1) return;
                          setState(() => _filter = entry.$1);
                          unawaited(_load(reset: true));
                        },
                      ),
                    ),
                  const Spacer(),
                  PopupMenuButton<String>(
                    tooltip: '排序方式',
                    onSelected: (value) {
                      if (_sort == value) return;
                      setState(() => _sort = value);
                      unawaited(_load(reset: true));
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      for (final opt in _kHistorySortOptions)
                        CheckedPopupMenuItem<String>(
                          value: opt.$1,
                          checked: _sort == opt.$1,
                          child: Text(opt.$2),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.sort_rounded,
                            size: 15,
                            color: palette.inkSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _sortLabel,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Divider(color: palette.divider, height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : (_items.isEmpty && _loadError != null)
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _loadError!,
                              textAlign: TextAlign.center,
                              style: TextStyle(color: palette.inkSecondary),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: () => unawaited(_load(reset: true)),
                              child: const Text('重试'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : _items.isEmpty
                  ? Center(
                      child: Text(
                        '暂无阅读历史',
                        style: TextStyle(color: palette.inkSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _load(reset: true),
                      child: ListView.builder(
                        controller: _scrollController,
                        itemCount:
                            _items.length + (_loadingMore || _hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index >= _items.length) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Center(
                                child: _loadingMore
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : TextButton(
                                        onPressed: () => _load(reset: false),
                                        child: Text('加载更多（共 $_total 条）'),
                                      ),
                              ),
                            );
                          }
                          final item = _items[index];
                          final selected =
                              _selectedThreadIds.contains(item.threadId);
                          return XHoverSurface(
                            onTap: () {
                              if (_batchMode) {
                                setState(() {
                                  if (selected) {
                                    _selectedThreadIds.remove(item.threadId);
                                  } else {
                                    _selectedThreadIds.add(item.threadId);
                                  }
                                });
                                return;
                              }
                              unawaited(
                                context.push(
                                  '/thread/${item.threadId}?floor=${item.lastFloor}',
                                ),
                              );
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: selected
                                    ? palette.accentSoft.withValues(alpha: 0.35)
                                    : null,
                                border: Border(
                                  bottom: BorderSide(color: palette.divider),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  if (_batchMode)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        right: 10,
                                        top: 2,
                                      ),
                                      child: Icon(
                                        selected
                                            ? Icons.check_circle_rounded
                                            : Icons
                                                .radio_button_unchecked_rounded,
                                        size: 20,
                                        color: selected
                                            ? palette.accent
                                            : palette.inkTertiary,
                                      ),
                                    ),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Row(
                                          children: <Widget>[
                                            Text(
                                              item.forumName,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: palette.inkSecondary,
                                              ),
                                            ),
                                            const Spacer(),
                                            Text(
                                              formatRelativeTime(
                                                item.visitedAt,
                                              ),
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: palette.inkSecondary,
                                                fontFeatures:
                                                    XTheme.tabularFigures,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          item.subject,
                                          style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: palette.inkPrimary,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Row(
                                          children: <Widget>[
                                            Text(
                                              '上次读到 #${item.lastFloor}楼',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                color: palette.inkSecondary,
                                                fontFeatures:
                                                    XTheme.tabularFigures,
                                              ),
                                            ),
                                            if (item.unreadReplies > 0) ...<Widget>[
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 7,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: palette.accentSoft,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    999,
                                                  ),
                                                ),
                                                child: Text(
                                                  '+${item.unreadReplies} 新回复',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: palette.accent,
                                                    fontFeatures:
                                                        XTheme.tabularFigures,
                                                  ),
                                                ),
                                              ),
                                            ],
                                            const Spacer(),
                                            if (!_batchMode) ...<Widget>[
                                              if (item.unreadReplies > 0)
                                                IconButton(
                                                  tooltip: '标为已读',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  onPressed: () =>
                                                      _markReadSingle(item),
                                                  icon: Icon(
                                                    Icons.done_all_rounded,
                                                    size: 18,
                                                    color: palette.accent,
                                                  ),
                                                ),
                                              IconButton(
                                                tooltip: '删除此条历史',
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onPressed: () =>
                                                    _removeHistoryItems(
                                                  <int>[item.threadId],
                                                ),
                                                icon: Icon(
                                                  Icons.delete_outline_rounded,
                                                  size: 18,
                                                  color: palette.inkSecondary,
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
        if (_batchMode)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              border: Border(top: BorderSide(color: palette.divider)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: <Widget>[
                  TextButton(
                    onPressed: () {
                      setState(() {
                        if (_selectedThreadIds.length == _items.length) {
                          _selectedThreadIds.clear();
                        } else {
                          _selectedThreadIds.addAll(
                            _items.map((e) => e.threadId),
                          );
                        }
                      });
                    },
                    child: Text(
                      _selectedThreadIds.length == _items.length ? '全不选' : '全选',
                    ),
                  ),
                  Text(
                    '已选 ${_selectedThreadIds.length}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => _dismissSelectedOrAll(all: true),
                    child: const Text('全部标已读'),
                  ),
                  TextButton(
                    onPressed: _selectedThreadIds.isEmpty
                        ? null
                        : () => _dismissSelectedOrAll(all: false),
                    child: const Text('标已读'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: palette.statusError,
                    ),
                    onPressed: _selectedThreadIds.isEmpty
                        ? null
                        : () => _removeHistoryItems(
                              _selectedThreadIds.toList(growable: false),
                            ),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
