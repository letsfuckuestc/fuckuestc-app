import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

enum _DirectoryFilter {
  all('全部版面'),
  favorites('常逛'),
  muted('已屏蔽');

  const _DirectoryFilter(this.label);

  final String label;
}

/// Forums directory + single-forum X timeline screen:
/// - Directory displays real favorite & muted badges (merged with
///   `GET /api/forum-preferences/state`, BUG-7 fixed)
/// - Favorite / mute toggles via `POST /api/forum-preferences/item` (BUG-1 fixed)
/// - Single-forum timeline supports infinite scroll pagination, sort modes
///   (`最新回复` / `最新发布` / `精华`), `仅看未读`, in-forum search jump, and
///   mark-forum-all-read with undo toast.
class ForumsScreen extends ConsumerStatefulWidget {
  const ForumsScreen({super.key, this.initialForumId});

  final int? initialForumId;

  @override
  ConsumerState<ForumsScreen> createState() => _ForumsScreenState();
}

class _ForumsScreenState extends ConsumerState<ForumsScreen> {
  final TextEditingController _filterController = TextEditingController();
  final ScrollController _feedScrollController = ScrollController();

  _DirectoryFilter _directoryFilter = _DirectoryFilter.all;
  final Map<int, ({bool isFavorite, bool isMuted})> _prefOverrides =
      <int, ({bool isFavorite, bool isMuted})>{};

  int? _selectedForumId;
  String _selectedForumName = '';
  String _sort = 'latest'; // latest | created | quality
  bool _unreadOnly = false;

  bool _loadingFeed = false;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _page = 1;
  bool _dismissingRead = false;
  List<FeedCardItem> _forumFeed = const <FeedCardItem>[];

  late final Map<int, bool Function()> _branchBackHandlers;
  late final bool Function() _branchBackHandler = _handleBranchBack;

  bool _handleBranchBack() {
    if (_selectedForumId == null) return false;
    setState(() {
      _selectedForumId = null;
      _selectedForumName = '';
    });
    return true;
  }

  @override
  void initState() {
    super.initState();
    _branchBackHandlers = ref.read(mobileBranchBackHandlersProvider);
    _branchBackHandlers[2] = _branchBackHandler;
    _feedScrollController.addListener(_onFeedScroll);
    if (widget.initialForumId != null && widget.initialForumId! > 0) {
      _selectedForumId = widget.initialForumId;
      unawaited(_loadForumFeed(widget.initialForumId!, page: 1, append: false));
    }
  }

