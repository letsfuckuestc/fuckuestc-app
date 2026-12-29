import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

/// Bookmarks (tags / pinned / notes) & Reading History screen.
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
          child: TabBarView(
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
  final TextEditingController _searchController = TextEditingController();
  bool _loading = true;
  bool _pinnedOnly = false;
  String? _activeTag;
  List<BookmarkTagCount> _tags = const <BookmarkTagCount>[];
  List<BookmarkItem> _items = const <BookmarkItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _tags = const <BookmarkTagCount>[
          BookmarkTagCount(name: '求职', count: 1),
          BookmarkTagCount(name: '干饭', count: 1),
        ];
        _items = <BookmarkItem>[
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
        ];
        _loading = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() => _loading = false);
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchBookmarks(
            tag: _activeTag,
            query: _searchController.text.trim().isEmpty
                ? null
                : _searchController.text.trim(),
            pinned: _pinnedOnly ? true : null,
          );
      if (!mounted) return;
      setState(() {
        _tags = resp.userTags;
        _items = resp.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                controller: tagsCtrl,
                decoration: const InputDecoration(
                  labelText: '标签（逗号分隔）',
                  hintText: '例如：求职, 经验, 必看',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: '个人笔记',
                  hintText: '写点备忘…',
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('置顶此收藏'),
                value: pinned,
                onChanged: (v) => setDialogState(() => pinned = v),
              ),
            ],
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
          await _load();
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
                (e) => e.threadId == bm.threadId
                    ? e.copyWith(
                        note: noteCtrl.text.trim(),
                        pinned: pinned,
                        tags: parsedTags,
                      )
                    : e,
              )
              .toList(growable: false);
        });
      }
      ref.read(xToastProvider.notifier).show('已更新收藏备注', kind: XToastKind.success);
    }

    noteCtrl.dispose();
    tagsCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load());
      }
    });
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                controller: _searchController,
                onSubmitted: (_) => _load(),
                decoration: InputDecoration(
                  hintText: '搜索我的收藏与笔记…',
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: palette.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    FilterChip(
                      label: const Text('仅置顶'),
                      selected: _pinnedOnly,
                      visualDensity: VisualDensity.compact,
                      onSelected: (v) {
                        setState(() => _pinnedOnly = v);
                        unawaited(_load());
                      },
                    ),
                    const SizedBox(width: 8),
                    for (final tag in _tags)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('#${tag.name} (${tag.count})'),
                          selected: _activeTag == tag.name,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) {
                            setState(
                              () => _activeTag =
                                  _activeTag == tag.name ? null : tag.name,
                            );
                            unawaited(_load());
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
              : _items.isEmpty
                  ? Center(
                      child: Text(
                        '还没有收藏帖子',
                        style: TextStyle(color: palette.inkSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final bm = _items[index];
                          return XHoverSurface(
                            onTap: () => context.push(
                              '/thread/${bm.threadId}${bm.floor != null ? '?floor=${bm.floor}' : ''}',
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: palette.divider),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      if (bm.pinned) ...<Widget>[
                                        Icon(
                                          Icons.push_pin_rounded,
                                          size: 14,
                                          color: palette.accent,
                                        ),
                                        const SizedBox(width: 4),
                                      ],
                                      Text(
                                        bm.forumName.isEmpty
                                            ? '收藏'
                                            : bm.forumName,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: palette.inkSecondary,
                                        ),
                                      ),
                                      if (bm.author.isNotEmpty)
                                        Text(
                                          ' · ${bm.author}',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: palette.inkSecondary,
                                          ),
                                        ),
                                      const Spacer(),
                                      IconButton(
                                        tooltip: '编辑标签与笔记',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => _editMeta(bm),
                                        icon: Icon(
                                          Icons.edit_note_rounded,
                                          size: 19,
                                          color: palette.inkSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    bm.subject,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w600,
                                      color: palette.inkPrimary,
                                    ),
                                  ),
                                  if (bm.note.isNotEmpty) ...<Widget>[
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
                                        bm.note,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.inkPrimary,
                                        ),
                                      ),
                                    ),
                                  ],
                                  if (bm.tags.isNotEmpty) ...<Widget>[
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      children: <Widget>[
                                        for (final t in bm.tags)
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
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}

class _HistoryListPane extends ConsumerStatefulWidget {
  const _HistoryListPane();

  @override
  ConsumerState<_HistoryListPane> createState() => _HistoryListPaneState();
}

class _HistoryListPaneState extends ConsumerState<_HistoryListPane> {
  String _filter = 'all';
  bool _loading = true;
  List<HistoryItem> _items = const <HistoryItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _items = DemoFixtures.feedCards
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
            .toList(growable: false);
        _loading = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() => _loading = false);
      return;
    }

    try {
      final resp = await ref
          .read(fuckUestcClientProvider)
          .fetchHistory(filter: _filter);
      if (!mounted) return;
      setState(() {
        _items = resp.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load());
      }
    });
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: <Widget>[
              for (final entry in const <(String, String)>[
                ('all', '全部历史'),
                ('updated', '有新回复'),
                ('unread', '未读完'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(entry.$2),
                    selected: _filter == entry.$1,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() => _filter = entry.$1);
                      unawaited(_load());
                    },
                  ),
                ),
            ],
          ),
        ),
        Divider(color: palette.divider, height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _items.isEmpty
                  ? Center(
                      child: Text(
                        '暂无阅读历史',
                        style: TextStyle(color: palette.inkSecondary),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          return XHoverSurface(
                            onTap: () => context.push(
                              '/thread/${item.threadId}?floor=${item.lastFloor}',
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(color: palette.divider),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                        formatRelativeTime(item.visitedAt),
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: palette.inkSecondary,
                                          fontFeatures: XTheme.tabularFigures,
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
                                          fontFeatures: XTheme.tabularFigures,
                                        ),
                                      ),
                                      if (item.unreadReplies > 0) ...<Widget>[
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette.accentSoft,
                                            borderRadius:
                                                BorderRadius.circular(999),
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
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}
