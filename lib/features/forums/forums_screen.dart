import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

/// Forums directory + single-forum X timeline screen.
class ForumsScreen extends ConsumerStatefulWidget {
  const ForumsScreen({super.key, this.initialForumId});

  final int? initialForumId;

  @override
  ConsumerState<ForumsScreen> createState() => _ForumsScreenState();
}

class _ForumsScreenState extends ConsumerState<ForumsScreen> {
  final TextEditingController _filterController = TextEditingController();
  int? _selectedForumId;
  String _selectedForumName = '';
  String _sort = 'latest';
  bool _loadingFeed = false;
  List<FeedCardItem> _forumFeed = const <FeedCardItem>[];

  @override
  void initState() {
    super.initState();
    if (widget.initialForumId != null && widget.initialForumId! > 0) {
      _selectedForumId = widget.initialForumId;
      unawaited(_loadForumFeed(widget.initialForumId!));
    }
  }

  @override
  void didUpdateWidget(covariant ForumsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialForumId != null &&
        widget.initialForumId != oldWidget.initialForumId) {
      _selectedForumId = widget.initialForumId;
      unawaited(_loadForumFeed(widget.initialForumId!));
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  Future<void> _loadForumFeed(int forumId) async {
    setState(() => _loadingFeed = true);
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      final filtered = DemoFixtures.feedCards
          .where((c) => c.forumId == forumId)
          .toList(growable: false);
      final forum = DemoFixtures.forums
          .where((f) => f.forumId == forumId)
          .firstOrNull;
      if (!mounted) return;
      setState(() {
        _selectedForumName = forum?.forumName ?? '版面 #$forumId';
        _forumFeed = filtered.isEmpty ? DemoFixtures.feedCards : filtered;
        _loadingFeed = false;
      });
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchLatestFeed(
            forumId: forumId,
            sort: _sort,
          );
      if (!mounted) return;
      setState(() {
        _forumFeed = resp.items;
        if (_selectedForumName.isEmpty && resp.items.isNotEmpty) {
          _selectedForumName = resp.items.first.forumName;
        }
        _loadingFeed = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loadingFeed = false);
      }
    }
  }

  Future<void> _toggleForumFavorite(ForumItem forum) async {
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            forum.isFavorite ? '已取消常逛（演示）' : '已设为常逛版面（演示）',
          );
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).updateForumPreference(
            forumId: forum.forumId,
            action: forum.isFavorite ? 'unfavorite' : 'favorite',
          );
      ref.invalidate(forumsDirectoryProvider);
      ref.read(xToastProvider.notifier).show(
            forum.isFavorite ? '已取消常逛版面' : '已加入常逛版面',
            kind: XToastKind.success,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '更新版面偏好失败',
            kind: XToastKind.error,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;

    if (_selectedForumId != null) {
      return Column(
        children: <Widget>[
          SafeArea(
            bottom: false,
            child: Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    tooltip: '返回版面目录',
                    onPressed: () {
                      setState(() {
                        _selectedForumId = null;
                        _selectedForumName = '';
                      });
                    },
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      _selectedForumName.isEmpty
                          ? '版面 #$_selectedForumId'
                          : _selectedForumName,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: palette.inkPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  SegmentedButton<String>(
                    segments: const <ButtonSegment<String>>[
                      ButtonSegment<String>(value: 'latest', label: Text('最新回复')),
                      ButtonSegment<String>(value: 'created', label: Text('最新发布')),
                    ],
                    selected: <String>{_sort},
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onSelectionChanged: (sel) {
                      setState(() => _sort = sel.first);
                      unawaited(_loadForumFeed(_selectedForumId!));
                    },
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _loadingFeed
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _forumFeed.isEmpty
                    ? Center(
                        child: Text(
                          '该版面暂无归档帖子',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: () => _loadForumFeed(_selectedForumId!),
                        child: ListView.builder(
                          itemCount: _forumFeed.length,
                          itemBuilder: (context, index) =>
                              XFeedCard(item: _forumFeed[index]),
                        ),
                      ),
          ),
        ],
      );
    }

    final forumsAsync = ref.watch(forumsDirectoryProvider);
    final query = _filterController.text.trim().toLowerCase();

    return Column(
      children: <Widget>[
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '版面目录',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _filterController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: '筛选清水河畔版面…',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: palette.inkSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Divider(color: palette.divider, height: 1),
        Expanded(
          child: forumsAsync.when(
            data: (forums) {
              final filtered = query.isEmpty
                  ? forums
                  : forums
                      .where(
                        (f) =>
                            f.forumName.toLowerCase().contains(query) ||
                            (f.forumPath ?? '').toLowerCase().contains(query),
                      )
                      .toList(growable: false);
              if (filtered.isEmpty) {
                return Center(
                  child: Text(
                    forums.isEmpty ? '登录后浏览全部版面' : '没有匹配的版面',
                    style: TextStyle(color: palette.inkSecondary),
                  ),
                );
              }
              return ListView.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final forum = filtered[index];
                  return XHoverSurface(
                    onTap: () {
                      setState(() {
                        _selectedForumId = forum.forumId;
                        _selectedForumName = forum.forumName;
                      });
                      unawaited(_loadForumFeed(forum.forumId));
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        border:
                            Border(bottom: BorderSide(color: palette.divider)),
                      ),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: palette.accentSoft,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              forum.forumName.isEmpty
                                  ? '#'
                                  : forum.forumName.substring(0, 1),
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: palette.accent,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  forum.forumName,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.inkPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${formatCompactCount(forum.threadCount)} 主题 · ${formatCompactCount(forum.replyCount)} 回复',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: palette.inkSecondary,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: forum.isFavorite ? '取消常逛' : '加入常逛',
                            onPressed: () => _toggleForumFavorite(forum),
                            icon: Icon(
                              forum.isFavorite
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              color: forum.isFavorite
                                  ? palette.statusWarning
                                  : palette.inkSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
            loading: () =>
                const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            error: (_, __) => Center(
              child: FilledButton(
                onPressed: () => ref.invalidate(forumsDirectoryProvider),
                child: const Text('重试加载版面'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
