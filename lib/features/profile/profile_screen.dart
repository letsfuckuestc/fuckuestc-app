import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/widgets/x_account_switcher_sheet.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_feed_card.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

const int _kMaxAvatarUploadBytes = 2 * 1024 * 1024;

/// Faithful X Profile screen:
/// - `150px` accent banner + overlapping `80px` circular avatar with `4px` ring
/// - In-app Edit Profile dialog (B9 username update, native image picker avatar
///   upload with targeted avatar cache eviction, and clear custom avatar)
/// - Verified Hepan badge + cloud/direct status pill
/// - Stats row (`正在关注 · 收藏 · 赞过`) with `tabular-nums`
/// - Sticky 5-Tab (`帖子 / 回复 / 赞过 / 收藏 / 关注`) with inline bookmarks &
///   followed/muted authors management
class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _evictUserAvatarCaches({
    required String? previousAvatarUrl,
    required String? nextAvatarUrl,
    required int? bbsUid,
  }) async {
    final config = ref.read(appConfigProvider);
    final avatarCache = ref.read(avatarCacheManagerProvider);
    final negativeCache = ref.read(avatarNegativeCacheProvider);

    Future<void> evictRaw(String? raw) async {
      if (raw == null || raw.trim().isEmpty) return;
      final resolved = resolveSafeImageUrl(raw, config);
      if (resolved.isEmpty) return;
      final key = avatarCacheKeyForUrl(resolved, config, authorId: bbsUid);
      try {
        await avatarCache.removeFile(key);
        if (key != resolved) {
          await avatarCache.removeFile(resolved);
        }
      } catch (_) {
        // Best-effort disk eviction.
      }
    }

    await evictRaw(previousAvatarUrl);
    await evictRaw(nextAvatarUrl);
    if (bbsUid != null && bbsUid > 0) {
      await evictRaw(config.avatarUrl(bbsUid));
      await negativeCache.clearForUids(<int>[bbsUid]);
    }
    clearFailedImageUrlCache();
    try {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    } catch (_) {
      // Safe fallback in unit tests.
    }
    ref.invalidate(mediaCacheStatsProvider);
  }

  Future<void> _openEditProfileDialog() async {
    final session = ref.read(authSessionProvider);
    final user = session.bootstrap?.user;
    if (user == null) {
      ref.read(xToastProvider.notifier).show(
            '请先登录后编辑个人资料',
            kind: XToastKind.warning,
          );
      return;
    }

    final usernameCtrl = TextEditingController(text: user.username);
    var busy = false;
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final palette = ctx.xPalette;
          final liveSession = ref.watch(authSessionProvider);
          final liveUser = liveSession.bootstrap?.user ?? user;
          final liveBinding = liveSession.bbsBinding;
          final shareService = ref.read(nativeShareServiceProvider);

          Future<void> handleSaveUsername() async {
            final nextName = usernameCtrl.text.trim();
            if (nextName.isEmpty) {
              setDialogState(() => errorText = '用户名不能为空');
              return;
            }
            if (nextName == liveUser.username) {
              Navigator.of(ctx).pop();
              return;
            }
            if (liveSession.isDemoMode) {
              ref.read(authSessionProvider.notifier).updateBootstrapUser(
                    liveUser.copyWith(username: nextName),
                  );
              if (ctx.mounted) Navigator.of(ctx).pop();
              ref.read(xToastProvider.notifier).show(
                    '已更新演示用户名',
                    kind: XToastKind.success,
                  );
              return;
            }

            setDialogState(() {
              busy = true;
              errorText = null;
            });
            try {
              final updated = await ref
                  .read(fuckUestcClientProvider)
                  .updateProfileUsername(nextName);
              ref.read(authSessionProvider.notifier).updateBootstrapUser(
                    liveUser.copyWith(username: updated),
                  );
              unawaited(
                ref.read(authSessionProvider.notifier).refreshBootstrap(),
              );
              if (ctx.mounted) Navigator.of(ctx).pop();
              ref.read(xToastProvider.notifier).show(
                    '用户名已修改为 @$updated',
                    kind: XToastKind.success,
                  );
            } on FuckUestcApiException catch (err) {
              if (ctx.mounted) {
                setDialogState(() {
                  busy = false;
                  errorText = err.message;
                });
              }
            } catch (_) {
              if (ctx.mounted) {
                setDialogState(() {
                  busy = false;
                  errorText = '修改用户名失败，请稍后重试。';
                });
              }
            }
          }

          Future<void> handlePickAndUploadAvatar() async {
            if (liveSession.isDemoMode) {
              ref.read(xToastProvider.notifier).show(
                    '离线演示模式无法上传头像',
                    kind: XToastKind.warning,
                  );
              return;
            }
            if (!shareService.supportsImagePicker) {
              setDialogState(() => errorText = '当前平台暂不支持本地选图');
              return;
            }
            final picked = await shareService.pickImageFile();
            if (picked == null || !ctx.mounted) return;
            if (picked.bytes.length > _kMaxAvatarUploadBytes) {
              setDialogState(() => errorText = '头像文件不能超过 2 MB，请更换更小的图片。');
              return;
            }

            setDialogState(() {
              busy = true;
              errorText = null;
            });
            try {
              final prevAvatar = liveUser.avatarUrl;
              final newAvatarUrl = await ref
                  .read(fuckUestcClientProvider)
                  .uploadProfileAvatar(
                    bytes: picked.bytes,
                    filename: picked.filename,
                  );
              await _evictUserAvatarCaches(
                previousAvatarUrl: prevAvatar,
                nextAvatarUrl: newAvatarUrl,
                bbsUid: liveBinding?.bbsUid ?? liveSession.hepanSession?.bbsUid,
              );
              if (newAvatarUrl != null && newAvatarUrl.isNotEmpty) {
                ref.read(authSessionProvider.notifier).updateBootstrapUser(
                      liveUser.copyWith(avatarUrl: newAvatarUrl),
                    );
              }
              await ref.read(authSessionProvider.notifier).refreshBootstrap();
              if (ctx.mounted) {
                setDialogState(() => busy = false);
              }
              ref.read(xToastProvider.notifier).show(
                    '个人头像已更新',
                    kind: XToastKind.success,
                  );
            } on FuckUestcApiException catch (err) {
              if (ctx.mounted) {
                setDialogState(() {
                  busy = false;
                  errorText = err.message;
                });
              }
            } catch (_) {
              if (ctx.mounted) {
                setDialogState(() {
                  busy = false;
                  errorText = '上传头像失败，请检查图片格式（JPG/PNG/WebP）与网络。';
                });
              }
            }
          }

          Future<void> handleClearAvatar() async {
            if (liveSession.isDemoMode) {
              ref.read(authSessionProvider.notifier).updateBootstrapUser(
                    liveUser.copyWith(clearAvatarUrl: true),
                  );
              ref.read(xToastProvider.notifier).show('已清除自定义头像');
              return;
            }
            setDialogState(() {
              busy = true;
              errorText = null;
            });
            try {
              final prevAvatar = liveUser.avatarUrl;
              await ref.read(fuckUestcClientProvider).clearProfileAvatar();
              await _evictUserAvatarCaches(
                previousAvatarUrl: prevAvatar,
                nextAvatarUrl: null,
                bbsUid: liveBinding?.bbsUid ?? liveSession.hepanSession?.bbsUid,
              );
              ref.read(authSessionProvider.notifier).updateBootstrapUser(
                    liveUser.copyWith(clearAvatarUrl: true),
                  );
              await ref.read(authSessionProvider.notifier).refreshBootstrap();
              if (ctx.mounted) {
                setDialogState(() => busy = false);
              }
              ref.read(xToastProvider.notifier).show(
                    '已清除自定义头像',
                    kind: XToastKind.success,
                  );
            } on FuckUestcApiException catch (err) {
              if (ctx.mounted) {
                setDialogState(() {
                  busy = false;
                  errorText = err.message;
                });
              }
            } catch (_) {
              if (ctx.mounted) {
                setDialogState(() {
                  busy = false;
                  errorText = '清除头像失败，请稍后重试。';
                });
              }
            }
          }

          return AlertDialog(
            title: const Text('编辑个人资料'),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    XAvatar(
                      name: liveUser.username,
                      authorId:
                          liveBinding?.bbsUid ?? liveSession.hepanSession?.bbsUid,
                      avatarUrl: liveUser.avatarUrl,
                      size: 76,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: <Widget>[
                        FilledButton.tonalIcon(
                          key: const Key('profile_upload_avatar_btn'),
                          onPressed: busy ? null : handlePickAndUploadAvatar,
                          icon: const Icon(Icons.photo_library_outlined, size: 17),
                          label: const Text('更换头像'),
                        ),
                        if (liveUser.avatarUrl != null &&
                            liveUser.avatarUrl!.trim().isNotEmpty)
                          OutlinedButton.icon(
                            key: const Key('profile_clear_avatar_btn'),
                            onPressed: busy ? null : handleClearAvatar,
                            icon: const Icon(Icons.delete_outline_rounded, size: 17),
                            label: const Text('清除头像'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('profile_username_field'),
                      controller: usernameCtrl,
                      enabled: !busy,
                      decoration: const InputDecoration(
                        labelText: '站内用户名',
                        hintText: '输入新的站内用户名',
                        prefixIcon: Icon(Icons.alternate_email_rounded),
                      ),
                    ),
                    if (errorText != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          errorText!,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.statusError,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: busy ? null : () => Navigator.of(ctx).pop(),
                child: const Text('关闭'),
              ),
              FilledButton(
                key: const Key('profile_save_username_btn'),
                onPressed: busy ? null : handleSaveUsername,
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('保存用户名'),
              ),
            ],
          );
        },
      ),
    );

    usernameCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final boot = session.bootstrap;
    final user = boot?.user;
    final binding = boot?.bbsBinding;
    final hepan = session.hepanSession;

    final statusColor = switch (session.hepanHealth) {
      HepanHealthStatus.connectedMatched => palette.statusConnected,
      HepanHealthStatus.cloudRelayReady => palette.accent,
      HepanHealthStatus.connectedWarning => palette.statusWarning,
      HepanHealthStatus.disconnected => palette.statusError,
    };

    return NestedScrollView(
      headerSliverBuilder: (context, _) => <Widget>[
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 150px Accent Banner + Overlapping 80px Avatar with 4px ring
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Container(
                    height: 150,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: <Color>[
                          palette.accent,
                          palette.accentPressed,
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 16,
                    bottom: -44,
                    child: XAvatar(
                      name: user?.username ?? '访客',
                      authorId: binding?.bbsUid ?? hepan?.bbsUid,
                      avatarUrl: user?.avatarUrl,
                      size: 80,
                      borderWidth: 4,
                      borderColor: palette.surface,
                      onTap: user != null ? _openEditProfileDialog : null,
                    ),
                  ),
                ],
              ),

              // Action buttons row flush-right, strictly clearing the 88px avatar
              // (left 16 + width 88 + 12px gap = 116px left inset) so buttons
              // NEVER overlap the overlapping circular avatar at any width.
              SizedBox(
                width: double.infinity,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(116, 10, 16, 0),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        if (user != null)
                          OutlinedButton.icon(
                            key: const Key('profile_edit_btn'),
                            onPressed: _openEditProfileDialog,
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('编辑资料'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => context.push('/hepan-connect'),
                          icon: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: statusColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          label: Text(
                            hepan != null
                                ? '河畔已直连'
                                : (binding?.savedPasswordEnabled == true
                                    ? '云端密码就绪'
                                    : (session.hasServerHepanFallback
                                        ? '云端已绑定'
                                        : '连接河畔')),
                          ),
                        ),
                        IconButton.outlined(
                          tooltip: '设置',
                          onPressed: () => context.go('/settings'),
                          icon: Icon(
                            Icons.settings_outlined,
                            size: 20,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Identity & Verified Hepan Badge
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            user?.username ??
                                (session.isDemoMode ? '演示访客' : '未登录'),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: palette.inkPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (binding != null || hepan != null) ...<Widget>[
                          const SizedBox(width: 6),
                          Icon(
                            Icons.verified_rounded,
                            size: 19,
                            color: palette.accent,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      user != null ? '@${user.username}' : '请先登录清水河畔账号',
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.inkSecondary,
                      ),
                    ),
                    if (binding != null || hepan != null) ...<Widget>[
                      const SizedBox(height: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: session.hasMultipleHepanAccounts
                            ? () => showHepanAccountSwitcherSheet(context)
                            : null,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceElevated,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: palette.divider),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: statusColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  binding != null
                                      ? '清水河畔 · @${binding.bbsUsername} · UID ${binding.bbsUid}'
                                          '${binding.savedPasswordEnabled ? ' · 云端已存密码' : ''}'
                                      : '本机直连 · @${hepan!.bbsUsername} · UID ${hepan.bbsUid}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.inkPrimary,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              ),
                              if (session.hasMultipleHepanAccounts) ...<Widget>[
                                const SizedBox(width: 6),
                                Text(
                                  '切换 (${session.totalDistinctHepanAccounts})',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: palette.accent,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: palette.accent,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),

                    // Stats row: 正在关注 · 收藏 · 赞过
                    Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      children: <Widget>[
                        _ProfileStatItem(
                          count: boot?.followingCount ?? 0,
                          label: '正在关注',
                        ),
                        _ProfileStatItem(
                          count: boot?.bookmarkCount ?? 0,
                          label: '收藏',
                        ),
                        _ProfileStatItem(
                          count: boot?.likedCount ?? 0,
                          label: '赞过',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Sticky 5-Tab Bar (帖子 / 回复 / 赞过 / 收藏 / 关注)
        SliverPersistentHeader(
          pinned: true,
          delegate: _StickyTabBarDelegate(
            backgroundColor: palette.surface,
            dividerColor: palette.divider,
            tabBar: TabBar(
              controller: _tabController,
              tabs: const <Tab>[
                Tab(text: '帖子'),
                Tab(text: '回复'),
                Tab(text: '赞过'),
                Tab(text: '收藏'),
                Tab(text: '关注'),
              ],
            ),
          ),
        ),
      ],
      body: XAnimatedTabView(
        controller: _tabController,
        children: <Widget>[
          _ProfileAuthorTab(
            uid: binding?.bbsUid ?? hepan?.bbsUid,
            tab: 'threads',
          ),
          _ProfileAuthorTab(
            uid: binding?.bbsUid ?? hepan?.bbsUid,
            tab: 'posts',
          ),
          const _ProfileLikesTab(),
          const _ProfileBookmarksTab(),
          const _ProfileFollowingTab(),
        ],
      ),
    );
  }
}

class _ProfileStatItem extends StatelessWidget {
  const _ProfileStatItem({required this.count, required this.label});

  final int count;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 14,
          color: palette.inkSecondary,
          fontFeatures: XTheme.tabularFigures,
        ),
        children: <InlineSpan>[
          TextSpan(
            text: '$count',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: palette.inkPrimary,
            ),
          ),
          TextSpan(text: ' $label'),
        ],
      ),
    );
  }
}

