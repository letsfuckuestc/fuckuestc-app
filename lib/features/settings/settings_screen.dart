import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/x_display_dialog.dart';
import '../../shared/widgets/x_toast.dart';
import '../../shared/widgets/x_update_dialog.dart';

/// Settings screen featuring:
/// 1. X Display section (Light `#FFFFFF` / Dim `#15202B` / Lights Out `#000000`
///    + 6 X accent colors live preview!)
/// 2. Dual-account & Hepan direct status shortcuts
/// 3. Split Proxy Router (independent Client 1 FuckUESTC vs Client 2 Direct Hepan)
/// 4. Offline reaction sync queue status & cache clearing
/// 5. About section
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final TextEditingController _c1ProxyUrlController = TextEditingController();
  final TextEditingController _c2ProxyUrlController = TextEditingController();
  bool _syncedControllers = false;
  int _pendingSyncCount = 0;
  String? _proxyError;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshPendingCount());
  }

  @override
  void dispose() {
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
    final proxy = ref.watch(dualProxyConfigProvider);
    final updateState = ref.watch(appUpdateProvider);

    if (!_syncedControllers) {
      _c1ProxyUrlController.text = proxy.fuckuestc.customUrl;
      _c2ProxyUrlController.text = proxy.hepanDirect.customUrl;
      _syncedControllers = true;
    }

    return Scaffold(
      backgroundColor: palette.surface,
      body: CustomScrollView(
        slivers: <Widget>[
          const SliverAppBar(
            pinned: true,
            title: Text('设置'),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
            sliver: SliverList.list(
              children: <Widget>[
                // Section 1: X Display (Light / Dim / Lights Out + 6 Accents)
                const _SectionHeader(
                  title: '外观显示（X Display）',
                  subtitle: '纯白 Light · 暗蓝 Dim (#15202B) · 纯黑 Lights Out (#000000)',
                ),
                const SizedBox(height: 10),
                const XDisplayPicker(),

                const SizedBox(height: 24),
                Divider(color: palette.divider, height: 1),
                const SizedBox(height: 20),

                // Section 2: Accounts & Hepan Direct
                const _SectionHeader(
                  title: '账号与河畔直连',
                  subtitle: 'FuckUESTC 归档会话与清水河畔本机直连会话相互隔离',
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.divider),
                  ),
                  child: Column(
                    children: <Widget>[
                      ListTile(
                        leading: Icon(
                          Icons.verified_user_outlined,
                          color: palette.accent,
                        ),
                        title: Text(
                          session.isAuthenticated
                              ? 'FuckUESTC：@${session.bootstrap?.user.username ?? '已登录'}'
                              : (session.isDemoMode
                                  ? 'FuckUESTC：离线演示模式'
                                  : 'FuckUESTC：未登录'),
                        ),
                        subtitle: const Text('OAuth 2.0 PKCE / Device Code'),
                        trailing: TextButton(
                          onPressed: () async {
                            if (session.isAuthenticated) {
                              await ref
                                  .read(authSessionProvider.notifier)
                                  .signOutFuckuestc();
                              if (context.mounted) context.go('/login');
                            } else {
                              await context.push('/login');
                            }
                          },
                          child: Text(session.isAuthenticated ? '退出' : '登录'),
                        ),
                      ),
                      Divider(color: palette.divider, height: 1),
                      ListTile(
                        leading: Icon(
                          Icons.cable_rounded,
                          color: session.hepanSession != null
                              ? palette.statusConnected
                              : palette.inkSecondary,
                        ),
                        title: Text(
                          session.hepanSession != null
                              ? '清水河畔直连：@${session.hepanSession!.bbsUsername}'
                              : '清水河畔直连：未连接',
                        ),
                        subtitle: const Text('本机 IP 直发赞 / 踩 / 回复'),
                        trailing: TextButton(
                          onPressed: () => context.push('/hepan-connect'),
                          child: const Text('管理'),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                Divider(color: palette.divider, height: 1),
                const SizedBox(height: 20),

                // Section 3: Split Proxy Router (FuckUESTC vs Direct Hepan)
                const _SectionHeader(
                  title: '双通道独立代理路由',
                  subtitle: '互不干扰：可让 FuckUESTC 走代理、同时让河畔直连走校园网/本机直连',
                ),
                const SizedBox(height: 12),
                _ProxyEndpointCard(
                  title: 'Client 1 · FuckUESTC 归档与检索',
                  hostHint: config.bbsOrigin,
                  config: proxy.fuckuestc,
                  urlController: _c1ProxyUrlController,
                  onModeChanged: (mode) {
                    unawaited(
                      ref.read(dualProxyConfigProvider.notifier).update(
                            proxy.copyWith(
                              fuckuestc: proxy.fuckuestc.copyWith(mode: mode),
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
                    style: TextStyle(fontSize: 12.5, color: palette.statusError),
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

                const SizedBox(height: 24),
                Divider(color: palette.divider, height: 1),
                const SizedBox(height: 20),

                // Section 4: Cache & Offline Sync Queue
                const _SectionHeader(
                  title: '缓存与离线同步',
                  subtitle: '清理本地时间线/帖子缓存或手动冲刷离线赞踩记账队列',
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.divider),
                  ),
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
                        leading: const Icon(Icons.cleaning_services_outlined),
                        title: const Text('清除本地缓存'),
                        subtitle: const Text('不会清除登录态与主题偏好'),
                        trailing: TextButton(
                          onPressed: () async {
                            await ref.read(localStoreProvider).clearCaches();
                            ref.read(hepanDirectClientProvider).clearLiveCache();
                            ref.read(xToastProvider.notifier).show(
                                  '已清除本地缓存',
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
                const SizedBox(height: 16),

                // Section 5: About & In-App Auto Update
                const _SectionHeader(
                  title: '版本与更新',
                  subtitle: '支持 Android / Linux / Windows 应用内下载、SHA-256 校验与安装升级',
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: palette.divider),
                  ),
                  child: Column(
                    children: <Widget>[
                      ListTile(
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
                        trailing: updateState.status == AppUpdateStatus.checking
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : TextButton(
                                key: const Key('settings_check_update_btn'),
                                onPressed: () async {
                                  if (updateState.hasUpdate &&
                                      updateState.result != null) {
                                    await showXUpdateDialog(context);
                                    return;
                                  }
                                  final hasNew = await ref
                                      .read(appUpdateProvider.notifier)
                                      .checkForUpdate();
                                  if (!context.mounted) return;
                                  final latest = ref.read(appUpdateProvider);
                                  if (hasNew && latest.result != null) {
                                    await showXUpdateDialog(context);
                                  } else if (latest.status ==
                                      AppUpdateStatus.upToDate) {
                                    ref.read(xToastProvider.notifier).show(
                                          '当前已是最新版本 v${config.appVersion}',
                                          kind: XToastKind.success,
                                        );
                                  } else if (latest.status ==
                                          AppUpdateStatus.error &&
                                      latest.errorMessage != null) {
                                    ref.read(xToastProvider.notifier).show(
                                          latest.errorMessage!,
                                          kind: XToastKind.warning,
                                        );
                                  }
                                },
                                child: Text(
                                  updateState.hasUpdate ? '立即更新' : '检查更新',
                                ),
                              ),
                      ),
                      Divider(color: palette.divider, height: 1),
                      ListTile(
                        leading: const Icon(Icons.open_in_new_rounded),
                        title: const Text('发布记录与离线安装包'),
                        subtitle: Text(config.githubRepo),
                        trailing: TextButton(
                          onPressed: () async {
                            final uri =
                                Uri.tryParse(config.githubReleasesPageUrl);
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
                  '双客户端隔离架构 · Flutter · Android / Linux / Windows',
                  style: TextStyle(fontSize: 12.5, color: palette.inkSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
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
