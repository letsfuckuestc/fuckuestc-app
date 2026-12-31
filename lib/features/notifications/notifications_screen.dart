import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/utils/time_format.dart';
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
const Color _kXGreen = Color(0xFF00BA7C);
const Color _kXRed = Color(0xFFF4212E);

/// Authentic X-style Notifications center + Dual-Mode Online-Time Keep-Alive.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  String _activeKind = 'all';
  int _page = 1;
  int _loadGen = 0;
  bool _loading = false;
  bool _markingAll = false;
  bool _keepaliveExpanded = false;
  bool _cloudBusy = false;
  bool _waterExpanded = false;
  bool _waterBusy = false;
  String? _error;
  bool _needsAuth = false;
  HepanNotificationsPage? _data;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  Future<void> _load({bool resetPage = false}) async {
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

    final switchingView =
        _data != null && (_data!.kind != reqKind || _data!.page != reqPage);
    setState(() {
      _loading = true;
      _error = null;
      _needsAuth = false;
      if (switchingView) {
        _data = null;
      }
    });

    HepanNotificationsPage? result;
    String? errMsg;
    var expired = false;

    if (hasDirect) {
      try {
        result = await ref
            .read(hepanDirectClientProvider)
            .fetchNotifications(kind: reqKind, page: reqPage);
      } on HepanSessionExpiredException catch (e) {
        unawaited(
          ref.read(authSessionProvider.notifier).refreshHepanSession(),
        );
        if (!hasCloud) {
          expired = true;
          errMsg = e.message;
        }
      } catch (e) {
        if (!hasCloud) errMsg = '直连拉取原站通知失败：$e';
      }
    }

    if (result == null && hasCloud && !expired) {
      try {
        result = await ref
            .read(fuckUestcClientProvider)
            .fetchNotifications(kind: reqKind, page: reqPage);
      } on FuckUestcApiException catch (e) {
        expired = e.statusCode == 428 ||
            e.code == 'BBS_CRED_EXPIRED' ||
            e.code == 'NOT_BOUND';
        errMsg = e.message;
      } catch (e) {
        errMsg = '云端同步原站通知失败：$e';
      }
    }

    if (!mounted || gen != _loadGen) return;
    final resolvedErr = result == null ? (errMsg ?? '同步失败，请稍后重试') : null;
    setState(() {
      _loading = false;
      _needsAuth = expired;
      if (expired) {
        _data = null;
      }
      _error = resolvedErr;
      if (result != null) _data = result;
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
    final hasDirect = auth.hepanSession?.isValid ?? false;
    final hasCloud = auth.isAuthenticated && auth.hasServerHepanFallback;

    if (preferDirect && hasDirect) {
      var marked = 0;
      final remaining = <({int id, String kind})>[];
      final hepan = ref.read(hepanDirectClientProvider);
      for (final t in targets) {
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
      // Fall through to cloud relay only for failed direct items.
      targets = remaining;
      if (marked > 0) {
        try {
          final client = ref.read(fuckUestcClientProvider);
          for (var i = 0; i < targets.length; i += 20) {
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

  Future<void> _markAllVisibleRead() async {
    final cur = _data;
    if (cur == null || _markingAll) return;
    final unread = cur.items
        .where((it) => it.unread && it.id > 0)
        .map((it) => (id: it.id, kind: it.kind))
        .toList(growable: false);
    if (unread.isEmpty) return;
    final opGen = _loadGen;
    setState(() => _markingAll = true);
    final marked = await _markItemsRead(unread, preferDirect: cur.viaDirect);
    if (!mounted || opGen != _loadGen) return;
    setState(() => _markingAll = false);
    if (marked >= unread.length) {
      ref.read(xToastProvider.notifier).show(
            '已标为已读',
            kind: XToastKind.success,
          );
      unawaited(_load());
      unawaited(ref.read(unreadNotificationCountProvider.notifier).refresh());
    } else if (marked > 0) {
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
      final marked = await _markItemsRead(
        <({int id, String kind})>[(id: item.id, kind: item.kind)],
        preferDirect: cur.viaDirect,
      );
      if (marked > 0 && mounted && opGen == _loadGen && _data != null) {
        final updatedItems = _data!.items
            .map((e) => e.id == item.id ? e.copyWith(unread: false) : e)
            .toList(growable: false);
        final nextCounts = _data!.counts.decrementKind(item.kind);
        final nextUnread = (_data!.unreadTotal - 1).clamp(0, 99999);
        setState(() {
          _data = HepanNotificationsPage(
            kind: _data!.kind,
            page: _data!.page,
            pageSize: _data!.pageSize,
            total: _data!.total,
            hasMore: _data!.hasMore,
            unreadTotal: nextUnread,
            counts: nextCounts,
            items: updatedItems,
            chats: _data!.chats,
            viaDirect: _data!.viaDirect,
          );
        });
        ref
            .read(unreadNotificationCountProvider.notifier)
            .setCount(nextUnread);
        unawaited(
          ref.read(unreadNotificationCountProvider.notifier).refresh(),
        );
      }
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
    if (kind == 'all') return c.posts;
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
          _data = null;
          _error = null;
          _page = 1;
          _markingAll = false;
        });
        unawaited(_load(resetPage: true));
      }
    });
    final auth = ref.watch(authSessionProvider);
    final localKa = ref.watch(localKeepaliveProvider);
    final cloudKaAsync = ref.watch(cloudKeepaliveProvider);
    final cloudWaterAsync = ref.watch(cloudWaterProvider);
    final isMobile = MediaQuery.sizeOf(context).width < kTabletShellBreakpoint;
    final unreadVisible =
        _data?.items.where((it) => it.unread && it.id > 0).length ?? 0;

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // X-style flat header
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
                  if (_data != null) ...<Widget>[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _data!.viaDirect
                            ? _kXGreen.withValues(alpha: 0.14)
                            : _kXBlue.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _data!.viaDirect ? '本机直连' : '云端同步',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _data!.viaDirect ? _kXGreen : _kXBlue,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (unreadVisible > 0)
                    TextButton(
                      onPressed: _markingAll ? null : _markAllVisibleRead,
                      style: TextButton.styleFrom(
                        foregroundColor: _kXBlue,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      child: Text(
                        _markingAll ? '处理中…' : '全部标已读',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: '刷新通知',
                    onPressed: _loading ? null : _load,
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 21,
                      color: palette.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),

            // X-style underline tabs with blue active pill + blue unread count pills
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

            // Keep-Alive + DaHongLou Auto-Water + Notification feed sized against real remaining viewport
            Expanded(
              child: LayoutBuilder(
                builder: (context, viewportConstraints) {
                  final maxWaterExpandedHeight =
                      (viewportConstraints.maxHeight - 130.0).clamp(0.0, 360.0);
                  return Column(
                    children: <Widget>[
                      // Compact expandable Online-Time Keep-Alive bar (Dual-Mode)
                      _KeepaliveCard(
                        expanded: _keepaliveExpanded,
                        onToggleExpand: () => setState(
                          () => _keepaliveExpanded = !_keepaliveExpanded,
                        ),
                        hasDirectSession: auth.hepanSession?.isValid ?? false,
                        localState: localKa,
                        cloudStatus: cloudKaAsync.valueOrNull,
                        cloudBusy: _cloudBusy,
                        onToggleLocal: (val) => ref
                            .read(localKeepaliveProvider.notifier)
                            .setEnabled(val),
                        onPingLocal: () =>
                            ref.read(localKeepaliveProvider.notifier).pingNow(),
                        onToggleCloud: (val) async {
                          setState(() => _cloudBusy = true);
                          try {
                            await ref
                                .read(fuckUestcClientProvider)
                                .updateCloudKeepalive(enabled: val);
                            if (!mounted) return;
                            ref.invalidate(cloudKeepaliveProvider);
                            ref.read(xToastProvider.notifier).show(
                                  val ? '已开启云端 24×7 挂时长' : '已关闭云端挂时长',
                                  kind: XToastKind.success,
                                );
                          } on FuckUestcApiException catch (e) {
                            if (mounted) {
                              ref.read(xToastProvider.notifier).show(
                                    e.message,
                                    kind: XToastKind.warning,
                                  );
                            }
                          } finally {
                            if (mounted) setState(() => _cloudBusy = false);
                          }
                        },
                        onPingCloud: () async {
                          setState(() => _cloudBusy = true);
                          try {
                            final res = await ref
                                .read(fuckUestcClientProvider)
                                .pingCloudKeepalive();
                            if (!mounted) return;
                            ref.invalidate(cloudKeepaliveProvider);
                            ref.read(xToastProvider.notifier).show(
                                  res.lastStatus == 'ok' ||
                                          res.lastStatus == 'renewed'
                                      ? '云端心跳成功${res.lastOnlineHours != null ? ' · 在线 ${res.lastOnlineHours}h' : ''}'
                                      : (res.lastError.isNotEmpty
                                          ? res.lastError
                                          : '本次云端心跳未成功'),
                                  kind: (res.lastStatus == 'ok' ||
                                          res.lastStatus == 'renewed')
                                      ? XToastKind.success
                                      : XToastKind.warning,
                                );
                          } on FuckUestcApiException catch (e) {
                            if (mounted) {
                              ref.read(xToastProvider.notifier).show(
                                    e.message,
                                    kind: XToastKind.warning,
                                  );
                            }
                          } finally {
                            if (mounted) setState(() => _cloudBusy = false);
                          }
                        },
                      ),

                      // Compact expandable DaHongLou Auto-Water bar (Whitelist + Thread-Restricted + 9-Streak Safe)
                      if (cloudWaterAsync.valueOrNull != null &&
                          cloudWaterAsync.valueOrNull!.bbsBound)
                        _WaterCard(
                          key: ValueKey<String>(
                            'water_card_${auth.bootstrap?.user.id ?? 0}_${auth.bbsBinding?.bbsUid ?? 0}',
                          ),
                          expanded: _waterExpanded,
                          maxExpandedHeight: maxWaterExpandedHeight,
                          onToggleExpand: () => setState(
                            () => _waterExpanded = !_waterExpanded,
                          ),
                          status: cloudWaterAsync.valueOrNull!,
                          busy: _waterBusy,
                          onDisable: () async {
                            setState(() => _waterBusy = true);
                            try {
                              final updated = await ref
                                  .read(fuckUestcClientProvider)
                                  .updateCloudWater(enabled: false);
                              if (!mounted) return;
                              ref.invalidate(cloudWaterProvider);
                              ref.read(xToastProvider.notifier).show(
                                    updated.message.isNotEmpty
                                        ? updated.message
                                        : '已关闭大红楼自动水水',
                                    kind: XToastKind.success,
                                  );
                            } on FuckUestcApiException catch (e) {
                              if (mounted) {
                                ref.read(xToastProvider.notifier).show(
                                      e.message,
                                      kind: XToastKind.warning,
                                    );
                              }
                            } finally {
                              if (mounted) setState(() => _waterBusy = false);
                            }
                          },
                          onSave: ({
                            required bool enabled,
                            required int threadId,
                            required int burstCount,
                            required int intervalSeconds,
                            required int dailyLimit,
                            required String messageTemplate,
                            required bool randomizeMessage,
                          }) async {
                            setState(() => _waterBusy = true);
                            try {
                              final updated = await ref
                                  .read(fuckUestcClientProvider)
                                  .updateCloudWater(
                                    enabled: enabled,
                                    threadId: threadId,
                                    burstCount: burstCount,
                                    intervalSeconds: intervalSeconds,
                                    dailyLimit: dailyLimit,
                                    messageTemplate: messageTemplate,
                                    randomizeMessage: randomizeMessage,
                                  );
                              if (!mounted) return;
                              ref.invalidate(cloudWaterProvider);
                              ref.read(xToastProvider.notifier).show(
                                    updated.message.isNotEmpty
                                        ? updated.message
                                        : (enabled
                                            ? '已开启大红楼自动水水'
                                            : '已保存大红楼自动水水配置'),
                                    kind: XToastKind.success,
                                  );
                            } on FuckUestcApiException catch (e) {
                              if (mounted) {
                                ref.read(xToastProvider.notifier).show(
                                      e.message,
                                      kind: XToastKind.warning,
                                    );
                              }
                            } finally {
                              if (mounted) setState(() => _waterBusy = false);
                            }
                          },
                          onRunOnce: (threadId) async {
                            setState(() => _waterBusy = true);
                            try {
                              final res = await ref
                                  .read(fuckUestcClientProvider)
                                  .runCloudWaterOnce(threadId: threadId);
                              if (!mounted) return;
                              ref.invalidate(cloudWaterProvider);
                              ref.read(xToastProvider.notifier).show(
                                    res.message.isNotEmpty
                                        ? res.message
                                        : (res.roundSent > 0
                                            ? '已安全发送 ${res.roundSent} 条水水'
                                            : '本轮未发送'),
                                    kind: res.ok && res.roundSent > 0
                                        ? XToastKind.success
                                        : XToastKind.warning,
                                  );
                            } on FuckUestcApiException catch (e) {
                              if (mounted) {
                                ref.read(xToastProvider.notifier).show(
                                      e.message,
                                      kind: XToastKind.warning,
                                    );
                              }
                            } finally {
                              if (mounted) setState(() => _waterBusy = false);
                            }
                          },
                        ),

                      // Notification feed body
                      Expanded(
                        child: _buildBody(context, palette),
                      ),
                    ],
                  );
                },
              ),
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
                '支持本机直连（你自己的 IP）或云端绑定会话同步原站回复、点评、@提及与站内信，未读将以 X 蓝点实时提示。',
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
                  backgroundColor: _kXBlue,
                  foregroundColor: Colors.white,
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
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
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
                onPressed: _load,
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
        onRefresh: _load,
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
        onRefresh: _load,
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
      onRefresh: _load,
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

class _KeepaliveCard extends StatelessWidget {
  const _KeepaliveCard({
    required this.expanded,
    required this.onToggleExpand,
    required this.hasDirectSession,
    required this.localState,
    required this.cloudStatus,
    required this.cloudBusy,
    required this.onToggleLocal,
    required this.onPingLocal,
    required this.onToggleCloud,
    required this.onPingCloud,
  });

  final bool expanded;
  final VoidCallback onToggleExpand;
  final bool hasDirectSession;
  final LocalKeepaliveState localState;
  final CloudKeepaliveStatus? cloudStatus;
  final bool cloudBusy;
  final ValueChanged<bool> onToggleLocal;
  final VoidCallback onPingLocal;
  final ValueChanged<bool> onToggleCloud;
  final VoidCallback onPingCloud;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final hours = localState.onlineHours ?? cloudStatus?.lastOnlineHours;
    final anyActive = localState.enabled || (cloudStatus?.enabled ?? false);
    final anyError = localState.lastStatus == 'expired' ||
        localState.lastStatus == 'rate_limited' ||
        cloudStatus?.lastStatus == 'expired';
    final dotColor = anyError
        ? _kXRed
        : (anyActive ? _kXGreen : palette.inkTertiary);

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        children: <Widget>[
          InkWell(
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '河畔在线时长',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: palette.inkSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    hours != null ? '$hours 小时' : '待同步',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: palette.inkPrimary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: anyActive
                          ? _kXGreen.withValues(alpha: 0.14)
                          : palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      anyActive ? '挂机中' : '未开启',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: anyActive ? _kXGreen : palette.inkSecondary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    expanded ? '收起 ▴' : '挂时长 ▾',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _kXBlue,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Mode 1: Device-Local Keep-Alive (available to everyone!)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '本机直连挂时长（推荐 · 全员可用）',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: palette.inkPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '用你自己的设备 IP 每 ~3.7 分钟保活旧版 /forum.php · 累计 ${localState.estimatedMinutes} 分钟 (${localState.pingSuccessCount} 次)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.inkSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: localState.enabled,
                              onChanged: hasDirectSession ? onToggleLocal : null,
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            OutlinedButton(
                              onPressed:
                                  hasDirectSession && !localState.pinging
                                      ? onPingLocal
                                      : null,
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              child: Text(
                                localState.pinging ? '同步中…' : '立即检测并同步时长',
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (!hasDirectSession)
                              Text(
                                '需先连接本机河畔直连',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.inkTertiary,
                                ),
                              ),
                          ],
                        ),
                        if (localState.lastError.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 6),
                          Text(
                            localState.lastError,
                            style: const TextStyle(
                              fontSize: 12,
                              color: _kXRed,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Mode 2: Server 24x7 Cloud Keep-Alive (Whitelist)
                  if (cloudStatus != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: palette.divider),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      '云端 24×7 托管挂时长（白名单 · WARP）',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.inkPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      cloudStatus!.whitelisted
                                          ? '关掉客户端也在服务端错峰保活 · 累计 ${cloudStatus!.estimatedMinutes} 分钟 (${cloudStatus!.pingSuccessCount} 次)'
                                          : '当前账号未在云端托管白名单中，请使用上方本机直连挂时长或联系管理员开通',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (cloudStatus!.whitelisted &&
                                  cloudStatus!.featureEnabled)
                                Switch.adaptive(
                                  value: cloudStatus!.enabled,
                                  onChanged: (!cloudBusy &&
                                          cloudStatus!.hasUsableSession)
                                      ? onToggleCloud
                                      : null,
                                ),
                            ],
                          ),
                          if (cloudStatus!.whitelisted &&
                              cloudStatus!.featureEnabled) ...<Widget>[
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: (!cloudBusy &&
                                      cloudStatus!.hasUsableSession)
                                  ? onPingCloud
                                  : null,
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              child: Text(cloudBusy ? '同步中…' : '云端立即同步'),
                            ),
                          ],
                          if (cloudStatus!.lastError.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 6),
                            Text(
                              cloudStatus!.lastError,
                              style: const TextStyle(
                                fontSize: 12,
                                color: _kXRed,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                  const SizedBox(height: 8),
                  Text(
                    '机制说明：河畔仅对旧版 Discuz PHP 会话（/forum.php）按约 5 分钟活跃窗口计入在线时长，心跳会自动合并 Cookie 避免重置计时，小时数按原站整点延迟刷新。',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: palette.inkTertiary,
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
    final timeStr = item.dateline > 0
        ? formatRelativeTime(item.dateline)
        : '';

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
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: <Widget>[
                        _SmallChip(label: item.kindLabel),
                        if (item.sequenceNo != null && item.sequenceNo! > 0)
                          _SmallChip(
                            label: '#${item.sequenceNo}楼',
                            blue: true,
                          ),
                      ],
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
    final timeStr = chat.lastDateline > 0
        ? formatRelativeTime(chat.lastDateline)
        : '';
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

class _SmallChip extends StatelessWidget {
  const _SmallChip({required this.label, this.blue = false});
  final String label;
  final bool blue;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: blue ? _kXBlue.withValues(alpha: 0.12) : palette.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
        border: blue ? null : Border.all(color: palette.divider),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: blue ? FontWeight.w700 : FontWeight.w500,
          color: blue ? _kXBlue : palette.inkSecondary,
        ),
      ),
    );
  }
}

class _WaterCard extends StatefulWidget {
  const _WaterCard({
    super.key,
    required this.expanded,
    required this.maxExpandedHeight,
    required this.onToggleExpand,
    required this.status,
    required this.busy,
    required this.onDisable,
    required this.onSave,
    required this.onRunOnce,
  });

  final bool expanded;
  final double maxExpandedHeight;
  final VoidCallback onToggleExpand;
  final CloudWaterStatus status;
  final bool busy;
  final Future<void> Function() onDisable;
  final Future<void> Function({
    required bool enabled,
    required int threadId,
    required int burstCount,
    required int intervalSeconds,
    required int dailyLimit,
    required String messageTemplate,
    required bool randomizeMessage,
  }) onSave;
  final Future<void> Function(int threadId) onRunOnce;

  @override
  State<_WaterCard> createState() => _WaterCardState();
}

class _WaterCardState extends State<_WaterCard> {
  late int _selectedTid;
  late String _unit;
  late bool _randomize;
  late final TextEditingController _burstCtrl;
  late final TextEditingController _intvCtrl;
  late final TextEditingController _dailyCtrl;
  late final TextEditingController _msgCtrl;
  String? _validationError;

  static (int, String) _splitInterval(int seconds) {
    final s = seconds.clamp(30, 86400);
    if (s % 3600 == 0 && s >= 3600) return (s ~/ 3600, 'h');
    if (s % 60 == 0 && s >= 60) return (s ~/ 60, 'm');
    return (s, 's');
  }

  static bool _allowedIdsChanged(
    List<WaterAllowedThread> a,
    List<WaterAllowedThread> b,
  ) {
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].threadId != b[i].threadId || a[i].label != b[i].label) {
        return true;
      }
    }
    return false;
  }

  int _resolveEffectiveTid(CloudWaterStatus st) {
    if (st.allowedThreads.any((e) => e.threadId == _selectedTid)) {
      return _selectedTid;
    }
    if (st.allowedThreads.isNotEmpty) {
      return st.allowedThreads.first.threadId;
    }
    return _selectedTid;
  }

  void _syncFromStatus(CloudWaterStatus st) {
    final allowedIds = st.allowedThreads.map((e) => e.threadId).toSet();
    if (allowedIds.contains(st.threadId)) {
      _selectedTid = st.threadId;
    } else if (st.allowedThreads.isNotEmpty) {
      _selectedTid = st.allowedThreads.first.threadId;
    } else {
      _selectedTid = st.threadId;
    }
    final (iv, u) = _splitInterval(st.intervalSeconds);
    _unit = u;
    _randomize = st.randomizeMessage;
    _burstCtrl.text = '${st.burstCount}';
    _intvCtrl.text = '$iv';
    _dailyCtrl.text = '${st.dailyLimit}';
    _msgCtrl.text = st.messageTemplate;
    _validationError = null;
  }

  @override
  void initState() {
    super.initState();
    _burstCtrl = TextEditingController();
    _intvCtrl = TextEditingController();
    _dailyCtrl = TextEditingController();
    _msgCtrl = TextEditingController();
    _syncFromStatus(widget.status);
  }

  @override
  void didUpdateWidget(covariant _WaterCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.status;
    final b = widget.status;
    final allowChanged = _allowedIdsChanged(a.allowedThreads, b.allowedThreads);
    final serverChanged = a.threadId != b.threadId ||
        a.burstCount != b.burstCount ||
        a.intervalSeconds != b.intervalSeconds ||
        a.dailyLimit != b.dailyLimit ||
        a.messageTemplate != b.messageTemplate ||
        a.randomizeMessage != b.randomizeMessage ||
        allowChanged;
    if (serverChanged) {
      _syncFromStatus(b);
    } else if (!b.allowedThreads.any((e) => e.threadId == _selectedTid) &&
        b.allowedThreads.isNotEmpty) {
      _selectedTid = b.allowedThreads.first.threadId;
    }
  }

  @override
  void dispose() {
    _burstCtrl.dispose();
    _intvCtrl.dispose();
    _dailyCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  String _fmtNext(int ts) {
    if (ts <= 0) return '未排程';
    final dt =
        DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true).toLocal();
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${p2(dt.month)}-${p2(dt.day)} ${p2(dt.hour)}:${p2(dt.minute)}:${p2(dt.second)}';
  }

  void _submit({bool? enabledOverride}) {
    final st = widget.status;
    final effectiveTid = _resolveEffectiveTid(st);
    final burst = int.tryParse(_burstCtrl.text.trim()) ?? 0;
    if (burst < 1 || burst > st.maxBurstCount) {
      setState(() => _validationError = '受河畔 9 连硬规限制，每轮条数须在 1–${st.maxBurstCount} 之间。');
      return;
    }
    final rawVal = int.tryParse(_intvCtrl.text.trim()) ?? 0;
    final mult = _unit == 'h' ? 3600 : (_unit == 'm' ? 60 : 1);
    final intvSec = rawVal * mult;
    if (rawVal <= 0 ||
        intvSec < st.minIntervalSeconds ||
        intvSec > st.maxIntervalSeconds) {
      setState(
        () => _validationError =
            '发帖周期须在 ${st.minIntervalSeconds} 秒至 24 小时之间。',
      );
      return;
    }
    final rawDailyText = _dailyCtrl.text.trim();
    final daily = rawDailyText.isEmpty ? null : int.tryParse(rawDailyText);
    final maxDaily = st.maxDailyLimit;
    if (daily == null || daily < 0 || daily > 9007199254740991) {
      setState(
        () => _validationError = '请输入有效的单日上限整数（显式填 0 表示不限）。',
      );
      return;
    }
    if (maxDaily != null && maxDaily > 0 && (daily == 0 || daily > maxDaily)) {
      setState(
        () => _validationError = '单日上限须在 1–$maxDaily 之间。',
      );
      return;
    }
    final msg = _msgCtrl.text.trim().isEmpty ? '水水' : _msgCtrl.text.trim();
    setState(() => _validationError = null);
    unawaited(
      widget.onSave(
        enabled: enabledOverride ?? st.enabled,
        threadId: effectiveTid,
        burstCount: burst,
        intervalSeconds: intvSec,
        dailyLimit: daily,
        messageTemplate: msg,
        randomizeMessage: _randomize,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final st = widget.status;
    final effectiveTid = _resolveEffectiveTid(st);
    final dotColor = st.isActiveHealthy
        ? _kXGreen
        : (st.isWarningStatus ? _kXRed : palette.inkTertiary);

    return Container(
      key: const Key('notif_water_card'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const Key('notif_water_toggle_expand'),
            onTap: widget.onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Text(
                          '大红楼自动水水',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.inkSecondary,
                          ),
                        ),
                        Text(
                          st.dailyLimit == 0
                              ? '${st.todaySentCount} 条 · 不限'
                              : '${st.todaySentCount}/${st.dailyLimit} 条',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: palette.inkPrimary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: st.isActiveHealthy
                                ? _kXGreen.withValues(alpha: 0.14)
                                : (st.isWarningStatus
                                    ? _kXRed.withValues(alpha: 0.12)
                                    : palette.surfaceElevated),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            st.statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: st.isActiveHealthy
                                  ? _kXGreen
                                  : (st.isWarningStatus
                                      ? _kXRed
                                      : palette.inkSecondary),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    widget.expanded ? '收起 ▴' : '水水设置 ▾',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _kXBlue,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.expanded && widget.maxExpandedHeight > 0)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.maxExpandedHeight),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    // Metrics strip
                    Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: <Widget>[
                        GestureDetector(
                          onTap: effectiveTid > 0
                              ? () async {
                                  final uri = Uri.tryParse(
                                    'https://bbs.uestc.edu.cn/thread/$effectiveTid',
                                  );
                                  if (uri != null) {
                                    await launchUrl(
                                      uri,
                                      mode: LaunchMode.externalApplication,
                                    );
                                  }
                                }
                              : null,
                          child: Text(
                            '目标帖 #$effectiveTid ↗',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: _kXBlue,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ),
                        Text(
                          '累计 ${st.totalSentCount} 条',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                        Text(
                          '上次楼层 ${st.lastPostPosition > 0 ? '#${st.lastPostPosition}' : '—'}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                        Text(
                          '尾楼连楼 ${st.lastStreakSeen}/${st.hardStreakLimit}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                        Text(
                          '下次 ${_fmtNext(st.nextRunAt)}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (!st.featureEnabled || st.allowedThreads.isEmpty)
                      Text(
                        '服务端大红楼自动水水暂未开启或尚未配置指定帖子。',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkSecondary,
                        ),
                      )
                    else if (!st.whitelisted)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: palette.divider),
                        ),
                        child: Text(
                          '大红楼自动水水仅对白名单账号与指定帖子开放（以保护共享 WARP 出口与原站频控），如需开通请联系管理员在管理后台勾选「大红楼白名单」。',
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.5,
                            color: palette.inkSecondary,
                          ),
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: palette.divider),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            // Thread picker (strictly from admin allowlist)
                            DropdownButtonFormField<int>(
                              value: effectiveTid,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: '指定帖子（仅限管理员允许列表）',
                                isDense: true,
                              ),
                              items: <DropdownMenuItem<int>>[
                                for (final t in st.allowedThreads)
                                  DropdownMenuItem<int>(
                                    value: t.threadId,
                                    child: Text(
                                      '#${t.threadId} ${t.label}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: widget.busy
                                  ? null
                                  : (v) {
                                      if (v != null) {
                                        setState(() => _selectedTid = v);
                                      }
                                    },
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: TextField(
                                    controller: _burstCtrl,
                                    enabled: !widget.busy,
                                    keyboardType: TextInputType.number,
                                    decoration: InputDecoration(
                                      labelText:
                                          '每轮条数 (1-${st.maxBurstCount})',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    key: const Key('notif_water_daily_input'),
                                    controller: _dailyCtrl,
                                    enabled: !widget.busy,
                                    keyboardType: TextInputType.number,
                                    decoration: InputDecoration(
                                      labelText: st.maxDailyLimit != null &&
                                              st.maxDailyLimit! > 0
                                          ? '单日上限 (1-${st.maxDailyLimit})'
                                          : '单日上限 (0=不限)',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  flex: 3,
                                  child: TextField(
                                    controller: _intvCtrl,
                                    enabled: !widget.busy,
                                    keyboardType: TextInputType.number,
                                    decoration: const InputDecoration(
                                      labelText: '发帖周期',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  flex: 2,
                                  child: DropdownButtonFormField<String>(
                                    value: _unit,
                                    decoration: const InputDecoration(
                                      labelText: '单位',
                                      isDense: true,
                                    ),
                                    items: const <DropdownMenuItem<String>>[
                                      DropdownMenuItem<String>(
                                        value: 's',
                                        child: Text('秒'),
                                      ),
                                      DropdownMenuItem<String>(
                                        value: 'm',
                                        child: Text('分钟'),
                                      ),
                                      DropdownMenuItem<String>(
                                        value: 'h',
                                        child: Text('小时'),
                                      ),
                                    ],
                                    onChanged: widget.busy
                                        ? null
                                        : (v) {
                                            if (v != null) {
                                              setState(() => _unit = v);
                                            }
                                          },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _msgCtrl,
                              enabled: !widget.busy,
                              maxLength: 120,
                              decoration: const InputDecoration(
                                labelText: '水贴文案（默认「水水」）',
                                counterText: '',
                                isDense: true,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: <Widget>[
                                Checkbox(
                                  value: _randomize,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: widget.busy
                                      ? null
                                      : (v) => setState(
                                            () => _randomize = v ?? true,
                                          ),
                                ),
                                Expanded(
                                  child: Text(
                                    '随机附带河畔表情防原站重复拦截',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: palette.inkSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: <Widget>[
                                Switch.adaptive(
                                  key: const Key('notif_water_enable_switch'),
                                  value: st.enabled,
                                  activeTrackColor: _kXBlue,
                                  onChanged: (widget.busy ||
                                          (!st.enabled && !st.hasUsableSession))
                                      ? null
                                      : (val) {
                                          if (!val) {
                                            setState(
                                              () => _validationError = null,
                                            );
                                            unawaited(widget.onDisable());
                                          } else {
                                            _submit(enabledOverride: true);
                                          }
                                        },
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '开启服务端自动水水',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: palette.inkPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                OutlinedButton(
                                  onPressed:
                                      (widget.busy || !st.hasUsableSession)
                                          ? null
                                          : _submit,
                                  child: const Text('保存参数'),
                                ),
                                FilledButton(
                                  onPressed:
                                      (widget.busy || !st.hasUsableSession)
                                          ? null
                                          : () => unawaited(
                                                widget.onRunOnce(effectiveTid),
                                              ),
                                  style: FilledButton.styleFrom(
                                    backgroundColor: _kXBlue,
                                    foregroundColor: Colors.white,
                                  ),
                                  child: Text(
                                    widget.busy ? '执行中…' : '立即试水 1 条',
                                  ),
                                ),
                              ],
                            ),
                            if (!st.hasUsableSession) ...<Widget>[
                              const SizedBox(height: 6),
                              const Text(
                                '需先在「河畔直连管理」绑定河畔账号并保持有效登录态。',
                                style: TextStyle(fontSize: 12, color: _kXRed),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (_validationError != null) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        _validationError!,
                        style: const TextStyle(fontSize: 12, color: _kXRed),
                      ),
                    ] else if (st.lastError.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        st.lastError,
                        style: const TextStyle(fontSize: 12, color: _kXRed),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      '9 连硬规保护：每轮发帖前由服务端实时拉取原站倒序尾楼（不查本地归档库），末尾 9 条均为本人时自动跳过；多条连发时条间自动冷却 18–24 秒。',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.5,
                        color: palette.inkTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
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
