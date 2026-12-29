import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_bbcode_view.dart';
import '../../shared/widgets/x_lightbox.dart';
import '../../shared/widgets/x_media_grid.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

enum _ThreadFilter {
  all('全部'),
  onlyOp('只看楼主'),
  hasImages('仅看图'),
  desc('倒序'),
  summary('精华');

  const _ThreadFilter(this.label);

  final String label;
}

/// X Conversation Thread screen:
/// - OP post with timestamp directly below body, then ONE single unified
///   X-style action bar (`💬 N`, `♡/♥ N`, `👎 M`, `🔖`, `🔗`, `↗️`) — NO
///   duplicate stacked action rows!
/// - Filter pill bar (`全部 / 只看楼主 / 仅看图 / 倒序 / 精华`)
/// - `2px` vertical X conversation connector line for threaded replies (`replyTo`)
/// - Live [HepanDirectClient.fetchLiveThreadPage] overlay for real-time counts
///   & brand-new floors not yet archived
/// - X borderless sticky bottom reply bar (NO box-in-box borders, NO form title,
///   NO resize handle — `1px` top divider, left avatar, transparent borderless
///   `TextField` `发布你的回复`, optional `回复 @作者 · #N楼 ×` quote pill,
///   secret-forum anonymous toggle, `Ctrl+Enter` send pill `回复` calling
///   [HepanDirectClient.postReply] directly from user's device!)
class ThreadScreen extends ConsumerStatefulWidget {
  const ThreadScreen({
    super.key,
    required this.threadId,
    this.initialPage = 1,
    this.highlightPid,
    this.targetFloor,
    this.initialDetail,
  });

  final int threadId;
  final int initialPage;
  final String? highlightPid;
  final int? targetFloor;

  /// Optional pre-loaded detail (used by widget tests or warm handoff).
  final ThreadDetailResponse? initialDetail;

