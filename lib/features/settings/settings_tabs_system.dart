part of 'settings_screen.dart';

mixin _SettingsTabsSystemMixin on _SettingsScreenStateBase {
  Widget _buildNetworkTab(
    XPalette palette,
    AppConfig config,
    DualProxyConfig proxy,
  ) {
    return ListView(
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
    );
  }

  Widget _buildAboutTab(XPalette palette, AppConfig config) {
    return ListView(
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
    );
  }
}
