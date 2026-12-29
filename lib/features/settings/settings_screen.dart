import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/x_display_dialog.dart';
import '../../shared/widgets/x_toast.dart';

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

                // Section 5: About
                Text(
                  'FuckUESTC 原生跨平台客户端 v${config.appVersion}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '双客户端隔离架构 · Flutter 3.27+ · Android / Linux / Windows',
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
