part of 'bookmarks_screen.dart';

class _HistoryListPane extends ConsumerStatefulWidget {
  const _HistoryListPane();

  @override
  ConsumerState<_HistoryListPane> createState() => _HistoryListPaneState();
}

const List<(String, String)> _kHistoryFilterOptions = <(String, String)>[
  ('all', '全部历史'),
  ('updated', '有新回复'),
];

const List<(String, String)> _kHistorySortOptions = <(String, String)>[
  ('recent', '最近阅读'),
  ('latest', '最新回复'),
  ('unread', '未读优先'),
];

abstract class _HistoryListPaneStateBase
    extends ConsumerState<_HistoryListPane> {

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  String _filter = 'all';
  String _sort = 'recent';
  bool _loading = true;
  bool _loadingMore = false;
  bool _batchMode = false;
  int _page = 1;
  int _historyLoadSeq = 0;
  bool _hasMore = false;
  int _total = 0;
  String? _loadError;

  List<HistoryItem> _items = const <HistoryItem>[];
  final Set<int> _selectedThreadIds = <int>{};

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

  String get _sortLabel {
    for (final opt in _kHistorySortOptions) {
      if (opt.$1 == _sort) return opt.$2;
    }
    return '最近阅读';
  }

  void _onScroll() {
    if (_loading || _loadingMore || !_hasMore) return;
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 260) {
      unawaited(_load(reset: false));
    }
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _loadError = null;
        _page = 1;
        _selectedThreadIds.clear();
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final reqSeq = ++_historyLoadSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted || _historyLoadSeq != reqSeq) return;
      final q = _searchController.text.trim().toLowerCase();
      final demo = DemoFixtures.feedCards
          .map(
            (c) => HistoryItem(
              threadId: c.threadId,
              subject: c.subject,
              forumName: c.forumName,
              author: c.author,
              lastFloor: c.readProgress?.lastFloor ?? 1,
              unreadReplies: c.readProgress?.unreadReplies ?? 0,
              visitedAt: c.latestPostAt,
              hasUpdates: (c.readProgress?.unreadReplies ?? 0) > 0,
            ),
          )
          .where((item) {
            if (_filter == 'updated' && !item.hasUpdates) return false;
            if (q.isNotEmpty && !item.subject.toLowerCase().contains(q)) {
              return false;
            }
            return true;
          })
          .toList(growable: false);
      setState(() {
        _items = demo;
        _total = demo.length;
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() {
        _items = const <HistoryItem>[];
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
      final resp = await ref.read(fuckUestcClientProvider).fetchHistoryParity(
            filter: _filter,
            sort: _sort,
            query: _searchController.text.trim().isEmpty
                ? null
                : _searchController.text.trim(),
            page: targetPage,
          );
      if (!mounted || _historyLoadSeq != reqSeq) return;
      setState(() {
        _page = resp.page;
        _total = resp.total;
        _hasMore = resp.hasMore;
        _items = reset ? resp.items : <HistoryItem>[..._items, ...resp.items];
        _loadError = null;
        _loading = false;
        _loadingMore = false;
      });
    } on FuckUestcApiException catch (err) {
      if (mounted && _historyLoadSeq == reqSeq) {
        setState(() {
          _loadError = err.message;
          _loading = false;
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted && _historyLoadSeq == reqSeq) {
        setState(() {
          _loadError = '加载阅读历史失败，请检查网络后重试。';
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _markReadSingle(HistoryItem item) async {
    final prev = _items;
    setState(() {
      _items = _items
          .map(
            (e) => e.threadId == item.threadId
                ? e.copyWith(unreadReplies: 0, hasUpdates: false)
                : e,
          )
          .toList(growable: false);
    });
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show('已标记为已读');
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).bulkUpdateHistory(
            action: 'dismiss',
            threadIds: <int>[item.threadId],
          );
      ref
          .read(xToastProvider.notifier)
          .show('已标记为已读', kind: XToastKind.success);
    } catch (_) {
      if (mounted) {
        setState(() => _items = prev);
        ref
            .read(xToastProvider.notifier)
            .show('标记已读失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _removeHistoryItems(List<int> threadIds) async {
    if (threadIds.isEmpty) return;
    final idSet = threadIds.toSet();
    final prev = _items;
    setState(() {
      _items = _items
          .where((e) => !idSet.contains(e.threadId))
          .toList(growable: false);
      _selectedThreadIds.removeAll(idSet);
      _batchMode = false;
    });

    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '已删除 ${threadIds.length} 条阅读历史',
            actionLabel: '撤销',
            onAction: () {
              if (mounted) setState(() => _items = prev);
            },
          );
      return;
    }

    try {
      final snapshots = await ref
          .read(fuckUestcClientProvider)
          .bulkUpdateHistory(action: 'remove', threadIds: threadIds);
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已删除 ${threadIds.length} 条阅读历史',
            actionLabel: snapshots.isNotEmpty ? '撤销' : null,
            onAction: snapshots.isEmpty
                ? null
                : () async {
                    try {
                      await ref
                          .read(fuckUestcClientProvider)
                          .restoreHistoryEntries(snapshots);
                      if (mounted) {
                        unawaited(_load(reset: true));
                        ref.read(xToastProvider.notifier).show(
                              '已恢复阅读历史',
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
    } catch (_) {
      if (mounted) {
        setState(() => _items = prev);
        ref
            .read(xToastProvider.notifier)
            .show('删除阅读历史失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _dismissSelectedOrAll({required bool all}) async {
    final ids = all ? const <int>[] : _selectedThreadIds.toList(growable: false);
    if (!all && ids.isEmpty) return;

    if (ref.read(authSessionProvider).isDemoMode) {
      setState(() {
        _items = _items
            .map(
              (e) => (all || _selectedThreadIds.contains(e.threadId))
                  ? e.copyWith(unreadReplies: 0, hasUpdates: false)
                  : e,
            )
            .toList(growable: false);
        _selectedThreadIds.clear();
        _batchMode = false;
      });
      ref.read(xToastProvider.notifier).show('已标记为已读', kind: XToastKind.success);
      return;
    }

    try {
      await ref.read(fuckUestcClientProvider).bulkUpdateHistory(
            action: all ? 'dismiss_all' : 'dismiss',
            threadIds: ids,
          );
      if (!mounted) return;
      setState(() {
        _selectedThreadIds.clear();
        _batchMode = false;
      });
      await _load(reset: true);
      ref
          .read(xToastProvider.notifier)
          .show('已更新已读状态', kind: XToastKind.success);
    } catch (_) {
      ref.read(xToastProvider.notifier).show('标已读失败', kind: XToastKind.error);
    }
  }

  Future<void> _clearAllHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空全部阅读历史？'),
        content: const Text('将清空账号下所有阅读记录与续读进度，此操作不可撤销。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm_clear_history_btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    if (ref.read(authSessionProvider).isDemoMode) {
      setState(() {
        _items = const <HistoryItem>[];
        _total = 0;
        _hasMore = false;
        _selectedThreadIds.clear();
        _batchMode = false;
      });
      ref.read(xToastProvider.notifier).show(
            '已清空全部阅读历史',
            kind: XToastKind.success,
          );
      return;
    }

    try {
      await ref.read(fuckUestcClientProvider).clearAllHistory();
      if (!mounted) return;
      setState(() {
        _items = const <HistoryItem>[];
        _total = 0;
        _hasMore = false;
        _selectedThreadIds.clear();
        _batchMode = false;
      });
      ref.read(xToastProvider.notifier).show(
            '已清空全部阅读历史',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '清空阅读历史失败',
            kind: XToastKind.error,
          );
    }
  }
}

class _HistoryListPaneState extends _HistoryListPaneStateBase
    with _HistoryPaneViewMixin {
  @override
  Widget build(BuildContext context) => _buildHistoryPane(context);
}
