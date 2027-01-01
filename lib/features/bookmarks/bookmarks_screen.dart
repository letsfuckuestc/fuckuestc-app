import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

/// Bookmarks (type tabs / valid sorts / tags / notes / undo remove / batch ops
/// / export) & Reading History (pagination / undo delete / mark-read / clear
/// all) screen with full Web parity.
class BookmarksScreen extends ConsumerStatefulWidget {
  const BookmarksScreen({super.key, this.initialTab = 'bookmarks'});

  final String initialTab;

  @override
  ConsumerState<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends ConsumerState<BookmarksScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      initialIndex: widget.initialTab == 'history' ? 1 : 0,
      vsync: this,
    );
  }

  @override
  void didUpdateWidget(covariant BookmarksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      _tabController.index = widget.initialTab == 'history' ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Column(
      children: <Widget>[
        SafeArea(
          bottom: false,
          child: Container(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: TabBar(
              controller: _tabController,
              tabs: const <Tab>[
                Tab(text: '收藏'),
                Tab(text: '阅读历史'),
              ],
            ),
          ),
        ),
        Expanded(
          child: XAnimatedTabView(
            controller: _tabController,
            children: const <Widget>[
              _BookmarksListPane(),
              _HistoryListPane(),
            ],
          ),
        ),
      ],
    );
  }
}

class _BookmarksListPane extends ConsumerStatefulWidget {
  const _BookmarksListPane();

  @override
  ConsumerState<_BookmarksListPane> createState() => _BookmarksListPaneState();
}

class _BookmarksListPaneState extends ConsumerState<_BookmarksListPane> {
  static const List<(String, String)> _typeOptions = <(String, String)>[
    ('all', '全部'),
    ('thread', '主题'),
    ('floor', '楼层'),
  ];

