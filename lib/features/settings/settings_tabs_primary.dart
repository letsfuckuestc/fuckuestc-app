part of 'settings_screen.dart';

mixin _SettingsTabsPrimaryMixin
    on _SettingsScreenStateBase, _SettingsPreferencesSectionsMixin {
  Widget _buildAppearanceTab(XPalette palette) {
    return ListView(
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
    );
  }

  Widget _buildAccountTab(
    XPalette palette,
    AuthSessionState session,
    ReadingPreferences readingPrefs,
  ) {
    return ListView(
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
                      if (mounted) context.go('/login');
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
    );
  }

  Widget _buildContentTab(
    XPalette palette,
    AuthSessionState session,
    Map<int, String> forumNamesById,
  ) {
    return ListView(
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
    );
  }
}
