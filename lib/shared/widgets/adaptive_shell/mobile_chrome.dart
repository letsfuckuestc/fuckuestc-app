import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import '../../state/app_state.dart';
import '../../state/notifications_keepalive_providers.dart';
import '../../utils/time_format.dart';
import '../x_account_switcher_sheet.dart';
import '../x_avatar.dart';
import '../x_display_dialog.dart';
import 'shell_nav_config.dart';

class MobileBottomTabBar extends StatelessWidget {
  const MobileBottomTabBar({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.onQuickJump,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onQuickJump;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 50,
          child: Row(
            children: <Widget>[
              for (final dest in kMobileBottomShellDestinations)
                Expanded(
                  child: dest.branchIndex == -1
                      ? Semantics(
                          button: true,
                          label: '直达帖子 / 快捷搜索',
                          child: Tooltip(
                            message: '直达帖子 / 快捷搜索',
                            child: InkWell(
                              key: const Key('mobile_quick_jump_nav_btn'),
                              onTap: onQuickJump,
                              child: Center(
                                child: Container(
                                  width: 38,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    color: palette.accentSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    dest.icon,
                                    size: 21,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : Semantics(
                          button: true,
                          selected: selectedIndex == dest.branchIndex,
                          label: dest.label,
                          child: Tooltip(
                            message: dest.label,
                            child: InkWell(
                              key: Key('mobile_nav_${dest.branchIndex}'),
                              onTap: () => onSelect(dest.branchIndex),
                              child: Center(
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: <Widget>[
                                    Icon(
                                      selectedIndex == dest.branchIndex
                                          ? dest.activeIcon
                                          : dest.icon,
                                      size: 25,
                                      color: selectedIndex == dest.branchIndex
                                          ? palette.inkPrimary
                                          : palette.inkSecondary,
                                    ),
                                    if (dest.branchIndex == 6)
                                      Positioned(
                                        right: -6,
                                        top: -4,
                                        child: Consumer(
                                          builder: (context, innerRef, _) {
                                            final cnt = innerRef.watch(
                                              unreadNotificationCountProvider,
                                            );
                                            final otherCnt = innerRef.watch(
                                              otherBindingsUnreadCountProvider,
                                            );
                                            if (cnt <= 0 && otherCnt <= 0) {
                                              return const SizedBox.shrink();
                                            }
                                            if (cnt > 0) {
                                              return Container(
                                                key: const Key(
                                                  'mobile_notif_blue_dot',
                                                ),
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 16,
                                                  minHeight: 16,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: kXNotificationBlue,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    999,
                                                  ),
                                                  border: Border.all(
                                                    color: palette.surface,
                                                    width: 1.5,
                                                  ),
                                                ),
                                                alignment: Alignment.center,
                                                child: Text(
                                                  cnt > 99 ? '99+' : '$cnt',
                                                  style: const TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: Colors.white,
                                                    height: 1.0,
                                                    fontFeatures:
                                                        XTheme.tabularFigures,
                                                  ),
                                                ),
                                              );
                                            }
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                top: 3,
                                                right: 3,
                                              ),
                                              child: Container(
                                                key: const Key(
                                                  'mobile_notif_blue_dot',
                                                ),
                                                width: 9,
                                                height: 9,
                                                decoration: BoxDecoration(
                                                  color: kXNotificationBlue,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(
                                                    color: palette.surface,
                                                    width: 1.5,
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MobileXDrawer extends ConsumerWidget {
  const MobileXDrawer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final boot = session.bootstrap;
    final dotColor = hepanDotColor(palette, session);

    return Drawer(
      width: 296,
      backgroundColor: palette.surface,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      XAvatar(
                        name: boot?.user.username ?? '访客',
                        authorId: session.boundBbsUid,
                        avatarUrl: boot?.user.avatarUrl,
                        size: 46,
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: '外观显示',
                        onPressed: () {
                          Navigator.of(context).pop();
                          showXDisplayDialog(context);
                        },
                        icon: Icon(
                          Icons.dark_mode_outlined,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    boot?.user.username ??
                        (session.isDemoMode ? '演示访客' : '未登录'),
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          hepanStatusLabel(session),
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.inkSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (session.hasMultipleHepanAccounts)
                        TextButton(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () {
                            final navCtx = Navigator.of(context).context;
                            Navigator.of(context).pop();
                            showHepanAccountSwitcherSheet(navCtx);
                          },
                          child: const Text('切号'),
                        ),
                    ],
                  ),
                  if (boot != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      children: <Widget>[
                        _DrawerStat(
                          value: boot.followingCount,
                          label: '关注',
                        ),
                        _DrawerStat(
                          value: boot.bookmarkCount,
                          label: '收藏',
                        ),
                        _DrawerStat(
                          value: boot.likedCount,
                          label: '赞过',
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Divider(color: palette.divider, height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                children: <Widget>[
                  ListTile(
                    leading: Icon(
                      Icons.person_outline_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('个人主页'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/profile');
                    },
                  ),
                  Consumer(
                    builder: (context, innerRef, _) {
                      final unread =
                          innerRef.watch(unreadNotificationCountProvider);
                      return ListTile(
                        leading: Icon(
                          Icons.notifications_none_rounded,
                          color: palette.inkPrimary,
                        ),
                        title: const Text('消息通知'),
                        trailing: unread > 0
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: kXNotificationBlue,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  unread > 99 ? '99+' : '$unread',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              )
                            : null,
                        onTap: () {
                          Navigator.of(context).pop();
                          context.go('/notifications');
                        },
                      );
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.bookmark_border_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('我的收藏'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/bookmarks');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.grid_view_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('版面目录'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/forums');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.cable_rounded,
                      color: dotColor,
                    ),
                    title: const Text('河畔直连管理'),
                    subtitle: Text(
                      hepanStatusLabel(session),
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/hepan-connect');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.history_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('阅读历史'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/bookmarks?tab=history');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.palette_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('外观显示（三态主题）'),
                    onTap: () {
                      Navigator.of(context).pop();
                      showXDisplayDialog(context);
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.bolt_rounded,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('河畔助手'),
                    subtitle: Text(
                      '在线时长挂机与大红楼自动水水',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/tools');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.monitor_heart_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('服务状态'),
                    subtitle: Text(
                      '爬虫、AI 打标与核心服务实时状态',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.push('/uptime');
                    },
                  ),
                  ListTile(
                    leading: Icon(
                      Icons.settings_outlined,
                      color: palette.inkPrimary,
                    ),
                    title: const Text('设置与双通道代理'),
                    onTap: () {
                      Navigator.of(context).pop();
                      context.go('/settings');
                    },
                  ),
                ],
              ),
            ),
            Divider(color: palette.divider, height: 1),
            Padding(
              padding: const EdgeInsets.all(14),
              child: session.isAuthenticated
                  ? OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.of(context).pop();
                        await ref
                            .read(authSessionProvider.notifier)
                            .signOutFuckuestc();
                        if (context.mounted) context.go('/login');
                      },
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: const Text('退出账号'),
                    )
                  : FilledButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        context.push('/login');
                      },
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text('登录清水河畔'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerStat extends StatelessWidget {
  const _DrawerStat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontSize: 13.5,
          color: palette.inkSecondary,
          fontFeatures: XTheme.tabularFigures,
        ),
        children: <InlineSpan>[
          TextSpan(
            text: formatCompactCount(value).isEmpty
                ? '0'
                : formatCompactCount(value),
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
