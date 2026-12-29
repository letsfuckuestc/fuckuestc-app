import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_bbcode_view.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

/// Public Author Profile screen (`/author/:uid`).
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
        _loading = false;
      });
      return;
    }

    try {
      final client = ref.read(fuckUestcClientProvider);
      final threadResp = await client.fetchAuthorProfile(
        widget.uid,
      );
      final postResp = await client.fetchAuthorProfile(
        widget.uid,
        tab: 'posts',
      );
      if (!mounted) return;
      setState(() {
        _author = threadResp.author;
        _threads = threadResp.threads;
        _posts = postResp.posts;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleFollow() async {
    final author = _author;
    if (author == null) return;
    final next = !author.isFollowing;
    setState(() => _author = author.copyWith(isFollowing: next));
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).updateAuthorPreference(
            authorId: author.uid,
            action: next ? 'follow' : 'unfollow',
          );
      ref.read(xToastProvider.notifier).show(
            next ? '已关注 @${author.username}' : '已取消关注',
          );
    } catch (_) {
      if (mounted) setState(() => _author = author);
    }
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
                      child: XAvatar(
                        name: author.username,
                        authorId: author.uid,
                        avatarUrl: author.avatarUrl,
                        size: 76,
                        borderWidth: 4,
                        borderColor: palette.surface,
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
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
        body: TabBarView(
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
                    itemCount: _threads.length,
                    itemBuilder: (context, index) =>
                        XFeedCard(item: _threads[index]),
                  ),
            _posts.isEmpty
                ? Center(
                    child: Text(
                      '暂无回复记录',
                      style: TextStyle(color: palette.inkSecondary),
                    ),
                  )
                : ListView.builder(
                    itemCount: _posts.length,
                    itemBuilder: (context, index) {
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
