import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_account_switcher_sheet.dart';
import '../../shared/widgets/x_adaptive_shell.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_toast.dart';

class _NotifTabSpec {
  const _NotifTabSpec(this.kind, this.label);
  final String kind;
  final String label;
}

const List<_NotifTabSpec> _kNotifTabs = <_NotifTabSpec>[
  _NotifTabSpec('all', '全部'),
  _NotifTabSpec('reply', '回复'),
  _NotifTabSpec('comment', '点评'),
  _NotifTabSpec('at', '提到我'),
  _NotifTabSpec('chat', '站内信'),
  _NotifTabSpec('system', '系统'),
];

const Color _kXBlue = Color(0xFF1D9BF0);

/// Pure X-style Notifications center (zero automation forms or keep-alive clutter).
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  static final Map<String, HepanNotificationsPage> _memoryCache =
      <String, HepanNotificationsPage>{};

  String _activeKind = 'all';
  int _page = 1;
  int _loadGen = 0;
  bool _loading = false;
  bool _markingAll = false;
  String? _error;
  bool _needsAuth = false;
  HepanNotificationsPage? _data;

  String _cacheKeyFor(AuthSessionState auth, String kind, int page) {
    final uid = auth.boundBbsUid ?? auth.hepanSession?.bbsUid ?? 0;
    return '$uid:$kind:$page';
  }

  void _storeInCache(String key, HepanNotificationsPage value) {
    _memoryCache.remove(key);
    _memoryCache[key] = value;
    while (_memoryCache.length > 16) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  @override
  void initState() {
    super.initState();
    final auth = ref.read(authSessionProvider);
    final cached = _memoryCache[_cacheKeyFor(auth, _activeKind, _page)];
    if (cached != null) {
      _data = cached;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<void> _load({
    bool resetPage = false,
    bool forceRefresh = false,
  }) async {
    if (resetPage) _page = 1;
    final gen = ++_loadGen;
    final reqKind = _activeKind;
    final reqPage = _page;
    final auth = ref.read(authSessionProvider);
    final hasDirect = auth.hepanSession?.isValid ?? false;
    final hasCloud = auth.isAuthenticated && auth.hasServerHepanFallback;

    if (!hasDirect && !hasCloud) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _needsAuth = true;
        _error = null;
        _data = null;
      });
      return;
    }

    final cacheKey = _cacheKeyFor(auth, reqKind, reqPage);
    final cachedSnapshot = forceRefresh ? null : _memoryCache[cacheKey];
    final switchingView =
        _data != null && (_data!.kind != reqKind || _data!.page != reqPage);
    setState(() {
      _loading = true;
      _error = null;
      _needsAuth = false;
      if (cachedSnapshot != null) {
        _data = cachedSnapshot;
      } else if (switchingView && (!hasCloud || forceRefresh)) {
        _data = null;
      }
    });

    HepanNotificationsPage? result;
    String? errMsg;
    var cloudExpired = false;
    var expired = false;
    final directMatchesActive = hasDirect &&
        (auth.boundBbsUid == null ||
            auth.hepanSession!.bbsUid == auth.boundBbsUid);

    // 1. Prefer server DB-backed notification snapshot when cloud-bound:
    //    default reads (`refresh: false`) hit SQLite instantaneously without
    //    live upstream fetches; explicit pull-to-refresh / button passes `refresh: true`.
    if (hasCloud) {
      try {
        result = await ref.read(fuckUestcClientProvider).fetchNotifications(
              kind: reqKind,
              page: reqPage,
              refresh: forceRefresh,
            );
      } on FuckUestcApiException catch (e) {
        cloudExpired = e.statusCode == 428 ||
            e.code == 'BBS_CRED_EXPIRED' ||
            e.code == 'NOT_BOUND';
        if (cloudExpired && !directMatchesActive) {
          expired = true;
        }
        errMsg = e.message;
      } catch (e) {
        errMsg = '读取云端通知失败：$e';
      }
    }

    // 2. Device-local direct session fallback ONLY when it belongs to the active
    //    Hepan UID (or no cloud binding exists), preventing cross-account leakage.
    if (result == null && directMatchesActive && !expired) {
      try {
        result = await ref
            .read(hepanDirectClientProvider)
            .fetchNotifications(kind: reqKind, page: reqPage);
      } on HepanSessionExpiredException catch (e) {
        unawaited(
          ref.read(authSessionProvider.notifier).refreshHepanSession(),
        );
        if (!hasCloud || cloudExpired) {
          expired = true;
          errMsg = e.message;
        }
      } catch (e) {
        if (cloudExpired) {
          expired = true;
        }
        errMsg ??= '直连拉取原站通知失败：$e';
      }
    }

    if (!mounted || gen != _loadGen) return;
    final resolvedErr = result == null ? (errMsg ?? '同步失败，请稍后重试') : null;
    setState(() {
      _loading = false;
      _needsAuth = expired;
      if (expired || (result == null && switchingView)) {
        _data = null;
      }
      _error = resolvedErr;
      if (result != null) {
        _data = result;
        _storeInCache(cacheKey, result);
      }
    });
    if (result != null) {
      ref.read(unreadNotificationCountProvider.notifier).setCount(
            result.unreadTotal,
          );
    } else if (!expired && _data != null && resolvedErr != null) {
      ref.read(xToastProvider.notifier).show(
            resolvedErr,
            kind: XToastKind.warning,
          );
    }
  }

  /// Marks [targets] read and returns the actual number of items marked.
  Future<int> _markItemsRead(
    List<({int id, String kind})> targets, {
    required bool preferDirect,
  }) async {
    if (targets.isEmpty) return 0;
    final auth = ref.read(authSessionProvider);
    final origDirectUid = auth.hepanSession?.bbsUid ?? 0;
    final origBoundUid = auth.boundBbsUid ?? 0;
    final hasDirect = (auth.hepanSession?.isValid ?? false) &&
        (origBoundUid <= 0 || origDirectUid == origBoundUid);
    final hasCloud = auth.isAuthenticated && auth.hasServerHepanFallback;

    if (preferDirect && hasDirect && origDirectUid > 0) {
      var marked = 0;
      final remaining = <({int id, String kind})>[];
      final hepan = ref.read(hepanDirectClientProvider);
      for (final t in targets) {
        // P1-13: Abort direct batch if the user switched active Hepan accounts
        // mid-flight so we never send account A's notification IDs under B.
        final liveUid = ref.read(authSessionProvider).hepanSession?.bbsUid ?? 0;
        if (liveUid != origDirectUid) {
          return marked;
        }
        try {
          await hepan.markNotificationRead(id: t.id, kind: t.kind);
          marked++;
        } catch (_) {
          remaining.add(t);
        }
      }
      if (remaining.isEmpty || !hasCloud) {
        return marked;
      }
      targets = remaining;
      if (marked > 0) {
        if ((ref.read(authSessionProvider).boundBbsUid ?? 0) != origBoundUid) {
          return marked;
        }
        try {
          final client = ref.read(fuckUestcClientProvider);
          for (var i = 0; i < targets.length; i += 20) {
            if ((ref.read(authSessionProvider).boundBbsUid ?? 0) !=
                origBoundUid) {
              break;
            }
            final chunk = targets.sublist(
              i,
              (i + 20) > targets.length ? targets.length : i + 20,
            );
            marked += await client.markNotificationsRead(chunk);
          }
        } catch (_) {
          // Return partial direct success count.
        }
        return marked;
      }
    }

    if (hasCloud) {
      var marked = 0;
      try {
        final client = ref.read(fuckUestcClientProvider);
        for (var i = 0; i < targets.length; i += 20) {
          if ((ref.read(authSessionProvider).boundBbsUid ?? 0) !=
              origBoundUid) {
            break;
          }
          final chunk = targets.sublist(
            i,
            (i + 20) > targets.length ? targets.length : i + 20,
          );
          marked += await client.markNotificationsRead(chunk);
        }
      } catch (_) {
        // Return whatever chunks actually succeeded.
      }
      return marked;
    }
    return 0;
  }

  void _clearCacheForActiveUser() {
    final auth = ref.read(authSessionProvider);
    final uid = auth.boundBbsUid ?? auth.hepanSession?.bbsUid ?? 0;
    final prefix = '$uid:';
    _memoryCache.removeWhere((k, _) => k.startsWith(prefix));
  }

  Future<void> _markAllVisibleRead() async {
    final cur = _data;
    if (cur == null || _markingAll || _activeKind == 'chat') return;
    final unread = cur.items
        .where((it) => it.unread && it.id > 0)
        .map((it) => (id: it.id, kind: it.kind))
        .toList(growable: false);
    final tabUnread = _tabBadgeCount(_activeKind);
    if (unread.isEmpty && tabUnread <= 0) return;
    final opGen = _loadGen;
    setState(() => _markingAll = true);
    var marked = 0;
    var usedCloudMarkAll = false;
    try {
      final auth = ref.read(authSessionProvider);
      final hasCloud = auth.isAuthenticated && auth.hasServerHepanFallback;
      if (!cur.viaDirect && hasCloud) {
        usedCloudMarkAll = true;
        marked = await ref.read(fuckUestcClientProvider).markNotificationsRead(
              unread,
              markAll: true,
              kind: cur.kind,
            );
      } else if (unread.isNotEmpty) {
        marked = await _markItemsRead(unread, preferDirect: cur.viaDirect);
      }
    } catch (_) {
      usedCloudMarkAll = false;
    } finally {
      // P1-10: Always clear `_markingAll` even when tab switching or refresh
      // bumped `_loadGen` while batch mark-read was running.
      if (mounted) {
        setState(() => _markingAll = false);
      }
    }
    if (!mounted || opGen != _loadGen) return;
    if (usedCloudMarkAll || marked >= unread.length && marked > 0) {
      _clearCacheForActiveUser();
      ref.read(xToastProvider.notifier).show(
            '已标为已读',
            kind: XToastKind.success,
          );
      unawaited(_load());
      unawaited(ref.read(unreadNotificationCountProvider.notifier).refresh());
    } else if (marked > 0) {
      _clearCacheForActiveUser();
      ref.read(xToastProvider.notifier).show(
            '已标记 $marked/${unread.length} 条为已读，其余请稍后重试',
            kind: XToastKind.warning,
          );
      unawaited(_load());
      unawaited(ref.read(unreadNotificationCountProvider.notifier).refresh());
    } else {
      ref.read(xToastProvider.notifier).show(
            '标记已读未生效，请检查河畔登录态',
            kind: XToastKind.warning,
          );
    }
  }

  Future<void> _openNotification(HepanNotificationItem item) async {
    final cur = _data;
    final opGen = _loadGen;
    if (item.unread && item.id > 0 && cur != null) {
      // Optimistically update local read state & badge immediately so tapping
      // a notification navigates at 0ms without blocking on upstream Hepan.
      final updatedItems = cur.items
          .map((e) => e.id == item.id ? e.copyWith(unread: false) : e)
          .toList(growable: false);
      final nextCounts = cur.counts.decrementKind(item.kind);
      final nextUnread = (cur.unreadTotal - 1).clamp(0, 99999);
      final updatedPage = HepanNotificationsPage(
        kind: cur.kind,
        page: cur.page,
        pageSize: cur.pageSize,
        total: cur.total,
        hasMore: cur.hasMore,
        unreadTotal: nextUnread,
        counts: nextCounts,
        items: updatedItems,
        chats: cur.chats,
        viaDirect: cur.viaDirect,
        syncedAt: cur.syncedAt,
        fromDb: cur.fromDb,
      );
      final auth = ref.read(authSessionProvider);
      _clearCacheForActiveUser();
      _storeInCache(_cacheKeyFor(auth, cur.kind, cur.page), updatedPage);
      setState(() {
        _data = updatedPage;
      });
      ref.read(unreadNotificationCountProvider.notifier).setCount(nextUnread);
      unawaited(
        _markItemsRead(
          <({int id, String kind})>[(id: item.id, kind: item.kind)],
          preferDirect: cur.viaDirect,
        ).then((marked) {
          if (!mounted || opGen != _loadGen) return;
          if (marked <= 0) {
            unawaited(_load());
          }
          unawaited(
            ref.read(unreadNotificationCountProvider.notifier).refresh(),
          );
        }),
      );
    }
    if (!mounted) return;
    if (item.threadId > 0) {
      final params = <String, String>{};
      final localUri = Uri.tryParse(item.localUrl);
      final pageStr = localUri?.queryParameters['page'];
      if (pageStr != null && int.tryParse(pageStr) != null) {
        params['page'] = pageStr;
      }
      if (item.sequenceNo != null && item.sequenceNo! > 0) {
        params['floor'] = '${item.sequenceNo}';
      }
      if (item.postId > 0) {
        params['pid'] = '${item.postId}';
      }
      final routeUri = Uri(
        path: '/thread/${item.threadId}',
        queryParameters: params.isEmpty ? null : params,
      );
      unawaited(context.push(routeUri.toString()));
      return;
    }
    final uri = Uri.tryParse(item.sourceUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  int _tabBadgeCount(String kind) {
    final c = _data?.counts;
    if (c == null) return 0;
    if (kind == 'all') return c.posts + c.system;
    if (kind == 'chat') return c.chat;
    if (kind == 'system') return c.system;
    return c.byKind[kind] ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      final changed = prev?.isAuthenticated != next.isAuthenticated ||
          prev?.isDemoMode != next.isDemoMode ||
          prev?.bootstrap?.user.id != next.bootstrap?.user.id ||
          prev?.hepanSession?.bbsUid != next.hepanSession?.bbsUid ||
          prev?.hepanSession?.authorization !=
              next.hepanSession?.authorization ||
          prev?.bbsBinding?.bbsUid != next.bbsBinding?.bbsUid;
      if (changed && mounted) {
        _loadGen++;
        setState(() {
          _data = _memoryCache[_cacheKeyFor(next, _activeKind, 1)];
          _error = null;
          _page = 1;
          _markingAll = false;
        });
        unawaited(_load(resetPage: true));
      }
    });
    // Auto-refresh from SQLite silently whenever global unread count grows
    // (critical because IndexedStack keeps NotificationsScreen alive off-tab).
    ref.listen<int>(unreadNotificationCountProvider, (prev, next) {
      if (prev != null && next != prev && mounted && !_loading) {
        if (_data == null || next != _data!.unreadTotal) {
          unawaited(_load());
        }
      }
    });
    final auth = ref.watch(authSessionProvider);
    final isMobile = MediaQuery.sizeOf(context).width < kTabletShellBreakpoint;
    final unreadVisible =
        _data?.items.where((it) => it.unread && it.id > 0).length ?? 0;

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // Pure X flat header
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  if (isMobile) ...<Widget>[
                    GestureDetector(
                      onTap: () => XShellScope.openDrawerOf(context),
                      child: XAvatar(
                        name: auth.bootstrap?.user.username ?? '访客',
                        authorId: auth.boundBbsUid,
                        avatarUrl: auth.bootstrap?.user.avatarUrl,
                        size: 30,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Text(
                    '通知',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  if ((_data?.syncedAt ?? 0) > 0 &&
                      !auth.hasMultipleHepanAccounts) ...<Widget>[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '更新于 ${formatRelativeTime(_data!.syncedAt)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ),
                  ],
                  if (auth.hasMultipleHepanAccounts) ...<Widget>[
                    const SizedBox(width: 8),
                    Flexible(
                      child: InkWell(
                        key: const Key('notif_account_switch_btn'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => showHepanAccountSwitcherSheet(context),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: palette.divider),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  '@${auth.boundBbsUsername.isNotEmpty ? auth.boundBbsUsername : (auth.hepanSession?.bbsUsername ?? '切换')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 16,
                                color: palette.inkSecondary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (unreadVisible > 0 ||
                      (_activeKind != 'chat' &&
                          _tabBadgeCount(_activeKind) > 0))
                    TextButton(
                      onPressed: _markingAll ? null : _markAllVisibleRead,
                      style: TextButton.styleFrom(
                        foregroundColor: _kXBlue,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: Text(
                        _markingAll ? '处理中…' : '全部已读',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: '从原站刷新通知',
                    onPressed:
                        _loading ? null : () => _load(forceRefresh: true),
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 21,
                      color: palette.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),

            // X underline tabs
            Container(
              height: 46,
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                children: <Widget>[
                  for (final tab in _kNotifTabs)
                    _NotifTabButton(
                      label: tab.label,
                      selected: _activeKind == tab.kind,
                      badgeCount: _tabBadgeCount(tab.kind),
                      onTap: () {
                        if (_activeKind == tab.kind) return;
                        setState(() {
                          _activeKind = tab.kind;
                          _page = 1;
                        });
                        unawaited(_load());
                      },
                    ),
                ],
              ),
            ),

            // Notification feed immediately below tabs
            Expanded(
              child: _buildBody(context, palette),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, XPalette palette) {
    if (_needsAuth) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(
                Icons.notifications_none_rounded,
                size: 46,
                color: _kXBlue,
              ),
              const SizedBox(height: 12),
              Text(
                '连接清水河畔以同步通知',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '支持本机直连或云端绑定会话同步原站回复、点评、@提及与站内信，未读将以 X 蓝点实时提示。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.55,
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () => context.push('/hepan-connect'),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.inkPrimary,
                  foregroundColor: palette.surface,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 12,
                  ),
                ),
                child: const Text(
                  '前往连接河畔账号',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_loading && _data == null) {
      return ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: 5,
        separatorBuilder: (_, __) => Divider(color: palette.divider, height: 1),
        itemBuilder: (_, __) => _SkeletonRow(palette: palette),
      );
    }

    if (_error != null && _data == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.inkSecondary, fontSize: 14),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => _load(forceRefresh: true),
                style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final pageData = _data;
    if (pageData == null) return const SizedBox.shrink();

    if (_activeKind == 'chat') {
      if (pageData.chats.isEmpty) {
        return _EmptyNotifications(
          palette: palette,
          title: '暂无新站内信',
          subtitle: '清水河畔站内私信会在这里显示预览，点击可跳转原站回复。',
        );
      }
      return RefreshIndicator(
        onRefresh: () => _load(forceRefresh: true),
        child: ListView.separated(
          itemCount: pageData.chats.length,
          separatorBuilder: (_, __) =>
              Divider(color: palette.divider, height: 1),
          itemBuilder: (context, idx) {
            final chat = pageData.chats[idx];
            return _ChatRow(
              chat: chat,
              onTap: () async {
                final uri = Uri.tryParse(chat.sourceUrl);
                if (uri != null) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
            );
          },
        ),
      );
    }

    if (pageData.items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(forceRefresh: true),
        child: ListView(
          children: <Widget>[
            SizedBox(
              height: 320,
              child: _EmptyNotifications(
                palette: palette,
                title: '暂无此类通知',
                subtitle: '当有新回复、点评或 @提及 时，这里会自动同步并亮起 X 蓝色提醒。',
              ),
            ),
          ],
        ),
      );
    }

    final showPager = _page > 1 || pageData.hasMore;
    return RefreshIndicator(
      onRefresh: () => _load(forceRefresh: true),
      child: ListView.separated(
        itemCount: pageData.items.length + (showPager ? 1 : 0),
        separatorBuilder: (_, __) => Divider(color: palette.divider, height: 1),
        itemBuilder: (context, idx) {
          if (idx >= pageData.items.length) {
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  OutlinedButton(
                    onPressed: _page > 1 && !_loading
                        ? () {
                            setState(() => _page--);
                            unawaited(_load());
                          }
                        : null,
                    style:
                        OutlinedButton.styleFrom(shape: const StadiumBorder()),
                    child: const Text('上一页'),
                  ),
                  Text(
                    '第 $_page 页',
                    style: TextStyle(
                      fontSize: 13,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: pageData.hasMore && !_loading
                        ? () {
                            setState(() => _page++);
                            unawaited(_load());
                          }
                        : null,
                    style:
                        OutlinedButton.styleFrom(shape: const StadiumBorder()),
                    child: const Text('下一页'),
                  ),
                ],
              ),
            );
          }
          final item = pageData.items[idx];
          return _NotificationRow(
            item: item,
            onTap: () => _openNotification(item),
          );
        },
      ),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow({required this.palette});
  final XPalette palette;

  @override
  Widget build(BuildContext context) {
    final barColor = palette.inkTertiary.withValues(alpha: 0.14);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: barColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 120,
                  height: 12,
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  height: 12,
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: 180,
                  height: 12,
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NotifTabButton extends StatelessWidget {
  const _NotifTabButton({
    required this.label,
    required this.selected,
    required this.badgeCount,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final int badgeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? palette.inkPrimary : palette.inkSecondary,
                  ),
                ),
                if (badgeCount > 0) ...<Widget>[
                  const SizedBox(width: 5),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5.5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: _kXBlue,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        fontFeatures: XTheme.tabularFigures,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            if (selected)
              Positioned(
                bottom: 0,
                child: Container(
                  width: 44,
                  height: 3.5,
                  decoration: BoxDecoration(
                    color: _kXBlue,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({
    required this.item,
    required this.onTap,
  });

  final HepanNotificationItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final timeStr =
        item.dateline > 0 ? formatRelativeTime(item.dateline) : '';

    return Material(
      color: item.unread
          ? _kXBlue.withValues(alpha: 0.06)
          : palette.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  XAvatar(
                    name: item.author.isNotEmpty ? item.author : item.kindLabel,
                    authorId: item.authorId > 0 ? item.authorId : null,
                    size: 40,
                  ),
                  if (item.unread)
                    Positioned(
                      top: -1,
                      right: -1,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: _kXBlue,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.surface,
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text.rich(
                            TextSpan(
                              children: <InlineSpan>[
                                TextSpan(
                                  text: item.author.isNotEmpty
                                      ? item.author
                                      : '河畔系统',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.inkPrimary,
                                  ),
                                ),
                                TextSpan(
                                  text: ' ${item.actionText}',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (timeStr.isNotEmpty) ...<Widget>[
                          const SizedBox(width: 8),
                          Text(
                            timeStr,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.inkTertiary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (item.subject.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        item.subject,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                          color: palette.inkPrimary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    if (item.summary.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        item.summary,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: palette.inkSecondary,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 5),
                    Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: item.kindLabel,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.inkTertiary,
                            ),
                          ),
                          if (item.sequenceNo != null &&
                              item.sequenceNo! > 0) ...<InlineSpan>[
                            TextSpan(
                              text: ' · ',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.inkTertiary,
                              ),
                            ),
                            TextSpan(
                              text: '#${item.sequenceNo}楼',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: _kXBlue,
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                          ],
                        ],
                      ),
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

class _ChatRow extends StatelessWidget {
  const _ChatRow({required this.chat, required this.onTap});

  final HepanChatPreview chat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final timeStr =
        chat.lastDateline > 0 ? formatRelativeTime(chat.lastDateline) : '';
    return Material(
      color: chat.unread ? _kXBlue.withValues(alpha: 0.06) : palette.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  XAvatar(
                    name: chat.subject,
                    authorId: chat.toUid > 0 ? chat.toUid : null,
                    size: 40,
                  ),
                  if (chat.unread)
                    Positioned(
                      top: -1,
                      right: -1,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: _kXBlue,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: palette.surface,
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            chat.subject,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (timeStr.isNotEmpty)
                          Text(
                            timeStr,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.inkTertiary,
                            ),
                          ),
                      ],
                    ),
                    if (chat.lastSummary.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        chat.lastSummary,
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.48,
                          color: palette.inkSecondary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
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

class _EmptyNotifications extends StatelessWidget {
  const _EmptyNotifications({
    required this.palette,
    required this.title,
    required this.subtitle,
  });

  final XPalette palette;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.notifications_none_rounded,
              size: 40,
              color: palette.inkTertiary,
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: palette.inkPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: palette.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