  static const List<(String, String)> _sortOptions = <(String, String)>[
    ('pinned_newest', '置顶优先'),
    ('newest', '最新收藏'),
    ('oldest', '最早收藏'),
    ('updated', '帖子更新'),
  ];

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
    for (final entry in _sortOptions) {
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

  Future<void> _manageTagsDialog() async {
    if (_tags.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('管理收藏标签'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final t in _tags)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('#${t.name}'),
                    subtitle: Text('${t.count} 条收藏'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          tooltip: '重命名',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _renameTag(t.name);
                          },
                        ),
                        IconButton(
                          tooltip: '删除标签',
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _deleteTag(t.name);
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _renameTag(String oldName) async {
    final ctrl = TextEditingController(text: oldName);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重命名标签 #$oldName'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '新标签名'),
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
    );
    final nextName = ctrl.text.trim();
    ctrl.dispose();
    if (confirmed != true || nextName.isEmpty || nextName == oldName) return;
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).manageBookmarkTag(
            action: 'rename',
            name: oldName,
            newName: nextName,
          );
      if (_activeTag == oldName) _activeTag = nextName;
      await _load(reset: true);
      ref.read(xToastProvider.notifier).show(
            '标签已重命名为 #$nextName',
            kind: XToastKind.success,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '重命名标签失败',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _deleteTag(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除标签 #$name？'),
        content: const Text('仅从所有收藏中移除该标签，不会删除收藏本身。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).manageBookmarkTag(
            action: 'delete',
            name: name,
          );
      if (_activeTag == name) _activeTag = null;
      await _load(reset: true);
      ref.read(xToastProvider.notifier).show(
            '已删除标签 #$name',
            kind: XToastKind.success,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '删除标签失败',
            kind: XToastKind.error,
          );
    }
  }

  List<({int threadId, String? sourcePostId})> _selectedTargets() {
    final out = <({int threadId, String? sourcePostId})>[];
    for (final bm in _items) {
      if (_selectedKeys.contains(_itemKey(bm))) {
        out.add((threadId: bm.threadId, sourcePostId: bm.sourcePostId));
      }
    }
    return out;
  }

  Future<void> _runBulkAction(String action) async {
    final targets = _selectedTargets();
    if (targets.isEmpty) return;

    List<String>? tags;
    if (action == 'add_tags') {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('为 ${targets.length} 条收藏批量打标'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '输入标签（逗号分隔）',
              hintText: '例如：精华, 归档',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('应用'),
            ),
          ],
        ),
      );
      final parsed = ctrl.text
          .split(RegExp(r'[,，]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      ctrl.dispose();
      if (ok != true || parsed.isEmpty) return;
      tags = parsed;
    } else if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('删除已选 ${targets.length} 条收藏？'),
          content: const Text('批量删除后将从收藏夹移除所选条目。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认删除'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }

    if (ref.read(authSessionProvider).isDemoMode) {
      setState(() {
        if (action == 'delete') {
          _items = _items
              .where((e) => !_selectedKeys.contains(_itemKey(e)))
              .toList(growable: false);
        } else if (action == 'pin') {
          _items = _items
              .map(
                (e) => _selectedKeys.contains(_itemKey(e))
                    ? e.copyWith(pinned: true)
                    : e,
              )
              .toList(growable: false);
        } else if (action == 'add_tags' && tags != null) {
          _items = _items
              .map(
                (e) => _selectedKeys.contains(_itemKey(e))
                    ? e.copyWith(
                        tags: <String>{...e.tags, ...tags!}.toList(),
                      )
                    : e,
              )
              .toList(growable: false);
        }
        _selectedKeys.clear();
        _batchMode = false;
      });
      ref
          .read(xToastProvider.notifier)
          .show('批量操作已完成', kind: XToastKind.success);
      return;
    }

    try {
      await ref.read(fuckUestcClientProvider).bulkUpdateBookmarks(
            action: action,
            items: targets,
            tags: tags,
          );
      if (!mounted) return;
      setState(() {
        _selectedKeys.clear();
        _batchMode = false;
      });
      await _load(reset: true);
      ref
          .read(xToastProvider.notifier)
          .show('已批量处理 ${targets.length} 条收藏', kind: XToastKind.success);
    } on FuckUestcApiException catch (err) {
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '批量操作失败',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _exportBookmarks(String format) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      late final String text;
      final ext = format == 'json' ? 'json' : 'md';
      if (ref.read(authSessionProvider).isDemoMode) {
        text = format == 'json'
            ? const JsonEncoder.withIndent('  ')
                .convert(_items.map((e) => e.toJson()).toList())
            : _items
                .map((e) => '- [${e.subject}](/thread/${e.threadId}) ${e.note}')
                .join('\n');
      } else {
        final bytes = await ref
            .read(fuckUestcClientProvider)
            .exportBookmarksBytes(
              format: format,
              type: _type,
              sort: _sort,
              tag: _activeTag,
              query: _searchController.text.trim().isEmpty
                  ? null
                  : _searchController.text.trim(),
              pinned: _pinnedOnly ? true : null,
            );
        text = utf8.decode(bytes, allowMalformed: true);
      }

      String? savedPath;
      if (!kIsWeb && Platform.environment['FLUTTER_TEST'] != 'true') {
        try {
          final dir = await getApplicationDocumentsDirectory();
          final exportDir = Directory(p.join(dir.path, 'Qingshuihepan'));
          await exportDir.create(recursive: true);
          final stamp = DateTime.now().millisecondsSinceEpoch;
          final outFile = File(
            p.join(exportDir.path, 'bookmarks_$stamp.$ext'),
          );
          await outFile.writeAsString(text, flush: true);
          savedPath = outFile.path;
        } catch (_) {
          // Clipboard fallback still succeeds below.
        }
      }
      var copiedToClipboard = false;
      if (text.length <= 500000) {
        try {
          await Clipboard.setData(ClipboardData(text: text));
          copiedToClipboard = true;
        } catch (_) {
          copiedToClipboard = false;
        }
      }
      if (!mounted) return;
      final label = format == 'json' ? 'JSON' : 'Markdown';
      if (savedPath == null && !copiedToClipboard) {
        ref.read(xToastProvider.notifier).show(
              text.length > 500000
                  ? '导出内容过大无法复制剪贴板，且本地文件写入失败'
                  : '导出 $label 失败：无法保存文件或写入剪贴板',
              kind: XToastKind.error,
            );
      } else if (savedPath != null && copiedToClipboard) {
        ref.read(xToastProvider.notifier).show(
              '已导出 $label 并复制剪贴板（${p.basename(savedPath)}）',
              kind: XToastKind.success,
            );
      } else if (savedPath != null) {
        ref.read(xToastProvider.notifier).show(
              '已导出 $label 到本地文件（${p.basename(savedPath)}）',
              kind: XToastKind.success,
            );
      } else {
        ref.read(xToastProvider.notifier).show(
              '已导出 $label 到剪贴板',
              kind: XToastKind.success,
            );
      }
    } on FuckUestcApiException catch (err) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.error,
            );
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '导出收藏失败',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                      for (final opt in _sortOptions)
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
                    for (final opt in _typeOptions)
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

class _HistoryListPane extends ConsumerStatefulWidget {
  const _HistoryListPane();

  @override
  ConsumerState<_HistoryListPane> createState() => _HistoryListPaneState();
}

class _HistoryListPaneState extends ConsumerState<_HistoryListPane> {
  static const List<(String, String)> _filterOptions = <(String, String)>[
    ('all', '全部历史'),
    ('updated', '有新回复'),
  ];

  static const List<(String, String)> _sortOptions = <(String, String)>[
    ('recent', '最近阅读'),
    ('latest', '最新回复'),
    ('unread', '未读优先'),
  ];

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
    for (final opt in _sortOptions) {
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

  @override
  Widget build(BuildContext context) {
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
                  for (final entry in _filterOptions)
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
                      for (final opt in _sortOptions)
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

class _CompactFilterPill extends StatelessWidget {
  const _CompactFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentStyle = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool accentStyle;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final bg = selected
        ? (accentStyle ? palette.accentSoft : palette.surfaceElevated)
        : Colors.transparent;
    final fg = selected
        ? (accentStyle ? palette.accent : palette.inkPrimary)
        : palette.inkSecondary;

    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: fg,
            fontFeatures: XTheme.tabularFigures,
          ),
        ),
      ),
    );
  }
}