  @override
  void didUpdateWidget(covariant ForumsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialForumId != null &&
        widget.initialForumId != oldWidget.initialForumId) {
      _selectedForumId = widget.initialForumId;
      unawaited(_loadForumFeed(widget.initialForumId!, page: 1, append: false));
    }
  }

  @override
  void dispose() {
    if (identical(_branchBackHandlers[2], _branchBackHandler)) {
      _branchBackHandlers.remove(2);
    }
    _filterController.dispose();
    _feedScrollController
      ..removeListener(_onFeedScroll)
      ..dispose();
    super.dispose();
  }

  void _onFeedScroll() {
    if (_selectedForumId == null || _loadingMore || !_hasMore || _loadingFeed) {
      return;
    }
    if (!_feedScrollController.hasClients) return;
    final pos = _feedScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(
        _loadForumFeed(_selectedForumId!, page: _page + 1, append: true),
      );
    }
  }

  ForumItem _applyPrefOverride(ForumItem raw) {
    final ov = _prefOverrides[raw.forumId];
    if (ov == null) return raw;
    return raw.copyWith(isFavorite: ov.isFavorite, isMuted: ov.isMuted);
  }

  ForumItem? _currentSelectedForum(List<ForumItem> forums) {
    final fid = _selectedForumId;
    if (fid == null) return null;
    for (final f in forums) {
      if (f.forumId == fid) return _applyPrefOverride(f);
    }
    final ov = _prefOverrides[fid];
    return ForumItem(
      forumId: fid,
      forumName: _selectedForumName.isEmpty ? '版面 #$fid' : _selectedForumName,
      isFavorite: ov?.isFavorite ?? false,
      isMuted: ov?.isMuted ?? false,
    );
  }

  void _preheatAvatars(List<FeedCardItem> items, {int startIndex = 0}) {
    if (!ref.read(xNetworkImagesEnabledProvider) || items.isEmpty) return;
    ref.read(avatarPreheaterProvider).preheatWindow(
          items.map((e) => e.authorId).toList(growable: false),
          startIndex: startIndex,
          count: 10,
        );
  }

  int _feedLoadSeq = 0;

  Future<void> _loadForumFeed(
    int forumId, {
    required int page,
    required bool append,
  }) async {
    final reqSeq = ++_feedLoadSeq;
    if (append) {
      setState(() => _loadingMore = true);
    } else {
      setState(() => _loadingFeed = true);
    }

    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      final filtered = DemoFixtures.feedCards
          .where((c) => c.forumId == forumId)
          .toList(growable: false);
      final forum =
          DemoFixtures.forums.where((f) => f.forumId == forumId).firstOrNull;
      if (!mounted || _feedLoadSeq != reqSeq) return;
      setState(() {
        _selectedForumName = forum?.forumName ?? '版面 #$forumId';
        _forumFeed = filtered.isEmpty ? DemoFixtures.feedCards : filtered;
        _page = 1;
        _hasMore = false;
        _loadingFeed = false;
        _loadingMore = false;
      });
      return;
    }

    try {
      final client = ref.read(fuckUestcClientProvider);
      List<FeedCardItem> incoming;
      bool hasMore;
      int resolvedPage = page;

      if (_sort == 'quality') {
        final resp = await client.fetchLatestFeed(
          forumId: forumId,
          page: page,
          lens: 'evergreen',
        );
        if (!append && resp.items.isEmpty) {
          // Fallback to hot-sorted threads in this forum when evergreen pool is sparse.
          final searchResp = await client.search(
            forumId: forumId,
            sort: 'hot',
            groupBy: 'thread',
            offset: (page - 1) * 20,
          );
          incoming = searchResp.hits
              .map(
                (h) => FeedCardItem(
                  threadId: h.threadId,
                  forumId: h.forumId ?? forumId,
                  forumName: h.forumName.isNotEmpty
                      ? h.forumName
                      : _selectedForumName,
                  subject: h.subject,
                  excerpt: h.snippet,
                  author: h.author,
                  authorId: h.authorId,
                  createdAt: h.createdAt,
                  latestPostAt: h.postedAt,
                  replyCount: h.replyCount,
                ),
              )
              .toList(growable: false);
          hasMore = searchResp.hasMore;
        } else {
          incoming = resp.items;
          hasMore = resp.hasMore;
          resolvedPage = resp.page;
        }
      } else {
        final resp = await client.fetchLatestFeed(
          forumId: forumId,
          page: page,
          sort: _sort,
          unreadOnly: _unreadOnly ? true : null,
        );
        incoming = resp.items;
        hasMore = resp.hasMore;
        resolvedPage = resp.page;
      }

      if (!mounted || _feedLoadSeq != reqSeq) return;
      final startIdx = append ? _forumFeed.length : 0;
      final merged = append
          ? <FeedCardItem>[..._forumFeed, ...incoming]
          : incoming;
      setState(() {
        _forumFeed = merged;
        _page = resolvedPage;
        _hasMore = hasMore && incoming.isNotEmpty;
        if (_selectedForumName.isEmpty && merged.isNotEmpty) {
          _selectedForumName = merged.first.forumName;
        }
        _loadingFeed = false;
        _loadingMore = false;
      });
      _preheatAvatars(merged, startIndex: startIdx);
    } catch (_) {
      if (mounted && _feedLoadSeq == reqSeq) {
        setState(() {
          _loadingFeed = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _toggleForumFavorite(ForumItem forum) async {
    final nextFav = !forum.isFavorite;
    final nextMuted = nextFav ? false : forum.isMuted;
    setState(() {
      _prefOverrides[forum.forumId] = (
        isFavorite: nextFav,
        isMuted: nextMuted,
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextFav ? '已设为常逛版面（演示）' : '已取消常逛（演示）',
          );
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).updateForumPreference(
            forumId: forum.forumId,
            action: nextFav ? 'favorite' : 'unfavorite',
          );
      ref.invalidate(forumsDirectoryProvider);
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              nextFav ? '已加入常逛版面' : '已取消常逛版面',
              kind: XToastKind.success,
            );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _prefOverrides.remove(forum.forumId));
        ref.read(xToastProvider.notifier).show(
              '更新版面偏好失败',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _toggleForumMute(ForumItem forum) async {
    final nextMuted = !forum.isMuted;
    final nextFav = nextMuted ? false : forum.isFavorite;
    setState(() {
      _prefOverrides[forum.forumId] = (
        isFavorite: nextFav,
        isMuted: nextMuted,
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextMuted ? '已屏蔽该版面（演示）' : '已解除版面屏蔽（演示）',
          );
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).updateForumPreference(
            forumId: forum.forumId,
            action: nextMuted ? 'mute' : 'unmute',
          );
      ref.invalidate(forumsDirectoryProvider);
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              nextMuted ? '已屏蔽「${forum.forumName}」' : '已解除屏蔽「${forum.forumName}」',
              kind: XToastKind.success,
            );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _prefOverrides.remove(forum.forumId));
        ref.read(xToastProvider.notifier).show(
              '更新屏蔽状态失败',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _markForumAllRead(int forumId) async {
    if (_dismissingRead) return;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '已将本版标为已读（演示）',
            kind: XToastKind.success,
            actionLabel: '撤销',
            onAction: () =>
                ref.read(xToastProvider.notifier).show('已撤销本版已读（演示）'),
          );
      return;
    }
    setState(() => _dismissingRead = true);
    try {
      final res = await ref
          .read(fuckUestcClientProvider)
          .dismissReadProgress(forumId: forumId);
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已将本版全部标为已读',
            kind: XToastKind.success,
            actionLabel: '撤销',
            onAction: () {
              unawaited(
                _undoForumMarkRead(forumId, res.previousDismissedBeforeTs),
              );
            },
          );
      unawaited(_loadForumFeed(forumId, page: 1, append: false));
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '标为已读失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _dismissingRead = false);
    }
  }

  Future<void> _undoForumMarkRead(int forumId, int previousTs) async {
    try {
      await ref.read(fuckUestcClientProvider).dismissReadProgress(
            forumId: forumId,
            undo: true,
            beforeTs: previousTs,
          );
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '已撤销本版标为已读',
              kind: XToastKind.success,
            );
        unawaited(_loadForumFeed(forumId, page: 1, append: false));
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '撤销失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  void _updateForumItemAt(int index, FeedCardItem next) {
    if (index < 0 || index >= _forumFeed.length) return;
    final copy = List<FeedCardItem>.from(_forumFeed);
    copy[index] = next;
    setState(() => _forumFeed = copy);
  }

  Future<void> _handleForumCardReaction(
    int index,
    bool support, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    if (index < 0 || index >= _forumFeed.length) return;
    final item = _forumFeed[index];
    final postId = int.tryParse(item.opPostId ?? '') ?? 0;
    if (postId <= 0) {
      if (mounted) await context.push('/thread/${item.threadId}');
      return;
    }
    final session = ref.read(authSessionProvider);
    final result = await ref.read(reactionCoordinatorProvider).toggleReaction(
          threadId: item.threadId,
          postId: postId,
          support: support,
          current: ReactionSnapshot(
            reaction: item.userReaction,
            supportCount: item.supportCount,
            opposeCount: item.opposeCount,
          ),
          boundBbsUid: session.boundBbsUid,
          bindingId: session.bbsBinding?.id,
          boundBbsUsername: session.boundBbsUsername,
          allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
          allowServerFallback: session.hasServerHepanFallback,
          onOptimistic: (opt) {
            if (!mounted) return;
            _updateForumItemAt(
              index,
              item.copyWith(
                userReaction: opt.reaction,
                clearUserReaction: opt.reaction == null,
                supportCount: opt.supportCount,
                opposeCount: opt.opposeCount,
              ),
            );
          },
          onRollback: (restored) {
            if (!mounted) return;
            _updateForumItemAt(
              index,
              item.copyWith(
                userReaction: restored.reaction,
                clearUserReaction: restored.reaction == null,
                supportCount: restored.supportCount,
                opposeCount: restored.opposeCount,
              ),
            );
          },
        );
    if (!mounted) return;
    switch (result.kind) {
      case ReactionActionKind.succeeded:
        _updateForumItemAt(
          index,
          item.copyWith(
            userReaction: result.snapshot.reaction,
            clearUserReaction: result.snapshot.reaction == null,
            supportCount: result.snapshot.supportCount,
            opposeCount: result.snapshot.opposeCount,
          ),
        );
      case ReactionActionKind.needsHepanLogin:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '请先连接清水河畔账号',
              kind: XToastKind.warning,
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      case ReactionActionKind.accountMismatch:
        final match = result.accountMatch;
        if (match != null) {
          final choice = await showAccountMismatchDialog(context, match: match);
          if (!mounted) return;
          if (choice == MismatchResolution.reloginBoundAccount) {
            await context.push('/hepan-connect');
          } else if (choice == MismatchResolution.directOnlyWithoutSync) {
            await _handleForumCardReaction(
              index,
              support,
              allowDirectOnlyOnMismatch: true,
            );
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '操作失败',
              kind: XToastKind.error,
            );
    }
  }

  Future<void> _handleForumCardBookmark(int index) async {
    if (index < 0 || index >= _forumFeed.length) return;
    final item = _forumFeed[index];
    final nextVal = !item.bookmarked;
    _updateForumItemAt(index, item.copyWith(bookmarked: nextVal));
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(threadId: item.threadId);
      if (mounted) {
        _updateForumItemAt(index, item.copyWith(bookmarked: serverVal));
      }
    } catch (_) {
      if (mounted) _updateForumItemAt(index, item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final forumsAsync = ref.watch(forumsDirectoryProvider);
    final allForums = forumsAsync.valueOrNull ?? const <ForumItem>[];

    if (_selectedForumId != null) {
      final fid = _selectedForumId!;
      final currentForum = _currentSelectedForum(allForums);
      final title = _selectedForumName.isNotEmpty
          ? _selectedForumName
          : (currentForum?.forumName ?? '版面 #$fid');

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
                      title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: palette.inkPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: '搜本版',
                    onPressed: () => context.go(
                      '/explore?q=${Uri.encodeQueryComponent('forum:$fid ')}',
                    ),
                    icon: Icon(
                      Icons.search_rounded,
                      size: 21,
                      color: palette.inkPrimary,
                    ),
                  ),
                  if (currentForum != null) ...<Widget>[
                    IconButton(
                      tooltip:
                          currentForum.isFavorite ? '取消常逛版面' : '加入常逛版面',
                      onPressed: () => _toggleForumFavorite(currentForum),
                      icon: Icon(
                        currentForum.isFavorite
                            ? Icons.star_rounded
                            : Icons.star_border_rounded,
                        size: 21,
                        color: currentForum.isFavorite
                            ? palette.statusWarning
                            : palette.inkSecondary,
                      ),
                    ),
                    IconButton(
                      tooltip: currentForum.isMuted ? '解除屏蔽本版' : '屏蔽本版',
                      onPressed: () => _toggleForumMute(currentForum),
                      icon: Icon(
                        currentForum.isMuted
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_off_outlined,
                        size: 20,
                        color: currentForum.isMuted
                            ? palette.statusError
                            : palette.inkSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Single-forum sort + unread + mark-all-read sub-bar
          Container(
            width: double.infinity,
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
                    ('quality', '精华'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(opt.$2),
                        selected: _sort == opt.$1,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        selectedColor: palette.accentSoft,
                        backgroundColor: palette.surfaceElevated,
                        side: BorderSide(
                          color: _sort == opt.$1
                              ? palette.accent
                              : palette.divider,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _sort == opt.$1
                              ? palette.accent
                              : palette.inkSecondary,
                        ),
                        onSelected: (_) {
                          if (_sort == opt.$1) return;
                          setState(() => _sort = opt.$1);
                          unawaited(
                            _loadForumFeed(fid, page: 1, append: false),
                          );
                        },
                      ),
                    ),
                  if (_sort != 'quality')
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
                          color: _unreadOnly
                              ? palette.accent
                              : palette.divider,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _unreadOnly
                              ? palette.accent
                              : palette.inkSecondary,
                        ),
                        onSelected: (val) {
                          setState(() => _unreadOnly = val);
                          unawaited(
                            _loadForumFeed(fid, page: 1, append: false),
                          );
                        },
                      ),
                    ),
                  TextButton.icon(
                    onPressed:
                        _dismissingRead ? null : () => _markForumAllRead(fid),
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
                      '本版全部标为已读',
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
                        onRefresh: () =>
                            _loadForumFeed(fid, page: 1, append: false),
                        child: ListView.builder(
                          controller: _feedScrollController,
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: _forumFeed.length + (_loadingMore ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (index >= _forumFeed.length) {
                              return const Padding(
                                padding: EdgeInsets.symmetric(vertical: 20),
                                child: Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                ),
                              );
                            }
                            return XFeedCard(
                              item: _forumFeed[index],
                              onLikeTap: () =>
                                  _handleForumCardReaction(index, true),
                              onDislikeTap: () =>
                                  _handleForumCardReaction(index, false),
                              onBookmarkTap: () =>
                                  _handleForumCardBookmark(index),
                            );
                          },
                        ),
                      ),
          ),
        ],
      );
    }

    final query = _filterController.text.trim().toLowerCase();

    return Column(
      children: <Widget>[
        SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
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
                        isDense: true,
                        filled: true,
                        fillColor: palette.surfaceElevated,
                        hintText: '筛选清水河畔版面…',
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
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
                        suffixIcon: query.isNotEmpty
                            ? IconButton(
                                tooltip: '清空',
                                icon: const Icon(Icons.close_rounded, size: 16),
                                onPressed: () {
                                  _filterController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: <Widget>[
                  for (final f in _DirectoryFilter.values)
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _directoryFilter = f),
                        child: SizedBox(
                          height: 44,
                          child: Stack(
                            alignment: Alignment.center,
                            children: <Widget>[
                              Text(
                                f.label,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: _directoryFilter == f
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                  color: _directoryFilter == f
                                      ? palette.inkPrimary
                                      : palette.inkSecondary,
                                ),
                              ),
                              if (_directoryFilter == f)
                                Positioned(
                                  bottom: 0,
                                  child: Container(
                                    width: 44,
                                    height: 3,
                                    decoration: BoxDecoration(
                                      color: palette.accent,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                  ),
                                ),
                            ],
                          ),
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
          child: forumsAsync.when(
            data: (rawForums) {
              final forums =
                  rawForums.map(_applyPrefOverride).toList(growable: true);
              forums.sort((a, b) {
                if (a.isFavorite != b.isFavorite) {
                  return a.isFavorite ? -1 : 1;
                }
                if (a.isMuted != b.isMuted) {
                  return a.isMuted ? 1 : -1;
                }
                return b.threadCount.compareTo(a.threadCount);
              });

              final filtered = forums.where((f) {
                if (_directoryFilter == _DirectoryFilter.favorites &&
                    !f.isFavorite) {
                  return false;
                }
                if (_directoryFilter == _DirectoryFilter.muted && !f.isMuted) {
                  return false;
                }
                if (query.isEmpty) return true;
                return f.forumName.toLowerCase().contains(query) ||
                    (f.forumPath ?? '').toLowerCase().contains(query);
              }).toList(growable: false);

              if (filtered.isEmpty) {
                return Center(
                  child: Text(
                    forums.isEmpty
                        ? '登录后浏览全部版面'
                        : (_directoryFilter == _DirectoryFilter.favorites
                            ? '还没有常逛版面，点右侧星标即可添加'
                            : (_directoryFilter == _DirectoryFilter.muted
                                ? '暂无已屏蔽的版面'
                                : '没有匹配的版面')),
                    style: TextStyle(color: palette.inkSecondary),
                  ),
                );
              }
              return RefreshIndicator(
                onRefresh: () async {
                  _prefOverrides.clear();
                  ref.invalidate(forumsDirectoryProvider);
                  await ref.read(forumsDirectoryProvider.future);
                },
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final forum = filtered[index];
                    return XHoverSurface(
                      onTap: () {
                        setState(() {
                          _selectedForumId = forum.forumId;
                          _selectedForumName = forum.forumName;
                          _sort = 'latest';
                          _unreadOnly = false;
                        });
                        unawaited(
                          _loadForumFeed(forum.forumId, page: 1, append: false),
                        );
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: palette.divider),
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: forum.isMuted
                                    ? palette.surfaceElevated
                                    : palette.accentSoft,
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
                                  color: forum.isMuted
                                      ? palette.inkTertiary
                                      : palette.accent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Row(
                                    children: <Widget>[
                                      Flexible(
                                        child: Text(
                                          forum.forumName,
                                          style: TextStyle(
                                            fontSize: 15.5,
                                            fontWeight: FontWeight.w700,
                                            color: forum.isMuted
                                                ? palette.inkTertiary
                                                : palette.inkPrimary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (forum.isMuted) ...<Widget>[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: palette.statusError
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            '已屏蔽',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: palette.statusError,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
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
                            IconButton(
                              tooltip: forum.isMuted ? '解除屏蔽' : '屏蔽该版面',
                              onPressed: () => _toggleForumMute(forum),
                              icon: Icon(
                                forum.isMuted
                                    ? Icons.visibility_off_rounded
                                    : Icons.visibility_off_outlined,
                                size: 20,
                                color: forum.isMuted
                                    ? palette.statusError
                                    : palette.inkTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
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
