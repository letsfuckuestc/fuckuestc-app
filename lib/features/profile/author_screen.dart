import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_bbcode_view.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_lightbox.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

/// Public Author Profile screen (`/author/:uid`) with synced follow/mute state,
/// avatar lightbox preview, author post search shortcut, and pagination.
class AuthorScreen extends ConsumerStatefulWidget {
  const AuthorScreen({super.key, required this.uid});

  final int uid;

  @override
  ConsumerState<AuthorScreen> createState() => _AuthorScreenState();
}

class _AuthorScreenState extends ConsumerState<AuthorScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _loading = true;
  bool _loadingMoreThreads = false;
  bool _loadingMorePosts = false;
  int _threadsPage = 1;
  bool _threadsHasMore = false;
  int _postsPage = 1;
  bool _postsHasMore = false;

  AuthorProfile? _author;
  List<FeedCardItem> _threads = const <FeedCardItem>[];
  List<AuthorPostItem> _posts = const <AuthorPostItem>[];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    unawaited(_load());
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _author = AuthorProfile(
          uid: widget.uid,
          username: '作者 #${widget.uid}',
          groupTitle: '成电水手',
          threads: 18,
          posts: 412,
          waterDrops: 2048,
          signature: '清水河畔归档演示作者主页。',
          frequentForums: const <AuthorForumStat>[
            AuthorForumStat(forumId: 25, forumName: '水手之家', count: 210),
            AuthorForumStat(forumId: 174, forumName: '就业创业', count: 85),
          ],
        );
        _threads = DemoFixtures.feedCards;
        _posts = const <AuthorPostItem>[];
        _threadsHasMore = false;
        _postsHasMore = false;
        _loading = false;
      });
      return;
    }

    try {
      final client = ref.read(fuckUestcClientProvider);
      final threadFuture = client.fetchAuthorProfile(widget.uid);
      final postFuture = client.fetchAuthorProfile(widget.uid, tab: 'posts');
      final prefsFuture = session.isAuthenticated
          ? client.fetchAuthorPreferencesState().then<AuthorPreferencesState?>(
                (v) => v,
                onError: (_, __) => null,
              )
          : Future<AuthorPreferencesState?>.value();

      final threadResp = await threadFuture;
      final postResp = await postFuture;
      final prefs = await prefsFuture;
      if (!mounted) return;

      var resolvedAuthor = threadResp.author;
      if (prefs != null) {
        final isFollowed = prefs.followedIds.contains(resolvedAuthor.uid);
        final isMuted = prefs.mutedIds.contains(resolvedAuthor.uid);
        resolvedAuthor = resolvedAuthor.copyWith(
          isFollowing: isFollowed,
          isMuted: isMuted,
        );
      }

      setState(() {
        _author = resolvedAuthor;
        _threads = threadResp.threads;
        _threadsPage = threadResp.page;
        _threadsHasMore = threadResp.hasMore;
        _posts = postResp.posts;
        _postsPage = postResp.page;
        _postsHasMore = postResp.hasMore;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMoreThreads() async {
    if (_loadingMoreThreads || !_threadsHasMore) return;
    setState(() => _loadingMoreThreads = true);
    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchAuthorProfile(
            widget.uid,
            page: _threadsPage + 1,
          );
      if (!mounted) return;
      setState(() {
        _threads = <FeedCardItem>[..._threads, ...resp.threads];
        _threadsPage = resp.page;
        _threadsHasMore = resp.hasMore;
        _loadingMoreThreads = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMoreThreads = false);
    }
  }

  Future<void> _loadMorePosts() async {
    if (_loadingMorePosts || !_postsHasMore) return;
    setState(() => _loadingMorePosts = true);
    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchAuthorProfile(
            widget.uid,
            tab: 'posts',
            page: _postsPage + 1,
          );
      if (!mounted) return;
      setState(() {
        _posts = <AuthorPostItem>[..._posts, ...resp.posts];
        _postsPage = resp.page;
        _postsHasMore = resp.hasMore;
        _loadingMorePosts = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMorePosts = false);
    }
  }

  Future<void> _toggleFollow() async {
    final author = _author;
    if (author == null) return;
    final next = !author.isFollowing;
    setState(() {
      _author = author.copyWith(
        isFollowing: next,
        isMuted: next ? false : author.isMuted,
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).setAuthorPreferenceItem(
            authorId: author.uid,
            action: next ? 'follow' : 'unfollow',
            authorName: author.username,
          );
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            next ? '已关注 @${author.username}' : '已取消关注',
            kind: XToastKind.success,
          );
    } catch (_) {
      if (mounted) {
        setState(() => _author = author);
        ref
            .read(xToastProvider.notifier)
            .show('更新关注状态失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _toggleMute() async {
    final author = _author;
    if (author == null) return;
    final next = !author.isMuted;
    setState(() {
      _author = author.copyWith(
        isMuted: next,
        isFollowing: next ? false : author.isFollowing,
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).setAuthorPreferenceItem(
            authorId: author.uid,
            action: next ? 'mute' : 'unmute',
            authorName: author.username,
          );
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            next ? '已屏蔽 @${author.username}' : '已解除屏蔽 @${author.username}',
            kind: XToastKind.success,
          );
    } catch (_) {
      if (mounted) {
        setState(() => _author = author);
        ref
            .read(xToastProvider.notifier)
            .show('更新屏蔽状态失败', kind: XToastKind.error);
      }
    }
  }

  void _previewAvatar(AuthorProfile author) {
    final config = ref.read(appConfigProvider);
    final raw = (author.avatarUrl != null && author.avatarUrl!.trim().isNotEmpty)
        ? author.avatarUrl!.trim()
        : config.avatarUrl(author.uid);
    final resolved = resolveSafeImageUrl(raw, config);
    if (resolved.isEmpty) return;
    unawaited(
      XLightbox.show(
        context,
        items: <XMediaItem>[
          XMediaItem(
            heroTag: 'author_avatar:${author.uid}',
            previewUrl: resolved,
            originalUrl: resolved,
            caption: '${author.username} · UID ${author.uid}',
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final author = _author;

    if (_loading) {
      return Scaffold(
        backgroundColor: palette.surface,
        appBar: AppBar(title: const Text('作者主页')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (author == null) {
      return Scaffold(
        backgroundColor: palette.surface,
        appBar: AppBar(title: const Text('作者主页')),
        body: Center(
          child: Text(
            '未找到 UID ${widget.uid} 的归档资料',
            style: TextStyle(color: palette.inkSecondary),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: palette.surface,
      body: NestedScrollView(
        headerSliverBuilder: (context, _) => <Widget>[
          SliverAppBar(
            pinned: true,
            title: Text(author.username),
            actions: <Widget>[
              PopupMenuButton<String>(
                tooltip: '更多操作',
                onSelected: (value) {
                  if (value == 'mute') {
                    unawaited(_toggleMute());
                  } else if (value == 'search') {
                    final encoded = Uri.encodeQueryComponent(
                      '@${author.username}',
                    );
                    context.go('/explore?q=$encoded');
                  }
                },
                itemBuilder: (_) => <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'search',
                    child: Text('搜索 @${author.username} 的发言'),
                  ),
                  PopupMenuItem<String>(
                    value: 'mute',
                    child: Text(author.isMuted ? '解除屏蔽该作者' : '屏蔽该作者'),
                  ),
                ],
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    Container(
                      height: 120,
                      width: double.infinity,
                      color: palette.accentSoft,
                    ),
                    Positioned(
                      left: 16,
                      bottom: -40,
                      child: Hero(
                        tag: 'author_avatar:${author.uid}',
                        child: XAvatar(
                          name: author.username,
                          authorId: author.uid,
                          avatarUrl: author.avatarUrl,
                          size: 76,
                          borderWidth: 4,
                          borderColor: palette.surface,
                          onTap: () => _previewAvatar(author),
                        ),
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: _toggleMute,
                        icon: Icon(
                          author.isMuted
                              ? Icons.volume_up_outlined
                              : Icons.block_rounded,
                          size: 16,
                        ),
                        label: Text(author.isMuted ? '已屏蔽' : '屏蔽'),
                      ),
                      const SizedBox(width: 8),
                      author.isFollowing
                          ? OutlinedButton(
                              onPressed: _toggleFollow,
                              child: const Text('正在关注'),
                            )
                          : FilledButton(
                              onPressed: _toggleFollow,
                              child: const Text('关注'),
                            ),
                    ],
                  ),
                ),
                if (author.isMuted)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: palette.statusWarning.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: palette.statusWarning.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.block_rounded,
                            size: 16,
                            color: palette.statusWarning,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '你已屏蔽该作者，其帖子与回复将在信息流中自动隐藏。',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: palette.inkPrimary,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: _toggleMute,
                            child: const Text('解除屏蔽'),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        author.username,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: palette.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'UID ${author.uid}'
                        '${author.groupTitle != null ? ' · ${author.groupTitle}' : ''}',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                      if (author.signature != null &&
                          author.signature!.trim().isNotEmpty) ...<Widget>[
                        const SizedBox(height: 8),
                        XBbCodeView.fromRaw(
                          author.signature!,
                          scopeTag: 'sig:${author.uid}',
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 14,
                        runSpacing: 6,
                        children: <Widget>[
                          Text(
                            '${author.threads} 帖子',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                          Text(
                            '${author.posts} 回复',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                          if (author.waterDrops > 0)
                            Text(
                              '${author.waterDrops} 水滴',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: palette.inkSecondary,
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                        ],
                      ),
                      if (author.frequentForums.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: <Widget>[
                            for (final f in author.frequentForums.take(5))
                              ActionChip(
                                visualDensity: VisualDensity.compact,
                                label: Text('${f.forumName} (${f.count})'),
                                onPressed: () =>
                                    context.go('/forums?fid=${f.forumId}'),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),
                TabBar(
                  controller: _tabController,
                  tabs: const <Tab>[
                    Tab(text: '帖子'),
                    Tab(text: '回复'),
                  ],
                ),
              ],
            ),
          ),
        ],
        body: XAnimatedTabView(
          controller: _tabController,
          children: <Widget>[
            _threads.isEmpty
                ? Center(
                    child: Text(
                      '暂无发帖记录',
                      style: TextStyle(color: palette.inkSecondary),
                    ),
                  )
                : ListView.builder(
                    itemCount: _threads.length + (_threadsHasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= _threads.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Center(
                            child: _loadingMoreThreads
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : TextButton(
                                    onPressed: _loadMoreThreads,
                                    child: const Text('加载更多帖子'),
                                  ),
                          ),
                        );
                      }
                      return XFeedCard(item: _threads[index]);
                    },
                  ),
            _posts.isEmpty
                ? Center(
                    child: Text(
                      '暂无回复记录',
                      style: TextStyle(color: palette.inkSecondary),
                    ),
                  )
                : ListView.builder(
                    itemCount: _posts.length + (_postsHasMore ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= _posts.length) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          child: Center(
                            child: _loadingMorePosts
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : TextButton(
                                    onPressed: _loadMorePosts,
                                    child: const Text('加载更多回复'),
                                  ),
                          ),
                        );
                      }
                      final p = _posts[index];
                      return XHoverSurface(
                        onTap: () => context.push(
                          '/thread/${p.threadId}?pid=${p.sourcePostId}',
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
                                    p.forumName,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.inkSecondary,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    formatRelativeTime(p.postedAt),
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
                                p.subject,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.inkPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                p.excerpt.isNotEmpty ? p.excerpt : p.content,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: palette.inkSecondary,
                                ),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ],
        ),
      ),
    );
  }
}
