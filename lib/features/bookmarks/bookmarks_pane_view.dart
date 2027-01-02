part of 'bookmarks_screen.dart';

mixin _BookmarksPaneViewMixin
    on _BookmarksListPaneStateBase, _BookmarksPaneActionsMixin {
  Widget _buildBookmarksPane(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (!next.canBrowse && prev?.canBrowse == true) {
        _loadSeq++;
        setState(() {
          _items = const <BookmarkItem>[];
          _tags = const <BookmarkTagCount>[];
          _selectedKeys.clear();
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

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Row 1: X pill search + Sort menu + overflow menu (batch/export/tags)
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
                        hintText: '搜索收藏与笔记…',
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
                  PopupMenuButton<String>(
                    tooltip: '排序：$_sortLabel',
                    icon: Icon(
                      Icons.sort_rounded,
                      size: 20,
                      color: _sort == 'pinned_newest'
                          ? palette.inkSecondary
                          : palette.accent,
                    ),
                    onSelected: (value) {
                      if (_sort == value) return;
                      setState(() => _sort = value);
                      unawaited(_load(reset: true));
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      for (final opt in _kBookmarkSortOptions)
                        CheckedPopupMenuItem<String>(
                          value: opt.$1,
                          checked: _sort == opt.$1,
                          child: Text(opt.$2),
                        ),
                    ],
                  ),
                  PopupMenuButton<String>(
                    tooltip: '更多操作',
                    icon: _exporting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            _batchMode
                                ? Icons.close_rounded
                                : Icons.more_horiz_rounded,
                            size: 20,
                            color: _batchMode
                                ? palette.accent
                                : palette.inkSecondary,
                          ),
                    onSelected: (action) {
                      if (action == 'batch') {
                        setState(() {
                          _batchMode = !_batchMode;
                          _selectedKeys.clear();
                        });
                      } else if (action == 'tags') {
                        unawaited(_manageTagsDialog());
                      } else if (action == 'markdown' || action == 'json') {
                        unawaited(_exportBookmarks(action));
                      }
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(
                        value: 'batch',
                        child: Text(_batchMode ? '退出批量管理' : '批量管理'),
                      ),
                      if (_tags.isNotEmpty)
                        const PopupMenuItem<String>(
                          value: 'tags',
                          child: Text('管理收藏标签'),
                        ),
                      const PopupMenuDivider(),
                      const PopupMenuItem<String>(
                        value: 'markdown',
                        child: Text('导出为 Markdown'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'json',
                        child: Text('导出为 JSON'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Row 2: Single clean borderless strip (Type + 仅置顶 + optional #tags)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final opt in _kBookmarkTypeOptions)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: _CompactFilterPill(
                          label: opt.$2,
                          selected: _type == opt.$1,
                          onTap: () {
                            if (_type == opt.$1) return;
                            setState(() => _type = opt.$1);
                            unawaited(_load(reset: true));
                          },
                        ),
                      ),
                    Container(
                      width: 1,
                      height: 14,
                      margin: const EdgeInsets.symmetric(horizontal: 6),
                      color: palette.divider,
                    ),
                    _CompactFilterPill(
                      label: '仅置顶',
                      selected: _pinnedOnly,
                      accentStyle: true,
                      onTap: () {
                        setState(() => _pinnedOnly = !_pinnedOnly);
                        unawaited(_load(reset: true));
                      },
                    ),
                    for (final tag in _tags)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: _CompactFilterPill(
                          label: '#${tag.name} ${tag.count}',
                          selected: _activeTag == tag.name,
                          accentStyle: true,
                          onTap: () {
                            setState(
                              () => _activeTag =
                                  _activeTag == tag.name ? null : tag.name,
                            );
                            unawaited(_load(reset: true));
                          },
                        ),
                      ),
                  ],
                ),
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
                        '还没有符合条件的收藏',
                        style: TextStyle(color: palette.inkSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _load(reset: true),
                      child: ListView.builder(
                        controller: _scrollController,
                        itemCount: _items.length + (_loadingMore || _hasMore ? 1 : 0),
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
                          final bm = _items[index];
                          final key = _itemKey(bm);
                          final selected = _selectedKeys.contains(key);
                          return _BookmarkTile(
                            item: bm,
                            batchMode: _batchMode,
                            selected: selected,
                            onTap: () {
                              if (_batchMode) {
                                setState(() {
                                  if (selected) {
                                    _selectedKeys.remove(key);
                                  } else {
                                    _selectedKeys.add(key);
                                  }
                                });
                                return;
                              }
                              final suffix = bm.sourcePostId != null &&
                                      bm.sourcePostId!.isNotEmpty
                                  ? '?pid=${bm.sourcePostId}'
                                  : (bm.floor != null
                                      ? '?floor=${bm.floor}'
                                      : '');
                              unawaited(
                                context.push('/thread/${bm.threadId}$suffix'),
                              );
                            },
                            onEdit: () => _editMeta(bm),
                            onRemove: () => _removeSingle(bm),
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
                        if (_selectedKeys.length == _items.length) {
                          _selectedKeys.clear();
                        } else {
                          _selectedKeys.addAll(_items.map(_itemKey));
                        }
                      });
                    },
                    child: Text(
                      _selectedKeys.length == _items.length ? '全不选' : '全选',
                    ),
                  ),
                  Text(
                    '已选 ${_selectedKeys.length}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _selectedKeys.isEmpty
                        ? null
                        : () => _runBulkAction('pin'),
                    child: const Text('置顶'),
                  ),
                  TextButton(
                    onPressed: _selectedKeys.isEmpty
                        ? null
                        : () => _runBulkAction('add_tags'),
                    child: const Text('打标'),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: palette.statusError,
                    ),
                    onPressed: _selectedKeys.isEmpty
                        ? null
                        : () => _runBulkAction('delete'),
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

class _BookmarkTile extends StatelessWidget {
  const _BookmarkTile({
    required this.item,
    required this.batchMode,
    required this.selected,
    required this.onTap,
    required this.onEdit,
    required this.onRemove,
  });

  final BookmarkItem item;
  final bool batchMode;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return XHoverSurface(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? palette.accentSoft.withValues(alpha: 0.35) : null,
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (batchMode) ...<Widget>[
              Padding(
                padding: const EdgeInsets.only(right: 10, top: 2),
                child: Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 20,
                  color: selected ? palette.accent : palette.inkTertiary,
                ),
              ),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      if (item.pinned) ...<Widget>[
                        Icon(
                          Icons.push_pin_rounded,
                          size: 14,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (item.type == 'floor' || item.floor != null) ...<Widget>[
                        Text(
                          '${item.floor != null ? '#${item.floor}楼' : '楼层'} · ',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: palette.accent,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                      Flexible(
                        child: Text(
                          '${item.forumName.isEmpty ? '收藏' : item.forumName}'
                          '${item.author.isNotEmpty ? ' · ${item.author}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.inkSecondary,
                          ),
                        ),
                      ),
                      const Spacer(),
                      if (!batchMode) ...<Widget>[
                        IconButton(
                          tooltip: '编辑标签与笔记',
                          visualDensity: VisualDensity.compact,
                          onPressed: onEdit,
                          icon: Icon(
                            Icons.edit_note_rounded,
                            size: 19,
                            color: palette.inkSecondary,
                          ),
                        ),
                        IconButton(
                          tooltip: '移除收藏',
                          visualDensity: VisualDensity.compact,
                          onPressed: onRemove,
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: palette.inkSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    item.subject,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: palette.inkPrimary,
                    ),
                  ),
                  if (item.excerpt.isNotEmpty &&
                      item.type == 'floor') ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      item.excerpt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                  if (item.note.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        item.note,
                        style: TextStyle(
                          fontSize: 13,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ),
                  ],
                  if (item.tags.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: <Widget>[
                        for (final t in item.tags)
                          Text(
                            '#$t',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
