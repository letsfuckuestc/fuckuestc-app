part of 'bookmarks_screen.dart';

class _BookmarksListPane extends ConsumerStatefulWidget {
  const _BookmarksListPane();

  @override
  ConsumerState<_BookmarksListPane> createState() => _BookmarksListPaneState();
}

const List<(String, String)> _kBookmarkTypeOptions = <(String, String)>[
  ('all', '全部'),
  ('thread', '主题'),
  ('floor', '楼层'),
];

const List<(String, String)> _kBookmarkSortOptions = <(String, String)>[
  ('pinned_newest', '置顶优先'),
  ('newest', '最新收藏'),
  ('oldest', '最早收藏'),
  ('updated', '帖子更新'),
];

abstract class _BookmarksListPaneStateBase
    extends ConsumerState<_BookmarksListPane> {

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  bool _loading = true;
  bool _loadingMore = false;
  bool _exporting = false;
  bool _pinnedOnly = false;
  bool _batchMode = false;
  String _type = 'all';
  String _sort = 'pinned_newest';
  String? _activeTag;

  int _page = 1;
  bool _hasMore = false;
  int _total = 0;
  String? _loadError;

  List<BookmarkTagCount> _tags = const <BookmarkTagCount>[];
  List<BookmarkItem> _items = const <BookmarkItem>[];
  final Set<String> _selectedKeys = <String>{};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _itemKey(BookmarkItem bm) =>
      '${bm.threadId}:${(bm.sourcePostId ?? '').trim()}';

  String get _sortLabel {
    for (final entry in _kBookmarkSortOptions) {
      if (entry.$1 == _sort) return entry.$2;
    }
    return '置顶优先';
  }

  void _onScroll() {
    if (_loading || _loadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 260) {
      unawaited(_load(reset: false));
    }
  }

  int _loadSeq = 0;

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _loadError = null;
        _page = 1;
        _selectedKeys.clear();
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final reqSeq = ++_loadSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted || _loadSeq != reqSeq) return;
      final demoItems = <BookmarkItem>[
        BookmarkItem(
          id: 1,
          threadId: DemoFixtures.feedCards.first.threadId,
          subject: DemoFixtures.feedCards.first.subject,
          forumName: DemoFixtures.feedCards.first.forumName,
          author: DemoFixtures.feedCards.first.author,
          excerpt: DemoFixtures.feedCards.first.excerpt,
          tags: const <String>['求职'],
          note: '秋招重要薪资参考',
          pinned: true,
          replyCount: DemoFixtures.feedCards.first.replyCount,
        ),
        BookmarkItem(
          id: 2,
          threadId: DemoFixtures.feedCards.last.threadId,
          sourcePostId: '41912999',
          type: 'floor',
          floor: 18,
          subject: DemoFixtures.feedCards.last.subject,
          forumName: DemoFixtures.feedCards.last.forumName,
          author: DemoFixtures.feedCards.last.author,
          excerpt: '这一楼整理的避坑清单很有用。',
          tags: const <String>['干饭'],
          note: '楼层收藏示例',
          replyCount: DemoFixtures.feedCards.last.replyCount,
        ),
      ].where((bm) {
        if (_type == 'thread' && bm.type == 'floor') return false;
        if (_type == 'floor' && bm.type != 'floor') return false;
        if (_pinnedOnly && !bm.pinned) return false;
        if (_activeTag != null && !bm.tags.contains(_activeTag)) return false;
        final q = _searchController.text.trim().toLowerCase();
        if (q.isNotEmpty &&
            !bm.subject.toLowerCase().contains(q) &&
            !bm.note.toLowerCase().contains(q)) {
          return false;
        }
        return true;
      }).toList(growable: false);

      setState(() {
        _tags = const <BookmarkTagCount>[
          BookmarkTagCount(name: '求职', count: 1),
          BookmarkTagCount(name: '干饭', count: 1),
        ];
        _items = demoItems;
        _total = demoItems.length;
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() {
        _items = const <BookmarkItem>[];
        _tags = const <BookmarkTagCount>[];
        _total = 0;
        _hasMore = false;
        _loadError = null;
        _loading = false;
        _loadingMore = false;
      });
      return;
    }

    final targetPage = reset ? 1 : (_page + 1);
    try {
      final resp = await ref
          .read(fuckUestcClientProvider)
          .fetchBookmarksParity(
            type: _type,
            sort: _sort,
            tag: _activeTag,
            query: _searchController.text.trim().isEmpty
                ? null
                : _searchController.text.trim(),
            pinned: _pinnedOnly ? true : null,
            page: targetPage,
          );
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _tags = resp.userTags;
        _page = resp.page;
        _total = resp.total;
        _hasMore = resp.hasMore;
        _items = reset
            ? resp.items
            : <BookmarkItem>[..._items, ...resp.items];
        _loadError = null;
        _loading = false;
        _loadingMore = false;
      });
    } on FuckUestcApiException catch (err) {
      if (mounted && _loadSeq == reqSeq) {
        setState(() {
          _loadError = err.message;
          _loading = false;
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted && _loadSeq == reqSeq) {
        setState(() {
          _loadError = '加载收藏列表失败，请检查网络后重试。';
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _removeSingle(BookmarkItem bm) async {
    final key = _itemKey(bm);
    final prevItems = _items;
    setState(() {
      _items = _items.where((e) => _itemKey(e) != key).toList(growable: false);
      _selectedKeys.remove(key);
      if (_total > 0) _total -= 1;
    });

    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '已移除收藏',
            actionLabel: '撤销',
            onAction: () {
              if (mounted) {
                setState(() {
                  _items = prevItems;
                  _total = prevItems.length;
                });
              }
            },
          );
      return;
    }

    try {
      final snapshot = await ref.read(fuckUestcClientProvider).removeBookmark(
            threadId: bm.threadId,
            sourcePostId: bm.sourcePostId,
          );
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已移除收藏',
            actionLabel: snapshot != null ? '撤销' : null,
            onAction: snapshot == null
                ? null
                : () async {
                    try {
                      await ref
                          .read(fuckUestcClientProvider)
                          .restoreBookmark(snapshot);
                      if (mounted) {
                        unawaited(_load(reset: true));
                        ref.read(xToastProvider.notifier).show(
                              '已恢复收藏',
                              kind: XToastKind.success,
                            );
                      }
                    } catch (_) {
                      ref.read(xToastProvider.notifier).show(
                            '撤销恢复失败',
                            kind: XToastKind.error,
                          );
                    }
                  },
          );
    } on FuckUestcApiException catch (err) {
      if (mounted) {
        setState(() => _items = prevItems);
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.error,
            );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _items = prevItems);
        ref.read(xToastProvider.notifier).show(
              '移除收藏失败',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _editMeta(BookmarkItem bm) async {
    final noteCtrl = TextEditingController(text: bm.note);
    final tagsCtrl = TextEditingController(text: bm.tags.join(', '));
    var pinned = bm.pinned;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('编辑收藏标签与笔记'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextField(
                  controller: tagsCtrl,
                  decoration: const InputDecoration(
                    labelText: '标签（逗号分隔）',
                    hintText: '例如：求职, 经验, 必看',
                  ),
                ),
                if (_tags.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final t in _tags.take(10))
                        ActionChip(
                          visualDensity: VisualDensity.compact,
                          label: Text('#${t.name}'),
                          onPressed: () {
                            final existing = tagsCtrl.text
                                .split(RegExp(r'[,，]'))
                                .map((e) => e.trim())
                                .where((e) => e.isNotEmpty)
                                .toList();
                            if (!existing.contains(t.name)) {
                              existing.add(t.name);
                              tagsCtrl.text = existing.join(', ');
                            }
                          },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: noteCtrl,
                  maxLines: 3,
                  maxLength: 100,
                  decoration: const InputDecoration(
                    labelText: '个人笔记',
                    hintText: '写点备忘…',
                  ),
                ),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('置顶此收藏'),
                  value: pinned,
                  onChanged: (v) => setDialogState(() => pinned = v),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (saved == true && mounted) {
      final parsedTags = tagsCtrl.text
          .split(RegExp(r'[,，]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      if (!ref.read(authSessionProvider).isDemoMode) {
        try {
          await ref.read(fuckUestcClientProvider).updateBookmarkMeta(
                threadId: bm.threadId,
                sourcePostId: bm.sourcePostId,
                note: noteCtrl.text.trim(),
                pinned: pinned,
                tags: parsedTags,
              );
          await _load(reset: true);
          ref
              .read(xToastProvider.notifier)
              .show('已更新收藏备注', kind: XToastKind.success);
        } on FuckUestcApiException catch (err) {
          ref.read(xToastProvider.notifier).show(
                err.message,
                kind: XToastKind.error,
              );
        } catch (_) {
          ref.read(xToastProvider.notifier).show(
                '保存收藏备注失败',
                kind: XToastKind.error,
              );
        }
      } else {
        setState(() {
          _items = _items
              .map(
                (e) => _itemKey(e) == _itemKey(bm)
                    ? e.copyWith(
                        note: noteCtrl.text.trim(),
                        pinned: pinned,
                        tags: parsedTags,
                      )
                    : e,
              )
              .toList(growable: false);
        });
        ref
            .read(xToastProvider.notifier)
            .show('已更新收藏备注', kind: XToastKind.success);
      }
    }

    noteCtrl.dispose();
    tagsCtrl.dispose();
  }
}

class _BookmarksListPaneState extends _BookmarksListPaneStateBase
    with _BookmarksPaneActionsMixin, _BookmarksPaneViewMixin {
  @override
  Widget build(BuildContext context) => _buildBookmarksPane(context);
}