class _StickyTabBarDelegate extends SliverPersistentHeaderDelegate {
  const _StickyTabBarDelegate({
    required this.tabBar,
    required this.backgroundColor,
    required this.dividerColor,
  });

  final TabBar tabBar;
  final Color backgroundColor;
  final Color dividerColor;

  @override
  double get minExtent => tabBar.preferredSize.height + 1;

  @override
  double get maxExtent => tabBar.preferredSize.height + 1;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border(bottom: BorderSide(color: dividerColor)),
      ),
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _StickyTabBarDelegate oldDelegate) {
    return backgroundColor != oldDelegate.backgroundColor ||
        dividerColor != oldDelegate.dividerColor;
  }
}

class _ProfileAuthorTab extends ConsumerStatefulWidget {
  const _ProfileAuthorTab({required this.uid, required this.tab});

  final int? uid;
  final String tab;

  @override
  ConsumerState<_ProfileAuthorTab> createState() => _ProfileAuthorTabState();
}

class _ProfileAuthorTabState extends ConsumerState<_ProfileAuthorTab> {
  bool _loading = true;
  int _loadSeq = 0;
  List<FeedCardItem> _threads = const <FeedCardItem>[];
  List<AuthorPostItem> _posts = const <AuthorPostItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _ProfileAuthorTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid || oldWidget.tab != widget.tab) {
      setState(() {
        _threads = const <FeedCardItem>[];
        _posts = const <AuthorPostItem>[];
        _loading = true;
      });
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final reqSeq = ++_loadSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _threads = DemoFixtures.feedCards;
        _posts = const <AuthorPostItem>[
          AuthorPostItem(
            threadId: 2513226,
            sourcePostId: '41912201',
            sequenceNo: 3,
            subject: '2026 成电秋招 IC / 后端 / 算法真实薪资与面试复盘汇总',
            forumName: '就业创业',
            author: '演示访客',
            excerpt: '收到，今晚晚饭后我把成都 / 深圳 / 上海三地的总包情况补齐。',
          ),
        ];
        _loading = false;
      });
      return;
    }

    final uid = widget.uid;
    if (!session.isAuthenticated || uid == null || uid <= 0) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _threads = const <FeedCardItem>[];
        _posts = const <AuthorPostItem>[];
        _loading = false;
      });
      return;
    }

    try {
      final resp = await ref
          .read(fuckUestcClientProvider)
          .fetchAuthorProfile(uid, tab: widget.tab);
      if (!mounted || _loadSeq != reqSeq || widget.uid != uid) return;
      setState(() {
        _threads = resp.threads;
        _posts = resp.posts;
        _loading = false;
      });
    } catch (_) {
      if (mounted && _loadSeq == reqSeq) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (!next.canBrowse && prev?.canBrowse == true) {
        _loadSeq++;
        setState(() {
          _threads = const <FeedCardItem>[];
          _posts = const <AuthorPostItem>[];
          _loading = false;
        });
      } else if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load());
      }
    });
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (widget.tab == 'threads') {
      if (_threads.isEmpty) {
        return Center(
          child: Text(
            '暂无归档主帖',
            style: TextStyle(color: palette.inkSecondary),
          ),
        );
      }
      return ListView.builder(
        itemCount: _threads.length,
        itemBuilder: (context, index) => XFeedCard(item: _threads[index]),
      );
    }

    if (_posts.isEmpty) {
      return Center(
        child: Text(
          '暂无归档回复',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }
    return ListView.builder(
      itemCount: _posts.length,
      itemBuilder: (context, index) {
        final item = _posts[index];
        return XHoverSurface(
          onTap: () => context.push(
            '/thread/${item.threadId}?pid=${item.sourcePostId}',
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.subject,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.excerpt.isNotEmpty ? item.excerpt : item.content,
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
    );
  }
}

class _ProfileLikesTab extends ConsumerStatefulWidget {
  const _ProfileLikesTab();

  @override
  ConsumerState<_ProfileLikesTab> createState() => _ProfileLikesTabState();
}

class _ProfileLikesTabState extends ConsumerState<_ProfileLikesTab> {
  bool _loading = true;
  int _loadSeq = 0;
  List<LikedPostItem> _likes = const <LikedPostItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final reqSeq = ++_loadSeq;
    setState(() => _loading = true);
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _likes = const <LikedPostItem>[
          LikedPostItem(
            threadId: 2513226,
            sourcePostId: '41912102',
            sequenceNo: 1,
            subject: '2026 成电秋招 IC / 后端 / 算法真实薪资与面试复盘汇总',
            forumName: '就业创业',
            author: 'cheems',
            excerpt: '整理了身边三十多位同学的秋招面经和真实定级…',
            supportCount: 164,
          ),
        ];
        _loading = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _likes = const <LikedPostItem>[];
        _loading = false;
      });
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchLikes();
      if (!mounted || _loadSeq != reqSeq) return;
      setState(() {
        _likes = resp.items;
        _loading = false;
      });
    } catch (_) {
      if (mounted && _loadSeq == reqSeq) setState(() => _loading = false);
    }
  }

  Future<void> _unlike(
    int index, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    final item = _likes[index];
    final pid = int.tryParse(item.sourcePostId) ?? 0;
    if (pid <= 0) return;

    final session = ref.read(authSessionProvider);
    final current = ReactionSnapshot(
      reaction: 'support',
      supportCount: item.supportCount,
      opposeCount: item.opposeCount,
    );

    final result = await ref.read(reactionCoordinatorProvider).toggleReaction(
          threadId: item.threadId,
          postId: pid,
          support: true,
          current: current,
          boundBbsUid: session.boundBbsUid,
          bindingId: session.bbsBinding?.id,
          boundBbsUsername: session.boundBbsUsername,
          allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
          allowServerFallback: session.hasServerHepanFallback,
        );

    if (!mounted) return;
    switch (result.kind) {
      case ReactionActionKind.succeeded:
        setState(() {
          _likes = List<LikedPostItem>.from(_likes)..removeAt(index);
        });
        ref.read(xToastProvider.notifier).show(
              '已在河畔取消点赞',
              kind: XToastKind.success,
            );
      case ReactionActionKind.needsHepanLogin:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '请先连接清水河畔',
              kind: XToastKind.warning,
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      case ReactionActionKind.accountMismatch:
        final match = result.accountMatch;
        if (match != null) {
          final res = await showAccountMismatchDialog(context, match: match);
          if (!mounted) return;
          if (res == MismatchResolution.reloginBoundAccount) {
            await context.push('/hepan-connect');
          } else if (res == MismatchResolution.directOnlyWithoutSync) {
            await _unlike(index, allowDirectOnlyOnMismatch: true);
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '取消点赞失败',
              kind: XToastKind.error,
            );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (!next.canBrowse && prev?.canBrowse == true) {
        _loadSeq++;
        setState(() {
          _likes = const <LikedPostItem>[];
          _loading = false;
        });
      } else if ((prev?.canBrowse != next.canBrowse && next.canBrowse) ||
          (prev?.boundBbsUid != next.boundBbsUid && next.isAuthenticated)) {
        unawaited(_load());
      }
    });
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_likes.isEmpty) {
      return Center(
        child: Text(
          '还没有赞过的帖子',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        itemCount: _likes.length,
        itemBuilder: (context, index) {
          final item = _likes[index];
          return XHoverSurface(
            onTap: () => context.push(
              '/thread/${item.threadId}?pid=${item.sourcePostId}',
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${item.author} · ${item.forumName}${item.sequenceNo != null ? ' · #${item.sequenceNo}楼' : ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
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
                        if (item.excerpt.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            item.excerpt,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  XActionIconButton(
                    icon: Icons.favorite_border_rounded,
                    activeIcon: Icons.favorite_rounded,
                    activeColor: palette.actionLike,
                    count: item.supportCount,
                    active: true,
                    tooltip: '取消点赞',
                    semanticLabel: '取消点赞',
                    onTap: () => _unlike(index),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Real inline Bookmarks list rendered directly inside Profile's 收藏 tab.
class _ProfileBookmarksTab extends ConsumerStatefulWidget {
  const _ProfileBookmarksTab();

  @override
  ConsumerState<_ProfileBookmarksTab> createState() =>
      _ProfileBookmarksTabState();
}

class _ProfileBookmarksTabState extends ConsumerState<_ProfileBookmarksTab> {
  bool _loading = true;
  bool _loadingMore = false;
  int _page = 1;
  bool _hasMore = false;
  List<BookmarkItem> _items = const <BookmarkItem>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load(reset: true));
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _page = 1;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _items = <BookmarkItem>[
          BookmarkItem(
            id: 1,
            threadId: DemoFixtures.feedCards.first.threadId,
            subject: DemoFixtures.feedCards.first.subject,
            forumName: DemoFixtures.feedCards.first.forumName,
            author: DemoFixtures.feedCards.first.author,
            note: '秋招重要薪资参考',
            tags: const <String>['求职'],
            pinned: true,
          ),
        ];
        _hasMore = false;
        _loading = false;
        _loadingMore = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() {
        _loading = false;
        _loadingMore = false;
      });
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchBookmarksParity(
            page: reset ? 1 : _page + 1,
          );
      if (!mounted) return;
      setState(() {
        _page = resp.page;
        _hasMore = resp.hasMore;
        _items = reset ? resp.items : <BookmarkItem>[..._items, ...resp.items];
        _loading = false;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.canBrowse != next.canBrowse && next.canBrowse) {
        unawaited(_load(reset: true));
      }
    });

    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }

    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '还没有收藏帖子',
              style: TextStyle(color: palette.inkSecondary),
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => context.go('/bookmarks'),
              child: const Text('前往收藏与阅读历史'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.builder(
        itemCount: _items.length + 1 + (_hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    '最近收藏',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: palette.inkSecondary,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => context.go('/bookmarks'),
                    child: const Text('完整管理 →'),
                  ),
                ],
              ),
            );
          }
          final itemIdx = index - 1;
          if (itemIdx >= _items.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: _loadingMore
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : TextButton(
                        onPressed: () => _load(reset: false),
                        child: const Text('加载更多收藏'),
                      ),
              ),
            );
          }
          final bm = _items[itemIdx];
          final suffix = bm.sourcePostId != null && bm.sourcePostId!.isNotEmpty
              ? '?pid=${bm.sourcePostId}'
              : (bm.floor != null ? '?floor=${bm.floor}' : '');
          return XHoverSurface(
            onTap: () => context.push('/thread/${bm.threadId}$suffix'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      if (bm.pinned) ...<Widget>[
                        Icon(
                          Icons.push_pin_rounded,
                          size: 13,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        '${bm.forumName.isEmpty ? '收藏' : bm.forumName}'
                        '${bm.author.isNotEmpty ? ' · ${bm.author}' : ''}',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkSecondary,
                        ),
                      ),
                      if (bm.floor != null) ...<Widget>[
                        const SizedBox(width: 6),
                        Text(
                          '#${bm.floor}楼',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: palette.accent,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    bm.subject,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: palette.inkPrimary,
                    ),
                  ),
                  if (bm.note.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
                    Text(
                      bm.note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                  if (bm.tags.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 5),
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
    );
  }
}

/// Following tab combining Following Feed + Followed Authors management + Muted
/// Authors management (`POST /api/author-preferences/item`).
class _ProfileFollowingTab extends ConsumerStatefulWidget {
  const _ProfileFollowingTab();

  @override
  ConsumerState<_ProfileFollowingTab> createState() =>
      _ProfileFollowingTabState();
}

class _ProfileFollowingTabState extends ConsumerState<_ProfileFollowingTab> {
  String _subView = 'feed'; // 'feed' | 'followed' | 'muted'
  bool _loading = true;
  List<FeedCardItem> _feedItems = const <FeedCardItem>[];
  AuthorPreferencesState _authorPrefs = const AuthorPreferencesState();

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
        _feedItems = DemoFixtures.feedCards;
        _authorPrefs = const AuthorPreferencesState(
          followed: <AuthorPreferenceEntry>[
            AuthorPreferenceEntry(
              authorId: 10086,
              authorName: 'cheems',
              isFollowed: true,
            ),
          ],
          muted: <AuthorPreferenceEntry>[
            AuthorPreferenceEntry(
              authorId: 40401,
              authorName: '广告小号',
              isMuted: true,
            ),
          ],
        );
        _loading = false;
      });
      return;
    }
    if (!session.isAuthenticated) {
      setState(() => _loading = false);
      return;
    }
    try {
      final client = ref.read(fuckUestcClientProvider);
      final feedFuture = client.fetchFollowingFeed();
      final authorPrefsFuture = client
          .fetchAuthorPreferencesState()
          .then<AuthorPreferencesState>(
            (v) => v,
            onError: (_, __) => const AuthorPreferencesState(),
          );
      final feed = await feedFuture;
      final prefs = await authorPrefsFuture;
      if (!mounted) return;
      setState(() {
        _feedItems = feed.items;
        _authorPrefs = prefs;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _removeAuthorPref(
    AuthorPreferenceEntry entry, {
    required String action,
  }) async {
    final prev = _authorPrefs;
    setState(() {
      _authorPrefs = AuthorPreferencesState(
        followed: action == 'unfollow'
            ? _authorPrefs.followed
                .where((e) => e.authorId != entry.authorId)
                .toList(growable: false)
            : _authorPrefs.followed,
        muted: action == 'unmute'
            ? _authorPrefs.muted
                .where((e) => e.authorId != entry.authorId)
                .toList(growable: false)
            : _authorPrefs.muted,
        maxFollowed: _authorPrefs.maxFollowed,
        maxMuted: _authorPrefs.maxMuted,
      );
    });

    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            action == 'unfollow'
                ? '已取消关注 @${entry.displayName}'
                : '已解除屏蔽 @${entry.displayName}',
            kind: XToastKind.success,
          );
      return;
    }

    try {
      await ref.read(fuckUestcClientProvider).setAuthorPreferenceItem(
            authorId: entry.authorId,
            action: action,
            authorName: entry.authorName,
          );
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            action == 'unfollow'
                ? '已取消关注 @${entry.displayName}'
                : '已解除屏蔽 @${entry.displayName}',
            kind: XToastKind.success,
          );
    } catch (_) {
      if (mounted) {
        setState(() => _authorPrefs = prev);
        ref
            .read(xToastProvider.notifier)
            .show('操作失败，请稍后重试', kind: XToastKind.error);
      }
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
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                ChoiceChip(
                  label: const Text('关注动态'),
                  selected: _subView == 'feed',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _subView = 'feed'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text('关注作者 (${_authorPrefs.followed.length})'),
                  selected: _subView == 'followed',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _subView = 'followed'),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text('屏蔽作者 (${_authorPrefs.muted.length})'),
                  selected: _subView == 'muted',
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _subView = 'muted'),
                ),
              ],
            ),
          ),
        ),
        Divider(color: palette.divider, height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : _buildSubContent(context, palette),
        ),
      ],
    );
  }

  Widget _buildSubContent(BuildContext context, XPalette palette) {
    if (_subView == 'feed') {
      if (_feedItems.isEmpty) {
        return Center(
          child: Text(
            '暂未关注作者或版面',
            style: TextStyle(color: palette.inkSecondary),
          ),
        );
      }
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          itemCount: _feedItems.length,
          itemBuilder: (context, index) => XFeedCard(item: _feedItems[index]),
        ),
      );
    }

    final isFollowedView = _subView == 'followed';
    final entries =
        isFollowedView ? _authorPrefs.followed : _authorPrefs.muted;
    if (entries.isEmpty) {
      return Center(
        child: Text(
          isFollowedView ? '尚未关注任何作者' : '尚未屏蔽任何作者',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        itemCount: entries.length,
        separatorBuilder: (_, __) => Divider(color: palette.divider, height: 1),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return ListTile(
            onTap: () => context.push('/author/${entry.authorId}'),
            leading: XAvatar(
              name: entry.displayName,
              authorId: entry.authorId,
              size: 38,
            ),
            title: Text(
              entry.displayName,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'UID ${entry.authorId}',
              style: const TextStyle(fontFeatures: XTheme.tabularFigures),
            ),
            trailing: OutlinedButton(
              onPressed: () => _removeAuthorPref(
                entry,
                action: isFollowedView ? 'unfollow' : 'unmute',
              ),
              child: Text(isFollowedView ? '取消关注' : '解除屏蔽'),
            ),
          );
        },
      ),
    );
  }
}