  @override
  ConsumerState<ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends ConsumerState<ThreadScreen> {
  final TextEditingController _replyController = TextEditingController();
  final FocusNode _replyFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  ThreadDetailResponse? _detail;
  bool _loading = true;
  bool _liveRefreshing = false;
  bool _hasLiveOverlay = false;
  bool _sendingReply = false;
  bool _isAnonymous = false;
  String? _error;
  late int _page;
  _ThreadFilter _filter = _ThreadFilter.all;
  PostItem? _replyTarget;

  @override
  void initState() {
    super.initState();
    _page = widget.initialPage;
    if (widget.initialDetail != null) {
      _detail = widget.initialDetail;
      _loading = false;
    } else {
      unawaited(_loadThread(page: _page));
    }
  }

  @override
  void dispose() {
    _replyController.dispose();
    _replyFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadThread({required int page}) async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _detail = DemoFixtures.threadDetail(widget.threadId);
        _page = 1;
        _loading = false;
        _error = null;
      });
      return;
    }

    setState(() {
      _loading = _detail == null;
      _error = null;
    });

    try {
      final cached = await ref
          .read(localStoreProvider)
          .readThreadCache(widget.threadId, page);
      if (mounted && cached != null && _detail == null) {
        setState(() {
          _detail = cached;
          _loading = false;
        });
      }

      final detail = await ref.read(fuckUestcClientProvider).fetchThreadDetail(
            widget.threadId,
            page: page,
            onlyOp: _filter == _ThreadFilter.onlyOp,
            hasImages: _filter == _ThreadFilter.hasImages,
            order: _filter == _ThreadFilter.desc ? 'desc' : 'asc',
            summary: _filter == _ThreadFilter.summary,
          );
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _page = detail.page;
        _loading = false;
        _error = null;
      });

      unawaited(
        ref
            .read(localStoreProvider)
            .writeThreadCache(widget.threadId, page, detail),
      );
      if (detail.posts.isNotEmpty) {
        final maxFloor = detail.posts
            .map((p) => p.sequenceNo)
            .fold<int>(0, (a, b) => a > b ? a : b);
        if (maxFloor > 0) {
          unawaited(
            ref
                .read(fuckUestcClientProvider)
                .syncReadProgress(
                  threadId: widget.threadId,
                  lastFloor: maxFloor,
                  lastPage: detail.page,
                )
                .catchError((_) {}),
          );
        }
      }

      if (_filter == _ThreadFilter.all &&
          ref.read(authSessionProvider).hepanSession != null) {
        unawaited(_overlayLiveHepanPage(forceRefresh: false));
      }
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = err.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载帖子失败，请检查网络连接。';
      });
    }
  }

  Future<void> _overlayLiveHepanPage({required bool forceRefresh}) async {
    final detail = _detail;
    if (detail == null) return;
    if (ref.read(authSessionProvider).hepanSession == null) {
      if (forceRefresh && mounted) {
        ref.read(xToastProvider.notifier).show(
              '连接清水河畔后可直拉实时赞数与最新回复',
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      }
      return;
    }

    setState(() => _liveRefreshing = true);
    try {
      final snapshot = await ref
          .read(hepanDirectClientProvider)
          .fetchLiveThreadPage(
            threadId: widget.threadId,
            page: _page,
            forceRefresh: forceRefresh,
          );
      if (!mounted) return;

      final existingByPid = <String, PostItem>{
        for (final p in detail.posts) p.sourcePostId: p,
      };
      final merged = detail.posts.map((post) {
        final liveCounts = snapshot.counts[post.sourcePostId];
        if (liveCounts == null) return post;
        return post.copyWith(
          supportCount: liveCounts.support,
          opposeCount: liveCounts.oppose,
        );
      }).toList();

      for (final livePost in snapshot.posts) {
        if (!existingByPid.containsKey(livePost.sourcePostId)) {
          merged.add(livePost);
        }
      }

      setState(() {
        _detail = detail.copyWith(posts: merged);
        _hasLiveOverlay = true;
        _liveRefreshing = false;
      });
      if (forceRefresh) {
        ref.read(xToastProvider.notifier).show(
              '已直连河畔刷新实时数据',
              kind: XToastKind.success,
            );
      }
    } on HepanSessionExpiredException catch (err) {
      if (!mounted) return;
      setState(() => _liveRefreshing = false);
      await ref.read(authSessionProvider.notifier).refreshHepanSession();
      if (forceRefresh && mounted) {
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.warning,
              actionLabel: '重登',
              onAction: () => context.push('/hepan-connect'),
            );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _liveRefreshing = false);
      }
    }
  }

  void _updatePost(String sourcePostId, PostItem nextPost) {
    final detail = _detail;
    if (detail == null) return;
    final updated = detail.posts
        .map((p) => p.sourcePostId == sourcePostId ? nextPost : p)
        .toList(growable: false);
    setState(() => _detail = detail.copyWith(posts: updated));
  }

  Future<void> _handlePostReaction(
    PostItem post,
    bool support, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    final pid = post.numericPostId ?? 0;
    if (pid <= 0) return;

    final session = ref.read(authSessionProvider);
    final coordinator = ref.read(reactionCoordinatorProvider);
    final current = ReactionSnapshot(
      reaction: post.userReaction,
      supportCount: post.supportCount,
      opposeCount: post.opposeCount,
    );

    final result = await coordinator.toggleReaction(
      threadId: widget.threadId,
      postId: pid,
      support: support,
      current: current,
      boundBbsUid: session.boundBbsUid,
      boundBbsUsername: session.boundBbsUsername,
      allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
      onOptimistic: (opt) {
        if (!mounted) return;
        _updatePost(
          post.sourcePostId,
          post.copyWith(
            userReaction: opt.reaction,
            clearUserReaction: opt.reaction == null,
            supportCount: opt.supportCount,
            opposeCount: opt.opposeCount,
          ),
        );
      },
      onRollback: (restored) {
        if (!mounted) return;
        _updatePost(
          post.sourcePostId,
          post.copyWith(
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
        _updatePost(
          post.sourcePostId,
          post.copyWith(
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
            await _handlePostReaction(
              post,
              support,
              allowDirectOnlyOnMismatch: true,
            );
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '评价操作失败',
              kind: XToastKind.error,
            );
    }
  }

  Future<void> _toggleThreadBookmark() async {
    final detail = _detail;
    if (detail == null) return;
    final nextVal = !detail.thread.bookmarked;
    setState(() {
      _detail = detail.copyWith(
        thread: detail.thread.copyWith(bookmarked: nextVal),
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已收藏帖子（演示）' : '已取消收藏（演示）',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(threadId: widget.threadId);
      if (mounted && _detail != null) {
        setState(() {
          _detail = _detail!.copyWith(
            thread: _detail!.thread.copyWith(bookmarked: serverVal),
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _detail = detail);
        ref.read(xToastProvider.notifier).show(
              '收藏操作失败',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _togglePostBookmark(PostItem post) async {
    final nextVal = !post.bookmarked;
    _updatePost(post.sourcePostId, post.copyWith(bookmarked: nextVal));
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已收藏楼层 #${post.sequenceNo}' : '已取消楼层收藏',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(
            threadId: widget.threadId,
            sourcePostId: post.sourcePostId,
          );
      if (mounted) {
        _updatePost(post.sourcePostId, post.copyWith(bookmarked: serverVal));
      }
    } catch (_) {
      if (mounted) {
        _updatePost(post.sourcePostId, post);
      }
    }
  }

  void _quoteFloor(PostItem post) {
    setState(() => _replyTarget = post);
    _replyFocusNode.requestFocus();
  }

  Future<void> _submitReply() async {
    final text = _replyController.text.trim();
    if (text.isEmpty || _sendingReply) return;
    final detail = _detail;
    if (detail == null) return;

    final session = ref.read(authSessionProvider);
    if (session.hepanSession == null || !session.hepanSession!.isValid) {
      ref.read(xToastProvider.notifier).show(
            '请先连接清水河畔账号再直发回复',
            kind: XToastKind.warning,
            actionLabel: '去连接',
            onAction: () => context.push('/hepan-connect'),
          );
      return;
    }

    setState(() => _sendingReply = true);
    final quoted = _replyTarget;
    final allowAnon = detail.thread.allowAnonymous ||
        detail.thread.forumId == AppConfig.secretGardenForumId;

    try {
      final result = await ref.read(hepanDirectClientProvider).postReply(
            threadId: widget.threadId,
            message: text,
            replyToPostId: quoted?.numericPostId,
            isAnonymous: allowAnon && _isAnonymous,
          );
      if (!mounted) return;

      final nextSeq = result.position ??
          (detail.posts
                  .map((p) => p.sequenceNo)
                  .fold<int>(1, (a, b) => a > b ? a : b) +
              1);
      final livePost = PostItem(
        sourcePostId: '${result.postId ?? DateTime.now().millisecondsSinceEpoch}',
        sequenceNo: nextSeq,
        author: (allowAnon && _isAnonymous)
            ? '匿名'
            : session.hepanSession!.bbsUsername,
        authorId: (allowAnon && _isAnonymous)
            ? null
            : session.hepanSession!.bbsUid,
        postedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        content: text,
        isAnonymous: allowAnon && _isAnonymous,
        isLiveRealtime: true,
        replyTo: quoted != null
            ? ReplyToInfo(
                pid: quoted.sourcePostId,
                floor: quoted.sequenceNo,
                author: quoted.author,
                snippet: quoted.content.replaceAll('\n', ' ').trim(),
              )
            : null,
      );

      _replyController.clear();
      setState(() {
        _sendingReply = false;
        _replyTarget = null;
        _detail = detail.copyWith(
          thread: detail.thread.copyWith(
            replyCount: detail.thread.replyCount + 1,
          ),
          totalPosts: detail.totalPosts + 1,
          posts: <PostItem>[...detail.posts, livePost],
        );
      });
      ref.read(hepanDirectClientProvider).invalidateLivePage(
            widget.threadId,
            _page,
          );
      ref.read(xToastProvider.notifier).show(
            '回复已直发清水河畔 (#$nextSeq楼)',
            kind: XToastKind.success,
          );
    } on HepanSessionExpiredException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      await ref.read(authSessionProvider.notifier).refreshHepanSession();
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.warning,
            actionLabel: '重登',
            onAction: () => context.push('/hepan-connect'),
          );
    } on HepanDirectException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            '直发回复失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _showQuotedPostModal(ReplyToInfo replyTo) async {
    final detail = _detail;
    PostItem? localMatch = detail?.posts
        .where((p) => p.sourcePostId == replyTo.pid)
        .firstOrNull;
    if (localMatch == null &&
        !ref.read(authSessionProvider).isDemoMode &&
        replyTo.pid.isNotEmpty) {
      try {
        localMatch = await ref
            .read(fuckUestcClientProvider)
            .fetchThreadPost(widget.threadId, replyTo.pid);
      } catch (_) {
        // Fallback to snippet below.
      }
    }
    if (!mounted) return;
    final palette = context.xPalette;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      '引用原楼层 · ${replyTo.floor != null ? '#${replyTo.floor}楼 ' : ''}@${localMatch?.author ?? replyTo.author}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                XBbCodeView.fromRaw(
                  localMatch?.content ?? replyTo.snippet,
                  scopeTag: 'quote:${replyTo.pid}',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final session = ref.watch(authSessionProvider);
    final detail = _detail;

    final PostItem? opPost = detail?.posts
        .where((p) => p.isOp || p.sequenceNo == 1)
        .firstOrNull;
    final List<PostItem> replyPosts = detail == null
        ? const <PostItem>[]
        : detail.posts
            .where((p) => opPost == null || p.sourcePostId != opPost.sourcePostId)
            .toList(growable: false);

    final allowAnon = detail != null &&
        (detail.thread.allowAnonymous ||
            detail.thread.forumId == AppConfig.secretGardenForumId);

    return Scaffold(
      backgroundColor: palette.surface,
      body: Column(
        children: <Widget>[
          // Sticky Top Bar
          SafeArea(
            bottom: false,
            child: Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 8),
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
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '帖子',
                          style: TextStyle(
                            fontSize: 17,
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
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: palette.statusConnected.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '河畔实时',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: palette.statusConnected,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: '直连河畔刷新实时赞数与新楼层',
                    onPressed: _liveRefreshing
                        ? null
                        : () => _overlayLiveHepanPage(forceRefresh: true),
                    icon: _liveRefreshing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            Icons.sync_rounded,
                            size: 20,
                            color: palette.inkSecondary,
                          ),
                  ),
                ],
              ),
            ),
          ),

          // Main Scrollable Conversation
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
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
                              await _loadThread(page: _page);
                              if (ref.read(authSessionProvider).hepanSession !=
                                  null) {
                                await _overlayLiveHepanPage(forceRefresh: true);
                              }
                            },
                            child: CustomScrollView(
                              controller: _scrollController,
                              slivers: <Widget>[
                                // OP Post Section
                                if (opPost != null)
                                  SliverToBoxAdapter(
                                    child: _OpPostBlock(
                                      thread: detail.thread,
                                      post: opPost,
                                      hepanUrl:
                                          config.hepanThreadUrl(widget.threadId),
                                      onReplyTap: () => _quoteFloor(opPost),
                                      onLikeTap: () =>
                                          _handlePostReaction(opPost, true),
                                      onDislikeTap: () =>
                                          _handlePostReaction(opPost, false),
                                      onBookmarkTap: _toggleThreadBookmark,
                                    ),
                                  ),

                                // Filter Pill Bar (全部 / 只看楼主 / 仅看图 / 倒序 / 精华)
                                SliverToBoxAdapter(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom:
                                            BorderSide(color: palette.divider),
                                      ),
                                    ),
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(
                                        children: <Widget>[
                                          for (final f in _ThreadFilter.values)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                right: 8,
                                              ),
                                              child: ChoiceChip(
                                                label: Text(f.label),
                                                selected: _filter == f,
                                                showCheckmark: false,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                selectedColor:
                                                    palette.accentSoft,
                                                backgroundColor:
                                                    palette.surfaceElevated,
                                                side: BorderSide(
                                                  color: _filter == f
                                                      ? palette.accent
                                                      : palette.divider,
                                                ),
                                                labelStyle: TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: _filter == f
                                                      ? palette.accent
                                                      : palette.inkSecondary,
                                                ),
                                                onSelected: (_) {
                                                  if (_filter == f) return;
                                                  setState(() => _filter = f);
                                                  unawaited(
                                                    _loadThread(page: 1),
                                                  );
                                                },
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),

                                // Reply Floors with 2px X conversation connector line
                                if (replyPosts.isEmpty)
                                  SliverToBoxAdapter(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 36,
                                      ),
                                      child: Center(
                                        child: Text(
                                          '还没有更多回复，来抢沙发吧',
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
                                      final prev = index > 0
                                          ? replyPosts[index - 1]
                                          : null;
                                      final next =
                                          index + 1 < replyPosts.length
                                              ? replyPosts[index + 1]
                                              : null;
                                      final hasTopConnector =
                                          post.replyTo != null &&
                                              prev != null &&
                                              post.replyTo!.pid ==
                                                  prev.sourcePostId;
                                      final hasBottomConnector = next != null &&
                                          next.replyTo?.pid ==
                                              post.sourcePostId;

                                      return _ReplyPostTile(
                                        post: post,
                                        highlighted:
                                            widget.highlightPid ==
                                                    post.sourcePostId ||
                                                widget.targetFloor ==
                                                    post.sequenceNo,
                                        hasTopConnector: hasTopConnector,
                                        hasBottomConnector: hasBottomConnector,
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
                                                    )
                                                : null,
                                            child: const Text('上一页'),
                                          ),
                                          Text(
                                            '第 $_page / ${detail.totalPages} 页',
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                              color: palette.inkSecondary,
                                              fontFeatures:
                                                  XTheme.tabularFigures,
                                            ),
                                          ),
                                          OutlinedButton(
                                            onPressed: _page < detail.totalPages
                                                ? () => _loadThread(
                                                      page: _page + 1,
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

          // X Borderless Sticky Bottom Reply Bar
          // NO box-in-box borders, NO form title, NO resize handle!
          _XBorderlessReplyBar(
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
            onClearReplyTarget: () => setState(() => _replyTarget = null),
            onToggleAnonymous: (val) => setState(() => _isAnonymous = val),
            onSubmit: _submitReply,
          ),
        ],
      ),
    );
  }
}

/// OP Post block with timestamp directly below body, then ONE single unified
/// X-style action bar (`💬 N`, `♡/♥ N`, `👎 M`, `🔖`, `🔗`, `↗️`) — NO duplicate
/// stacked action rows!
class _OpPostBlock extends ConsumerWidget {
  const _OpPostBlock({
    required this.thread,
    required this.post,
    required this.hepanUrl,
    required this.onReplyTap,
    required this.onLikeTap,
    required this.onDislikeTap,
    required this.onBookmarkTap,
  });

  final ThreadMeta thread;
  final PostItem post;
  final String hepanUrl;
  final VoidCallback onReplyTap;
  final VoidCallback onLikeTap;
  final VoidCallback onDislikeTap;
  final VoidCallback onBookmarkTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final parsed = BbCodeParser.parse(post.content);
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final extraImages = post.attachments
        .where((a) => a.isImage && !inlineIds.contains(a.attachmentId))
        .map(
          (a) => XMediaItem.fromAttachment(
            a,
            scopeTag: 'op:${post.sourcePostId}',
          ),
        )
        .toList(growable: false);
    final nonImageFiles =
        post.attachments.where((a) => !a.isImage).toList(growable: false);
    final fullTime = formatFullTimestamp(post.postedAt ?? thread.createdAt);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Author header
          Row(
            children: <Widget>[
              XAvatar(
                name: post.author.isNotEmpty ? post.author : thread.author,
                authorId: post.authorId ?? thread.authorId,
                avatarUrl: post.avatarUrl ?? thread.avatarUrl,
                size: 44,
                isAnonymous: post.isAnonymous,
                onTap: !post.isAnonymous &&
                        ((post.authorId ?? thread.authorId) ?? 0) > 0
                    ? () => context
                        .push('/author/${post.authorId ?? thread.authorId}')
                    : null,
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
                            post.author.isNotEmpty
                                ? post.author
                                : thread.author,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: palette.inkPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '楼主',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '#1楼 · ${thread.forumName}',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                        fontFeatures: XTheme.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Full Subject Title
          Text(
            thread.subject,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              height: 1.32,
              color: palette.inkPrimary,
            ),
          ),

          const SizedBox(height: 12),

          // Native BBCode / Markdown Body
          XBbCodeView(
            document: parsed,
            scopeTag: 'op:${post.sourcePostId}',
            attachments: post.attachments,
            baseStyle: TextStyle(
              fontSize: 15.5,
              height: 1.58,
              color: palette.inkPrimary,
            ),
          ),

          if (extraImages.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            XMediaGrid(items: extraImages),
          ],

          if (nonImageFiles.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final att in nonImageFiles)
                  ActionChip(
                    avatar: Icon(
                      Icons.attach_file_rounded,
                      size: 16,
                      color: palette.accent,
                    ),
                    label: Text(
                      att.filename.isEmpty
                          ? '附件 #${att.attachmentId}'
                          : att.filename,
                    ),
                    onPressed: () async {
                      final url = ref
                          .read(appConfigProvider)
                          .resolveBbsUrl(att.originalUrl);
                      final uri = Uri.tryParse(url);
                      if (uri != null) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                  ),
              ],
            ),
          ],

          if (thread.poll != null &&
              thread.poll!.options.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _PollCard(poll: thread.poll!),
          ],

          // Timestamp directly below body
          const SizedBox(height: 14),
          Text(
            [
              if (fullTime.isNotEmpty) fullTime,
              if (thread.forumName.isNotEmpty) thread.forumName,
              '#${thread.threadId}',
            ].join(' · '),
            style: TextStyle(
              fontSize: 13.5,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),

          const SizedBox(height: 10),
          Divider(color: palette.divider, height: 1, thickness: 1),
          const SizedBox(height: 4),

          // ONE single unified X-style OP action bar (💬 N, ♡/♥ N, 👎 M, 🔖, 🔗, ↗️)
          Transform.translate(
            offset: const Offset(-7, 0),
            child: Row(
              key: const Key('x_thread_op_unified_action_bar'),
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                XActionIconButton(
                  icon: Icons.chat_bubble_outline_rounded,
                  activeColor: palette.actionReply,
                  count: thread.replyCount,
                  tooltip: '回复',
                  semanticLabel: '回复 ${thread.replyCount}',
                  onTap: onReplyTap,
                ),
                XActionIconButton(
                  icon: Icons.favorite_border_rounded,
                  activeIcon: Icons.favorite_rounded,
                  activeColor: palette.actionLike,
                  count: post.supportCount,
                  active: post.userReaction == 'support',
                  tooltip: '赞',
                  semanticLabel: '赞 ${post.supportCount}',
                  onTap: onLikeTap,
                ),
                XActionIconButton(
                  icon: Icons.thumb_down_outlined,
                  activeIcon: Icons.thumb_down_rounded,
                  activeColor: palette.actionDislike,
                  count: post.opposeCount,
                  active: post.userReaction == 'against',
                  tooltip: '踩',
                  semanticLabel: '踩 ${post.opposeCount}',
                  onTap: onDislikeTap,
                ),
                XActionIconButton(
                  icon: Icons.bookmark_border_rounded,
                  activeIcon: Icons.bookmark_rounded,
                  activeColor: palette.actionBookmark,
                  active: thread.bookmarked,
                  tooltip: thread.bookmarked ? '取消收藏' : '收藏',
                  semanticLabel: thread.bookmarked ? '已收藏' : '收藏',
                  onTap: onBookmarkTap,
                ),
                XActionIconButton(
                  icon: Icons.link_rounded,
                  activeColor: palette.actionShare,
                  tooltip: '复制河畔链接',
                  semanticLabel: '复制链接',
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: hepanUrl));
                    ref.read(xToastProvider.notifier).show(
                          '已复制河畔原帖链接',
                          kind: XToastKind.success,
                        );
                  },
                ),
                XActionIconButton(
                  icon: Icons.open_in_new_rounded,
                  activeColor: palette.actionShare,
                  tooltip: '在清水河畔打开',
                  semanticLabel: '在河畔打开',
                  onTap: () async {
                    final uri = Uri.tryParse(hepanUrl);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PollCard extends StatelessWidget {
  const _PollCard({required this.poll});

  final PollInfo poll;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final total = poll.options.fold<int>(0, (sum, o) => sum + o.votes);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final opt in poll.options) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          opt.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${opt.votes} 票',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: total > 0 ? (opt.votes / total).clamp(0.0, 1.0) : 0,
                      minHeight: 6,
                      backgroundColor: palette.divider,
                      valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                    ),
                  ),
                ],
              ),
            ),
          ],
          Text(
            '共 ${poll.totalVoters} 人参与 · ${poll.multiple ? '多选（最多 ${poll.maxChoices} 项）' : '单选'}${poll.expired ? ' · 已结束' : ''}',
            style: TextStyle(
              fontSize: 12,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

/// Reply floor tile featuring X's `2px` vertical conversation connector line
/// (`palette.threadLine`) and compact X action row aligned flush with body text.
class _ReplyPostTile extends StatelessWidget {
  const _ReplyPostTile({
    required this.post,
    required this.highlighted,
    required this.hasTopConnector,
    required this.hasBottomConnector,
    this.onQuoteExpand,
    required this.onReplyTap,
    required this.onLikeTap,
    required this.onDislikeTap,
    required this.onBookmarkTap,
  });

  final PostItem post;
  final bool highlighted;
  final bool hasTopConnector;
  final bool hasBottomConnector;
  final VoidCallback? onQuoteExpand;
  final VoidCallback onReplyTap;
  final VoidCallback onLikeTap;
  final VoidCallback onDislikeTap;
  final VoidCallback onBookmarkTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final parsed = BbCodeParser.parse(post.content);
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final extraImages = post.attachments
        .where((a) => a.isImage && !inlineIds.contains(a.attachmentId))
        .map(
          (a) => XMediaItem.fromAttachment(
            a,
            scopeTag: 'reply:${post.sourcePostId}',
          ),
        )
        .toList(growable: false);
    final timeStr = formatRelativeTime(post.postedAt);
    final showThreadConnector =
        hasTopConnector || hasBottomConnector || post.replyTo != null;

    return Container(
      decoration: BoxDecoration(
        color: highlighted ? palette.accentSoft.withValues(alpha: 0.35) : null,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Left avatar column + 2px vertical X conversation connector line
            SizedBox(
              width: 40,
              child: Column(
                children: <Widget>[
                  if (hasTopConnector)
                    Container(
                      key: Key('x_thread_connector_top_${post.sourcePostId}'),
                      width: 2,
                      height: 8,
                      color: palette.threadLine,
                    ),
                  XAvatar(
                    name: post.author.isEmpty ? '匿名' : post.author,
                    authorId: post.authorId,
                    avatarUrl: post.avatarUrl,
                    isAnonymous: post.isAnonymous,
                    onTap: !post.isAnonymous && (post.authorId ?? 0) > 0
                        ? () => context.push('/author/${post.authorId}')
                        : null,
                  ),
                  if (showThreadConnector)
                    Expanded(
                      child: Container(
                        key: Key('x_thread_connector_${post.sourcePostId}'),
                        width: 2,
                        margin: const EdgeInsets.only(top: 4),
                        decoration: BoxDecoration(
                          color: hasBottomConnector
                              ? palette.threadLine
                              : palette.threadLine.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),

            // Right body column
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  // Author + OP badge + floor # + relative time
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          post.author.isEmpty ? '匿名用户' : post.author,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: palette.inkPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (post.isOp) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '楼主',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                            ),
                          ),
                        ),
                      ],
                      if (post.isLiveRealtime) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.statusConnected.withValues(
                              alpha: 0.14,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '实时',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: palette.statusConnected,
                            ),
                          ),
                        ),
                      ],
                      if (timeStr.isNotEmpty)
                        Text(
                          ' · $timeStr',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      const Spacer(),
                      Text(
                        '#${post.sequenceNo}楼',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ],
                  ),

                  // Threaded replyTo chip (clickable to expand cross-page quote)
                  if (post.replyTo != null) ...<Widget>[
                    const SizedBox(height: 5),
                    GestureDetector(
                      onTap: onQuoteExpand,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceElevated,
                            border: Border(
                              left: BorderSide(
                                color: palette.threadLine,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            '回复 @${post.replyTo!.author}'
                            '${post.replyTo!.floor != null ? ' · #${post.replyTo!.floor}楼' : ''}'
                            '${post.replyTo!.snippet.isNotEmpty ? '：${post.replyTo!.snippet}' : ''}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 6),

                  // Floor body
                  XBbCodeView(
                    document: parsed,
                    scopeTag: 'reply:${post.sourcePostId}',
                    attachments: post.attachments,
                  ),

                  if (extraImages.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    XMediaGrid(items: extraImages),
                  ],

                  const SizedBox(height: 4),

                  // X-style reply action bar: 💬 · ♡ [N] · 👎 [M] · 🔖
                  // Optical -7px left offset aligns left edge flush with body text.
                  Transform.translate(
                    offset: const Offset(-7, 0),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 300),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          XActionIconButton(
                            icon: Icons.chat_bubble_outline_rounded,
                            activeColor: palette.actionReply,
                            iconSize: 17,
                            tooltip: '回复此楼层',
                            semanticLabel: '回复 #${post.sequenceNo}楼',
                            onTap: onReplyTap,
                          ),
                          XActionIconButton(
                            icon: Icons.favorite_border_rounded,
                            activeIcon: Icons.favorite_rounded,
                            activeColor: palette.actionLike,
                            count: post.supportCount,
                            active: post.userReaction == 'support',
                            iconSize: 17,
                            tooltip: '赞',
                            semanticLabel: '赞 ${post.supportCount}',
                            onTap: onLikeTap,
                          ),
                          XActionIconButton(
                            icon: Icons.thumb_down_outlined,
                            activeIcon: Icons.thumb_down_rounded,
                            activeColor: palette.actionDislike,
                            count: post.opposeCount,
                            active: post.userReaction == 'against',
                            iconSize: 17,
                            tooltip: '踩',
                            semanticLabel: '踩 ${post.opposeCount}',
                            onTap: onDislikeTap,
                          ),
                          XActionIconButton(
                            icon: Icons.bookmark_border_rounded,
                            activeIcon: Icons.bookmark_rounded,
                            activeColor: palette.actionBookmark,
                            active: post.bookmarked,
                            iconSize: 17,
                            tooltip: post.bookmarked ? '取消收藏楼层' : '收藏楼层',
                            semanticLabel: '收藏楼层',
                            onTap: onBookmarkTap,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// X Borderless Sticky Bottom Reply Bar:
/// - Clean `1px` top divider ONLY (ZERO box-in-box borders, ZERO form title,
///   ZERO resize handle!)
/// - Left `32×32` avatar + transparent borderless `TextField` (`发布你的回复`)
/// - Optional `回复 @作者 · #N楼 ×` quote pill
/// - Secret-forum (`forum_id == 371` / `allowAnonymous`) anonymous toggle
/// - `Ctrl+Enter` / `Cmd+Enter` submit + accent stadium send pill `回复`
class _XBorderlessReplyBar extends StatelessWidget {
  const _XBorderlessReplyBar({
    required this.controller,
    required this.focusNode,
    required this.userName,
    this.userUid,
    this.avatarUrl,
    this.replyTarget,
    required this.allowAnonymous,
    required this.isAnonymous,
    required this.sending,
    required this.onClearReplyTarget,
    required this.onToggleAnonymous,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String userName;
  final int? userUid;
  final String? avatarUrl;
  final PostItem? replyTarget;
  final bool allowAnonymous;
  final bool isAnonymous;
  final bool sending;
  final VoidCallback onClearReplyTarget;
  final ValueChanged<bool> onToggleAnonymous;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;

    return Container(
      key: const Key('x_borderless_reply_bar'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (replyTarget != null || allowAnonymous)
                Padding(
                  padding: const EdgeInsets.only(left: 42, bottom: 6),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      if (replyTarget != null)
                        Container(
                          key: const Key('x_reply_quote_pill'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                '回复 @${replyTarget!.author} · #${replyTarget!.sequenceNo}楼',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: palette.accent,
                                  fontFeatures: XTheme.tabularFigures,
                                ),
                              ),
                              const SizedBox(width: 4),
                              GestureDetector(
                                onTap: onClearReplyTarget,
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 14,
                                  color: palette.accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (allowAnonymous)
                        FilterChip(
                          label: const Text('匿名发布'),
                          selected: isAnonymous,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          labelStyle: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isAnonymous
                                ? palette.accent
                                : palette.inkSecondary,
                          ),
                          selectedColor: palette.accentSoft,
                          onSelected: onToggleAnonymous,
                        ),
                    ],
                  ),
                ),

              // Main borderless compose row
              CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): onSubmit,
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    meta: true,
                  ): onSubmit,
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: XAvatar(
                        name: userName,
                        authorId: userUid,
                        avatarUrl: avatarUrl,
                        size: 32,
                        isAnonymous: allowAnonymous && isAnonymous,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        key: const Key('x_borderless_reply_field'),
                        controller: controller,
                        focusNode: focusNode,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.newline,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.4,
                          color: palette.inkPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: '发布你的回复',
                          hintStyle: TextStyle(
                            fontSize: 15,
                            color: palette.inkSecondary,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: controller,
                      builder: (context, value, _) {
                        final canSend =
                            value.text.trim().isNotEmpty && !sending;
                        return FilledButton(
                          key: const Key('x_reply_submit_button'),
                          onPressed: canSend ? onSubmit : null,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            minimumSize: const Size(64, 34),
                          ),
                          child: sending
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: palette.onAccent,
                                  ),
                                )
                              : const Text('回复'),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
