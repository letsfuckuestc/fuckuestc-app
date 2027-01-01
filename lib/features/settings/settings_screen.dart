import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/widgets/x_account_switcher_sheet.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_display_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_toast.dart';
import '../../shared/widgets/x_update_dialog.dart';
import 'preferences_sections.dart';

/// Full Web-parity Settings screen featuring:
/// 1. X Display (Light / Dim / Lights Out + 6 Accents)
/// 2. Reading Preferences (font scale, card density, posts/page)
/// 3. Dual-account & Cloud Hepan Binding shortcuts
/// 4. Persistent Disk Media/Avatar Cache stats & purge + offline sync queue
/// 5. Content Filters (7-bit `hide_mask`) & Style Guardrails (5-bit `guard_mask`)
/// 6. Feed Switches, Topics / 10-D Styles, & Ranking Presets / Core Knobs / Profile
/// 7. Forum & Author Mute/Follow Moderation
/// 8. Dual-channel Split Proxy Router
/// 9. Auto Update & Changelog (`/changelog`)
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _kTabLabels = <String>[
    '外观与阅读',
    '账号与河畔',
    '内容与推荐',
    '网络与缓存',
    '关于与更新',
  ];

  late final TabController _tabController;
  final TextEditingController _c1ProxyUrlController = TextEditingController();
  final TextEditingController _c2ProxyUrlController = TextEditingController();
  bool _syncedControllers = false;
  int _pendingSyncCount = 0;
  String? _proxyError;

  // Remote synced preferences state
  bool _prefsLoading = false;
  bool _prefsBusy = false;
  bool _showCoreRankingKnobs = false;
  UserPreferencesState _userPrefs = const UserPreferencesState();
  ForumModerationPreferences _forumPrefs = const ForumModerationPreferences();
  AuthorPreferencesState _authorPrefs = const AuthorPreferencesState();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _kTabLabels.length, vsync: this);
    unawaited(_refreshPendingCount());
    unawaited(_loadRemotePreferences());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _c1ProxyUrlController.dispose();
    _c2ProxyUrlController.dispose();
    super.dispose();
  }

  Future<void> _refreshPendingCount() async {
    final pending =
        await ref.read(localStoreProvider).listPendingReactionSyncs();
    if (mounted) {
      setState(() => _pendingSyncCount = pending.length);
    }
  }

  Future<void> _loadRemotePreferences() async {
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated) return;
    if (mounted) setState(() => _prefsLoading = true);
    try {
      final client = ref.read(fuckUestcClientProvider);
      final results = await Future.wait<dynamic>(<Future<dynamic>>[
        client.fetchUserPreferencesState().then<UserPreferencesState?>(
              (v) => v,
              onError: (_, __) => null,
            ),
        client
            .fetchForumModerationPreferences()
            .then<ForumModerationPreferences?>(
              (v) => v,
              onError: (_, __) => null,
            ),
        client.fetchAuthorPreferencesState().then<AuthorPreferencesState?>(
              (v) => v,
              onError: (_, __) => null,
            ),
      ]);
      if (!mounted) return;
      setState(() {
        if (results[0] is UserPreferencesState) {
          _userPrefs = results[0] as UserPreferencesState;
        }
        if (results[1] is ForumModerationPreferences) {
          _forumPrefs = results[1] as ForumModerationPreferences;
        }
        if (results[2] is AuthorPreferencesState) {
          _authorPrefs = results[2] as AuthorPreferencesState;
        }
        _prefsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _prefsLoading = false);
    }
  }

  Future<void> _updateTagMask(int nextMask) async {
    final prev = _userPrefs.hideMask;
    setState(() => _userPrefs = _userPrefs.copyWith(hideMask: nextMask));
    if (!ref.read(authSessionProvider).isAuthenticated) return;
    try {
      final saved =
          await ref.read(fuckUestcClientProvider).updateTagHideMask(nextMask);
      if (mounted) {
        setState(() => _userPrefs = _userPrefs.copyWith(hideMask: saved));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _userPrefs = _userPrefs.copyWith(hideMask: prev));
        ref
            .read(xToastProvider.notifier)
            .show('保存标签过滤偏好失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _updateGuardMask(int nextMask) async {
    final prev = _userPrefs.styleGuardMask;
    setState(
      () => _userPrefs = _userPrefs.copyWith(styleGuardMask: nextMask),
    );
    if (!ref.read(authSessionProvider).isAuthenticated) return;
    try {
      final saved = await ref
          .read(fuckUestcClientProvider)
          .updateStyleGuardMask(nextMask);
      if (mounted) {
        setState(
          () => _userPrefs = _userPrefs.copyWith(styleGuardMask: saved),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _userPrefs = _userPrefs.copyWith(styleGuardMask: prev),
        );
        ref
            .read(xToastProvider.notifier)
            .show('保存内容护栏失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _applyRankingUpdate({
    String? preset,
    Map<String, dynamic>? overrides,
    bool reset = false,
    bool resetImplicitOnly = false,
    String? scope,
    String? toastMessage,
  }) async {
    if (!ref.read(authSessionProvider).isAuthenticated) {
      ref.read(xToastProvider.notifier).show(
            '请先登录正式账号以同步推荐偏好',
            kind: XToastKind.warning,
          );
      return;
    }
    setState(() => _prefsBusy = true);
    try {
      await ref.read(fuckUestcClientProvider).updateRankingPreferences(
            preset: preset,
            overrides: overrides,
            reset: reset,
            resetImplicitOnly: resetImplicitOnly,
            scope: scope,
          );
      await _loadRemotePreferences();
      if (mounted && toastMessage != null) {
        ref.read(xToastProvider.notifier).show(
              toastMessage,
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
              '更新推荐算法偏好失败',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _prefsBusy = false);
    }
  }

  static String _clientReportSubtitle({
    required bool localEnabled,
    required bool serverEnabled,
    required bool isTrusted,
    required bool isAuthenticated,
  }) {
    if (!localEnabled) {
      return '已关闭 · 仅本地展示本机 IP 直连结果，不向归档服务器上报';
    }
    if (!isAuthenticated) {
      return '已开启 · 登录归档账号并开启河畔直连后，可信用户访问帖子会自动更新归档';
    }
    if (!serverEnabled) {
      return '已开启 · 服务端总开关当前已关闭，暂不上报';
    }
    if (!isTrusted) {
      return '服务端已开启 · 当前账号暂未加入可信上报白名单';
    }
    return '已开启（可信用户）· 本机 IP 获取帖子详情后自动同步更新归档与赞踩';
  }

  Future<void> _saveProxyConfig(DualProxyConfig current) async {
    final nextC1 = current.fuckuestc.copyWith(
      customUrl: _c1ProxyUrlController.text.trim(),
    );
    final nextC2 = current.hepanDirect.copyWith(
      customUrl: _c2ProxyUrlController.text.trim(),
    );
    final err1 = nextC1.validate();
    final err2 = nextC2.validate();
    if (err1 != null || err2 != null) {
      setState(() => _proxyError = err1 ?? err2);
      return;
    }
    setState(() => _proxyError = null);
    await ref
        .read(dualProxyConfigProvider.notifier)
        .update(DualProxyConfig(fuckuestc: nextC1, hepanDirect: nextC2));
    ref.read(xToastProvider.notifier).show(
          '双通道代理路由已保存并立即生效',
          kind: XToastKind.success,
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final session = ref.watch(authSessionProvider);
    final readingPrefs = ref.watch(readingPreferencesProvider);
    final proxy = ref.watch(dualProxyConfigProvider);
    final forumsAsync = ref.watch(forumsDirectoryProvider);

    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.isAuthenticated != next.isAuthenticated &&
          next.isAuthenticated) {
        unawaited(_loadRemotePreferences());
      }
    });

    if (!_syncedControllers) {
      _c1ProxyUrlController.text = proxy.fuckuestc.customUrl;
      _c2ProxyUrlController.text = proxy.hepanDirect.customUrl;
      _syncedControllers = true;
    }

    final forumNamesById = <int, String>{
      for (final f in forumsAsync.valueOrNull ?? const <ForumItem>[])
        f.forumId: f.forumName,
    };

    return Scaffold(
      backgroundColor: palette.surface,
      body: Column(
        children: <Widget>[
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: <Widget>[
                      Text(
                        '设置',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: palette.inkPrimary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'v${config.appVersion}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: palette.divider)),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: <Tab>[
                      for (final label in _kTabLabels) Tab(text: label),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: XAnimatedTabView(
              controller: _tabController,
              children: <Widget>[
                // Tab 0: 外观与阅读
                ListView(
                  key: const PageStorageKey<String>('settings_tab_appearance'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                  children: <Widget>[
                    const _SectionHeader(
                      title: '外观显示（X Display）',
                      subtitle: '纯白 Light · 暗蓝 Dim (#15202B) · 纯黑 Lights Out (#000000) · 9 款站点图标',
                    ),
                    const SizedBox(height: 10),
                    const XDisplayPicker(),
                    const SizedBox(height: 24),
                    Divider(color: palette.divider, height: 1),
                    const SizedBox(height: 20),
                    const _SectionHeader(
                      title: '阅读偏好',
                      subtitle: '字体大小倍率、列表卡片密度与帖子每页楼层数（本机持久保存）',
                    ),
                    const SizedBox(height: 10),
                    const ReadingPreferencesCard(),
                  ],
                ),

                // Tab 1: 账号与河畔
                ListView(
                  key: const PageStorageKey<String>('settings_tab_account'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                  children: <Widget>[
                    const _SectionHeader(
                      title: '账号与河畔云端绑定',
                      subtitle: '归档账号、云端河畔密码绑定与本机直连会话分离管理',
                    ),
                    const SizedBox(height: 10),
                    Material(
                      color: palette.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: palette.divider),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: <Widget>[
                          ListTile(
                            leading: Icon(
                              Icons.verified_user_outlined,
                              color: palette.accent,
                            ),
                            title: Text(
                              session.isAuthenticated
                                  ? '归档账号：@${session.bootstrap?.user.username ?? '已登录'}'
                                  : (session.isDemoMode
                                      ? '归档账号：离线演示模式'
                                      : '归档账号：未登录'),
                            ),
                            subtitle: Text(
                              session.hasSavedMainPassword
                                  ? '已本机加密保存密码（支持过期自动重登）'
                                  : '账号密码 / OAuth 2.0 PKCE / Device Code',
                            ),
                            trailing: TextButton(
                              onPressed: () async {
                                if (session.isAuthenticated) {
                                  clearFailedImageUrlCache();
                                  await ref
                                      .read(authSessionProvider.notifier)
                                      .signOutFuckuestc();
                                  if (context.mounted) context.go('/login');
                                } else {
                                  await context.push('/login');
                                }
                              },
                              child:
                                  Text(session.isAuthenticated ? '退出' : '登录'),
                            ),
                          ),
                          if (session.hasSavedMainPassword) ...<Widget>[
                            Divider(color: palette.divider, height: 1),
                            ListTile(
                              key: const Key('settings_clear_main_pw_tile'),
                              leading: Icon(
                                Icons.key_off_outlined,
                                color: palette.inkSecondary,
                              ),
                              title: const Text('清除本机已保存主账号密码'),
                              subtitle: const Text(
                                '清除后仅保留当前登录态，令牌过期时需手动重登',
                              ),
                              trailing: TextButton(
                                onPressed: () async {
                                  await ref
                                      .read(authSessionProvider.notifier)
                                      .clearSavedMainPassword();
                                  if (!context.mounted) return;
                                  ref.read(xToastProvider.notifier).show(
                                        '已清除本机保存的主账号密码',
                                        kind: XToastKind.success,
                                      );
                                },
                                child: const Text('清除'),
                              ),
                            ),
                          ],
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            leading: Icon(
                              Icons.cable_rounded,
                              color: session.hepanSession != null ||
                                      session.bbsBinding
                                              ?.savedPasswordEnabled ==
                                          true
                                  ? palette.statusConnected
                                  : (session.hasServerHepanFallback
                                      ? palette.accent
                                      : palette.inkSecondary),
                            ),
                            title: Text(
                              session.hasMultipleHepanAccounts
                                  ? '清水河畔账号（共 ${session.totalDistinctHepanAccounts} 个 · 当前 @${session.boundBbsUsername.isNotEmpty ? session.boundBbsUsername : (session.hepanSession?.bbsUsername ?? '')}）'
                                  : (session.bbsBinding != null
                                      ? '云端河畔绑定：@${session.bbsBinding!.bbsUsername}'
                                      : (session.hepanSession != null
                                          ? '清水河畔直连：@${session.hepanSession!.bbsUsername}'
                                          : '清水河畔：未绑定 / 未直连')),
                            ),
                            subtitle: Text(
                              session.bbsBinding?.savedPasswordEnabled == true
                                  ? '服务端已保存河畔密码，可直接点赞/回复，免每台设备重登'
                                  : (session.hepanSession != null
                                      ? '本机 IP 直发赞 / 踩 / 回复'
                                      : '前往管理云端河畔绑定或本机直连会话（支持多账号切换）'),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                if (session.hasMultipleHepanAccounts)
                                  TextButton(
                                    onPressed: () =>
                                        showHepanAccountSwitcherSheet(context),
                                    child: const Text('切换'),
                                  ),
                                TextButton(
                                  onPressed: () =>
                                      context.push('/hepan-connect'),
                                  child: const Text('管理'),
                                ),
                              ],
                            ),
                          ),
                          Divider(color: palette.divider, height: 1),
                          SwitchListTile.adaptive(
                            key: const Key('x_client_thread_report_switch'),
                            secondary: Icon(
                              Icons.cloud_upload_outlined,
                              color: readingPrefs.enableClientThreadReport &&
                                      (session.bootstrap?.clientReportEnabled ??
                                          true) &&
                                      (session.bootstrap?.isTrustedReporter ??
                                          false)
                                  ? palette.accent
                                  : palette.inkSecondary,
                            ),
                            title: const Text('自动上报直连帖子数据'),
                            subtitle: Text(
                              _clientReportSubtitle(
                                localEnabled:
                                    readingPrefs.enableClientThreadReport,
                                serverEnabled:
                                    session.bootstrap?.clientReportEnabled ??
                                        true,
                                isTrusted:
                                    session.bootstrap?.isTrustedReporter ??
                                        false,
                                isAuthenticated: session.isAuthenticated &&
                                    !session.isDemoMode,
                              ),
                            ),
                            value: readingPrefs.enableClientThreadReport,
                            onChanged: (value) async {
                              await ref
                                  .read(readingPreferencesProvider.notifier)
                                  .setEnableClientThreadReport(value);
                              if (!context.mounted) return;
                              ref.read(xToastProvider.notifier).show(
                                    value
                                        ? '已开启直连帖子数据自动上报'
                                        : '已关闭直连帖子数据自动上报',
                                  );
                            },
                          ),
                          Divider(color: palette.divider, height: 1),
                          Consumer(
                            builder: (context, innerRef, _) {
                              final popupOn = innerRef.watch(
                                notificationsPopupEnabledProvider,
                              );
                              return SwitchListTile.adaptive(
                                key: const Key('x_notif_popup_switch'),
                                secondary: Icon(
                                  popupOn
                                      ? Icons.notifications_active_outlined
                                      : Icons.notifications_off_outlined,
                                  color: popupOn
                                      ? const Color(0xFF1D9BF0)
                                      : palette.inkSecondary,
                                ),
                                title: const Text('新消息弹窗与桌面小点'),
                                subtitle: Text(
                                  popupOn
                                      ? '已开启 · 前台顶部横幅弹窗，后台发送系统通知并点亮桌面角标小点'
                                      : '已关闭 · 仅在应用内导航栏显示未读蓝点，不弹出提醒',
                                ),
                                value: popupOn,
                                onChanged: (value) async {
                                  final granted = await innerRef
                                      .read(
                                        notificationsPopupEnabledProvider
                                            .notifier,
                                      )
                                      .setEnabled(value);
                                  if (!context.mounted) return;
                                  innerRef.read(xToastProvider.notifier).show(
                                        !value
                                            ? '已关闭新消息弹窗提醒'
                                            : (granted
                                                ? '已开启新消息弹窗与系统通知'
                                                : '已开启应用内弹窗，请在系统设置授予通知权限以启用系统弹窗与桌面小点'),
                                        kind: (!value || granted)
                                            ? XToastKind.success
                                            : XToastKind.warning,
                                      );
                                },
                              );
                            },
                          ),
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            key: const Key('x_notif_test_btn'),
                            leading: const Icon(
                              Icons.campaign_outlined,
                              color: Color(0xFF1D9BF0),
                            ),
                            title: const Text('发送测试消息弹窗'),
                            subtitle: const Text(
                              '立即验证应用内顶部弹窗、系统通知权限与桌面消息小点',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () async {
                              final ok = await ref
                                  .read(
                                    unreadNotificationCountProvider.notifier,
                                  )
                                  .sendTestNotification();
                              if (!context.mounted) return;
                              if (!ok) {
                                ref.read(xToastProvider.notifier).show(
                                      '已展示应用内弹窗；若未见系统弹窗，请允许「清水河畔」通知权限',
                                      kind: XToastKind.warning,
                                    );
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // Tab 2: 内容与推荐
                ListView(
                  key: const PageStorageKey<String>('settings_tab_content'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                  children: <Widget>[
                    _SectionHeader(
                      title: '内容过滤与护栏',
                      subtitle: _prefsLoading
                          ? '正在从云端同步账号过滤偏好…'
                          : '多标签隐藏（7 项）与内容安全护栏（5 项），全端实时同步',
                    ),
                    const SizedBox(height: 10),
                    _buildTagAndGuardSection(palette),
                    const SizedBox(height: 24),
                    Divider(color: palette.divider, height: 1),
                    const SizedBox(height: 20),
                    const _SectionHeader(
                      title: '话题、画风与推荐算法偏好',
                      subtitle: '自定义关注/屏蔽话题、10 维内容画风与「为我推荐」排序参数',
                    ),
                    const SizedBox(height: 10),
                    _buildInterestsAndRankingSection(context, palette),
                    const SizedBox(height: 24),
                    Divider(color: palette.divider, height: 1),
                    const SizedBox(height: 20),
                    const _SectionHeader(
                      title: '版面与作者屏蔽 / 关注管理',
                      subtitle: '集中查看并一键解除已屏蔽的版面与作者',
                    ),
                    const SizedBox(height: 10),
                    Material(
                      color: palette.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: palette.divider),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Icon(
                          Icons.shield_outlined,
                          color: palette.accent,
                        ),
                        title: const Text('管理屏蔽与关注清单'),
                        subtitle: Text(
                          '已屏蔽版面 ${_forumPrefs.muted.length} · '
                          '收藏版面 ${_forumPrefs.favorites.length} · '
                          '关注作者 ${_authorPrefs.followed.length} · '
                          '屏蔽作者 ${_authorPrefs.muted.length}',
                          style: const TextStyle(
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () {
                          if (!session.isAuthenticated) {
                            ref.read(xToastProvider.notifier).show(
                                  '请先登录正式账号以管理版面与作者偏好',
                                  kind: XToastKind.warning,
                                );
                            return;
                          }
                          unawaited(
                            showForumAuthorModerationSheet(
                              context,
                              ref: ref,
                              initialForumPrefs: _forumPrefs,
                              initialAuthorPrefs: _authorPrefs,
                              forumNamesById: forumNamesById,
                              onChanged: () =>
                                  unawaited(_loadRemotePreferences()),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),

                // Tab 3: 网络与缓存
                ListView(
                  key: const PageStorageKey<String>('settings_tab_network'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                  children: <Widget>[
                    const _SectionHeader(
                      title: '缓存与离线同步',
                      subtitle: '查看真实持久化磁盘缓存占用、一键清零图片/头像缓存与冲刷离线队列（表情库已离线内置）',
                    ),
                    const SizedBox(height: 10),
                    const MediaCacheStatsCard(),
                    const SizedBox(height: 10),
                    Material(
                      color: palette.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: palette.divider),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: <Widget>[
                          ListTile(
                            leading: const Icon(Icons.sync_outlined),
                            title: const Text('待同步赞踩记账'),
                            subtitle: Text(
                              '当前队列：$_pendingSyncCount 条',
                              style: const TextStyle(
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                            trailing: TextButton(
                              onPressed: () async {
                                final summary = await ref
                                    .read(reactionSyncWorkerProvider)
                                    .drainOnce();
                                await _refreshPendingCount();
                                ref.read(xToastProvider.notifier).show(
                                      '同步完成：成功 ${summary.synced} 条，剩余 ${summary.deferred} 条',
                                    );
                              },
                              child: const Text('立即同步'),
                            ),
                          ),
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            leading:
                                const Icon(Icons.cleaning_services_outlined),
                            title: const Text('清除列表与帖子快照缓存'),
                            subtitle: const Text('仅清理离线列表缓存，不影响登录态与主题'),
                            trailing: TextButton(
                              onPressed: () async {
                                clearFailedImageUrlCache();
                                await ref
                                    .read(localStoreProvider)
                                    .clearCaches();
                                ref
                                    .read(hepanDirectClientProvider)
                                    .clearLiveCache();
                                ref.read(xToastProvider.notifier).show(
                                      '已清除本地列表缓存',
                                      kind: XToastKind.success,
                                    );
                              },
                              child: const Text('清除'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),
                    Divider(color: palette.divider, height: 1),
                    const SizedBox(height: 20),
                    const _SectionHeader(
                      title: '双通道独立代理路由',
                      subtitle: '互不干扰：可让归档服务走代理、同时让河畔直连走校园网/本机直连',
                    ),
                    const SizedBox(height: 12),
                    _ProxyEndpointCard(
                      title: 'Client 1 · 清水河畔归档与检索',
                      hostHint: config.bbsOrigin,
                      config: proxy.fuckuestc,
                      urlController: _c1ProxyUrlController,
                      onModeChanged: (mode) {
                        unawaited(
                          ref.read(dualProxyConfigProvider.notifier).update(
                                proxy.copyWith(
                                  fuckuestc:
                                      proxy.fuckuestc.copyWith(mode: mode),
                                ),
                              ),
                        );
                      },
                    ),
                    const SizedBox(height: 12),
                    _ProxyEndpointCard(
                      title: 'Client 2 · 清水河畔原生直连（默认直连）',
                      hostHint: config.hepanOrigin,
                      config: proxy.hepanDirect,
                      urlController: _c2ProxyUrlController,
                      onModeChanged: (mode) {
                        unawaited(
                          ref.read(dualProxyConfigProvider.notifier).update(
                                proxy.copyWith(
                                  hepanDirect:
                                      proxy.hepanDirect.copyWith(mode: mode),
                                ),
                              ),
                        );
                      },
                    ),
                    if (_proxyError != null) ...<Widget>[
                      const SizedBox(height: 8),
                      Text(
                        _proxyError!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.statusError,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        onPressed: () => _saveProxyConfig(proxy),
                        child: const Text('保存代理配置'),
                      ),
                    ),
                  ],
                ),

                // Tab 4: 关于与更新
                ListView(
                  key: const PageStorageKey<String>('settings_tab_about'),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                  children: <Widget>[
                    const _SectionHeader(
                      title: '版本与更新',
                      subtitle: '支持 Android / Linux / Windows 应用内下载、SHA-256 校验与更新日志',
                    ),
                    const SizedBox(height: 10),
                    Material(
                      color: palette.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: palette.divider),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: <Widget>[
                          Consumer(
                            builder: (context, innerRef, _) {
                              final updateState =
                                  innerRef.watch(appUpdateProvider);
                              return ListTile(
                                leading: Stack(
                                  clipBehavior: Clip.none,
                                  children: <Widget>[
                                    Icon(
                                      Icons.system_update_alt_rounded,
                                      color: updateState.hasUpdate
                                          ? palette.accent
                                          : palette.inkSecondary,
                                    ),
                                    if (updateState.hasUpdate)
                                      Positioned(
                                        right: -2,
                                        top: -2,
                                        child: Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: palette.accent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                title: Text(
                                  '当前版本 v${config.appVersion}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                                subtitle: Text(
                                  switch (updateState.status) {
                                    AppUpdateStatus.checking => '正在检查最新版本…',
                                    AppUpdateStatus.available ||
                                    AppUpdateStatus.downloading ||
                                    AppUpdateStatus.verifying ||
                                    AppUpdateStatus.readyToInstall ||
                                    AppUpdateStatus.installing ||
                                    AppUpdateStatus.manualActionRequired =>
                                      '发现新版本 ${updateState.result?.manifest.tag ?? ''}，点击查看更新详情',
                                    AppUpdateStatus.upToDate => '当前已是最新版本',
                                    AppUpdateStatus.error =>
                                      updateState.errorMessage ?? '检查更新失败，可重试',
                                    AppUpdateStatus.idle =>
                                      '通过 Client 1 代理检查 GitHub Release 清单',
                                  },
                                ),
                                trailing: updateState.status ==
                                        AppUpdateStatus.checking
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : TextButton(
                                        key: const Key(
                                          'settings_check_update_btn',
                                        ),
                                        onPressed: () async {
                                          if (updateState.hasUpdate &&
                                              updateState.result != null) {
                                            await showXUpdateDialog(context);
                                            return;
                                          }
                                          final hasNew = await innerRef
                                              .read(appUpdateProvider.notifier)
                                              .checkForUpdate();
                                          if (!context.mounted) return;
                                          final latest =
                                              innerRef.read(appUpdateProvider);
                                          if (hasNew && latest.result != null) {
                                            await showXUpdateDialog(context);
                                          } else if (latest.status ==
                                              AppUpdateStatus.upToDate) {
                                            innerRef
                                                .read(xToastProvider.notifier)
                                                .show(
                                                  '当前已是最新版本 v${config.appVersion}',
                                                  kind: XToastKind.success,
                                                );
                                          } else if (latest.status ==
                                                  AppUpdateStatus.error &&
                                              latest.errorMessage != null) {
                                            innerRef
                                                .read(xToastProvider.notifier)
                                                .show(
                                                  latest.errorMessage!,
                                                  kind: XToastKind.warning,
                                                );
                                          }
                                        },
                                        child: Text(
                                          updateState.hasUpdate
                                              ? '立即更新'
                                              : '检查更新',
                                        ),
                                      ),
                              );
                            },
                          ),
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            key: const Key('settings_changelog_tile'),
                            leading: const Icon(Icons.history_edu_outlined),
                            title: const Text('更新日志'),
                            subtitle: const Text('查看全站与客户端功能更新记录'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.push('/changelog'),
                          ),
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            key: const Key('settings_tools_tile'),
                            leading: const Icon(Icons.bolt_rounded),
                            title: const Text('河畔助手'),
                            subtitle: const Text('在线时长挂机与大红楼自动水水'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.push('/tools'),
                          ),
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            key: const Key('settings_uptime_tile'),
                            leading: const Icon(Icons.monitor_heart_outlined),
                            title: const Text('服务状态（Uptime）'),
                            subtitle: const Text('查看爬虫、AI 打标与核心服务实时运行状态'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => context.push('/uptime'),
                          ),
                          Divider(color: palette.divider, height: 1),
                          ListTile(
                            leading: const Icon(Icons.open_in_new_rounded),
                            title: const Text('发布记录与离线安装包'),
                            subtitle: Text(config.githubRepo),
                            trailing: TextButton(
                              onPressed: () async {
                                final uri = Uri.tryParse(
                                  config.githubReleasesPageUrl,
                                );
                                if (uri != null) {
                                  await launchUrl(
                                    uri,
                                    mode: LaunchMode.externalApplication,
                                  );
                                }
                              },
                              child: const Text('打开'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '双客户端隔离架构 · 内置离线河畔表情库 · Flutter · Android / Linux / Windows',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTagAndGuardSection(XPalette palette) {
    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  '标签过滤（勾选即隐藏）',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    unawaited(_updateTagMask(_userPrefs.defaultHideMask)),
                child: const Text('默认净流'),
              ),
              TextButton(
                onPressed: () => unawaited(_updateTagMask(0)),
                child: const Text('全部显示'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final spec in kTagFilterSpecs)
                FilterChip(
                  label: Text(spec.label),
                  selected: (_userPrefs.hideMask & spec.bit) != 0,
                  visualDensity: VisualDensity.compact,
                  onSelected: (hidden) {
                    final next = hidden
                        ? (_userPrefs.hideMask | spec.bit)
                        : (_userPrefs.hideMask & ~spec.bit);
                    unawaited(_updateTagMask(next));
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Text(
                '内容护栏（5 项）',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                ),
              ),
              const Spacer(),
              if (_userPrefs.styleGuardMask != 0)
                TextButton(
                  onPressed: () => unawaited(_updateGuardMask(0)),
                  child: const Text('关闭全部'),
                ),
            ],
          ),
          for (final guard in kStyleGuardSpecs)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                guard.label,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                guard.description,
                style: TextStyle(fontSize: 12, color: palette.inkSecondary),
              ),
              value: (_userPrefs.styleGuardMask & guard.bit) != 0,
              onChanged: (enabled) {
                final next = enabled
                    ? (_userPrefs.styleGuardMask | guard.bit)
                    : (_userPrefs.styleGuardMask & ~guard.bit);
                unawaited(_updateGuardMask(next));
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInterestsAndRankingSection(
    BuildContext context,
    XPalette palette,
  ) {
    final profile = _userPrefs.implicitProfile;
    final betaWeight = _userPrefs.rankingDouble('beta_weight', 0.5);
    final styleWeight = _userPrefs.rankingDouble('style_weight', 1.0);
    final exploreRatio = _userPrefs.rankingDouble('explore_ratio', 0.15);
    final qualityBoost = _userPrefs.rankingDouble('quality_boost_weight', 0.0);
    final enableImplicit = _userPrefs.rankingBool(
      'enable_implicit_learning',
    );
    final hideRead = _userPrefs.rankingBool(
      'hide_read_in_recommended',
    );
    final skipDemotion = _userPrefs.rankingBool(
      'enable_skip_demotion',
    );
    final autoExpand = _userPrefs.rankingBool(
      'auto_expand_exhausted',
    );

    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Topic & Style quick launchers
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    if (!ref.read(authSessionProvider).isAuthenticated) {
                      ref.read(xToastProvider.notifier).show(
                            '请先登录正式账号以设置话题偏好',
                            kind: XToastKind.warning,
                          );
                      return;
                    }
                    unawaited(
                      showTopicsPreferencesSheet(
                        context,
                        initialTopics: _userPrefs.topics,
                        onUpdate: (topic, state) async {
                          try {
                            final updated = await ref
                                .read(fuckUestcClientProvider)
                                .updateTopicPreference(
                                  topic: topic,
                                  state: state,
                                );
                            if (mounted) {
                              setState(
                                () => _userPrefs =
                                    _userPrefs.copyWith(topics: updated),
                              );
                            }
                            return updated;
                          } catch (_) {
                            ref.read(xToastProvider.notifier).show(
                                  '保存话题偏好失败',
                                  kind: XToastKind.error,
                                );
                            return null;
                          }
                        },
                      ),
                    );
                  },
                  icon: const Icon(Icons.tag_rounded, size: 16),
                  label: Text('话题偏好 (${_userPrefs.topics.length})'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    if (!ref.read(authSessionProvider).isAuthenticated) {
                      ref.read(xToastProvider.notifier).show(
                            '请先登录正式账号以设置画风偏好',
                            kind: XToastKind.warning,
                          );
                      return;
                    }
                    unawaited(
                      showStylesPreferencesSheet(
                        context,
                        initialStyles: _userPrefs.styles,
                        onUpdate: (style, state) async {
                          try {
                            final updated = await ref
                                .read(fuckUestcClientProvider)
                                .updateStylePreference(
                                  style: style,
                                  state: state,
                                );
                            if (mounted) {
                              setState(
                                () => _userPrefs =
                                    _userPrefs.copyWith(styles: updated),
                              );
                            }
                            return updated;
                          } catch (_) {
                            ref.read(xToastProvider.notifier).show(
                                  '保存画风偏好失败',
                                  kind: XToastKind.error,
                                );
                            return null;
                          }
                        },
                      ),
                    );
                  },
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text('10 维画风 (${_userPrefs.styles.length})'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),

          // Feed basics
          Text(
            '信息流基础开关',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('推荐与精选默认隐藏已读'),
            value: hideRead,
            onChanged: _prefsBusy
                ? null
                : (v) => unawaited(
                      _applyRankingUpdate(
                        overrides: <String, dynamic>{
                          'hide_read_in_recommended': v,
                        },
                        scope: 'feed',
                      ),
                    ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('视口划过自动降权'),
            value: skipDemotion,
            onChanged: _prefsBusy
                ? null
                : (v) => unawaited(
                      _applyRankingUpdate(
                        overrides: <String, dynamic>{
                          'enable_skip_demotion': v,
                        },
                        scope: 'feed',
                      ),
                    ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('刷完近期未读后自动扩窗'),
            value: autoExpand,
            onChanged: _prefsBusy
                ? null
                : (v) => unawaited(
                      _applyRankingUpdate(
                        overrides: <String, dynamic>{
                          'auto_expand_exhausted': v,
                        },
                        scope: 'feed',
                      ),
                    ),
          ),

          const SizedBox(height: 8),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),

          // Ranking Presets
          Text(
            '推荐算法模式预设',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final preset in _userPrefs.rankingPresets)
                ActionChip(
                  label: Text(preset.label),
                  tooltip: preset.summary,
                  onPressed: _prefsBusy
                      ? null
                      : () => unawaited(
                            _applyRankingUpdate(
                              preset: preset.slug,
                              toastMessage: '已切换推荐模式：${preset.label}',
                            ),
                          ),
                ),
            ],
          ),

          // Expandable Core Knobs
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(
              () => _showCoreRankingKnobs = !_showCoreRankingKnobs,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: <Widget>[
                  Text(
                    '核心排序参数调优',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _showCoreRankingKnobs
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: palette.accent,
                  ),
                ],
              ),
            ),
          ),
          if (_showCoreRankingKnobs) ...<Widget>[
            _RankingSliderRow(
              label: '话题兴趣权重',
              value: betaWeight,
              min: 0.0,
              max: 2.0,
              divisions: 20,
              valueLabel: betaWeight.toStringAsFixed(1),
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'beta_weight': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            _RankingSliderRow(
              label: '内容调性权重',
              value: styleWeight,
              min: 0.0,
              max: 2.5,
              divisions: 25,
              valueLabel: styleWeight.toStringAsFixed(1),
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'style_weight': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            _RankingSliderRow(
              label: '破茧探索比例',
              value: exploreRatio,
              min: 0.0,
              max: 0.50,
              divisions: 10,
              valueLabel: '${(exploreRatio * 100).round()}%',
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'explore_ratio': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            _RankingSliderRow(
              label: '干货质量偏好',
              value: qualityBoost,
              min: -0.5,
              max: 1.0,
              divisions: 15,
              valueLabel: qualityBoost.toStringAsFixed(1),
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'quality_boost_weight': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('根据阅读历史自动学习'),
              value: enableImplicit,
              onChanged: _prefsBusy
                  ? null
                  : (v) => unawaited(
                        _applyRankingUpdate(
                          overrides: <String, dynamic>{
                            'enable_implicit_learning': v,
                          },
                          scope: 'ranking',
                        ),
                      ),
            ),
          ],

          // Implicit Interest Profile Summary
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '当前隐式兴趣画像概要',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  profile.enabled
                      ? '累计有效兴趣权重：${profile.totalClicks.toStringAsFixed(1)}'
                      : '已关闭自动隐式学习（仅使用显式偏好）',
                  style: TextStyle(
                    fontSize: 12,
                    color: palette.inkSecondary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
                if (profile.topTopics.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final e in profile.topTopics.entries.take(5))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${topicLabelForKey(e.key)} ${e.value.toStringAsFixed(2)}×',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (profile.topStyles.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final e in profile.topStyles.entries.take(4))
                        Text(
                          '${styleLabelForSlug(e.key)} ${e.value >= 0 ? '+' : ''}${e.value.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              OutlinedButton(
                onPressed: _prefsBusy
                    ? null
                    : () => unawaited(
                          _applyRankingUpdate(
                            resetImplicitOnly: true,
                            toastMessage: '已重置隐式阅读画像',
                          ),
                        ),
                child: const Text('重置隐式画像'),
              ),
              OutlinedButton(
                onPressed: _prefsBusy
                    ? null
                    : () => unawaited(
                          _applyRankingUpdate(
                            reset: true,
                            scope: 'ranking',
                            toastMessage: '已恢复默认推荐参数',
                          ),
                        ),
                child: const Text('恢复默认参数'),
              ),
            ],
          ),
          ],
        ),
      ),
    );
  }
}

class _RankingSliderRow extends StatefulWidget {
  const _RankingSliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.valueLabel,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String valueLabel;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_RankingSliderRow> createState() => _RankingSliderRowState();
}

class _RankingSliderRowState extends State<_RankingSliderRow> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final shown = (_dragging ?? widget.value).clamp(widget.min, widget.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              widget.label,
              style: TextStyle(fontSize: 13, color: palette.inkPrimary),
            ),
            const Spacer(),
            Text(
              _dragging != null ? shown.toStringAsFixed(2) : widget.valueLabel,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: palette.accent,
                fontFeatures: XTheme.tabularFigures,
              ),
            ),
          ],
        ),
        Slider(
          value: shown,
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          onChanged: (v) => setState(() => _dragging = v),
          onChangeEnd: (v) {
            setState(() => _dragging = null);
            widget.onChangeEnd(v);
          },
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: palette.inkPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(fontSize: 12.5, color: palette.inkSecondary),
        ),
      ],
    );
  }
}

class _ProxyEndpointCard extends StatelessWidget {
  const _ProxyEndpointCard({
    required this.title,
    required this.hostHint,
    required this.config,
    required this.urlController,
    required this.onModeChanged,
  });

  final String title;
  final String hostHint;
  final ProxyEndpointConfig config;
  final TextEditingController urlController;
  final ValueChanged<ProxyMode> onModeChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            hostHint,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: palette.inkSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final mode in ProxyMode.values)
                ChoiceChip(
                  label: Text(mode.label),
                  selected: config.mode == mode,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onModeChanged(mode),
                ),
            ],
          ),
          if (config.mode == ProxyMode.custom) ...<Widget>[
            const SizedBox(height: 10),
            TextField(
              controller: urlController,
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:7890 或 socks5://127.0.0.1:1080',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
