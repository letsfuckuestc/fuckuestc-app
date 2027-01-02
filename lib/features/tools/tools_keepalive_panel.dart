part of 'hepan_tools_screen.dart';

class _KeepaliveTabPanel extends StatelessWidget {
  const _KeepaliveTabPanel({
    required this.hasDirectSession,
    required this.hasMultipleAccounts,
    required this.selectedUsername,
    required this.localState,
    required this.cloudStatus,
    required this.cloudBusy,
    required this.onOpenConnect,
    required this.onToggleLocal,
    required this.onPingLocal,
    required this.onToggleCloud,
    required this.onPingCloud,
  });

  final bool hasDirectSession;
  final bool hasMultipleAccounts;
  final String selectedUsername;
  final LocalKeepaliveState localState;
  final CloudKeepaliveStatus? cloudStatus;
  final bool cloudBusy;
  final VoidCallback onOpenConnect;
  final ValueChanged<bool> onToggleLocal;
  final VoidCallback onPingLocal;
  final ValueChanged<bool> onToggleCloud;
  final VoidCallback onPingCloud;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final hours = localState.onlineHours ?? cloudStatus?.lastOnlineHours;

    return ListView(
      padding: EdgeInsets.zero,
      children: <Widget>[
        // Minimal 3-column tabular metric bar
        _MetricStrip(
          items: <(String, String)>[
            ('在线小时', hours != null ? '$hours 小时' : '待同步'),
            ('本机保活', '${localState.estimatedMinutes} 分钟'),
            (
              '云端保活',
              cloudStatus != null ? '${cloudStatus!.estimatedMinutes} 分钟' : '—',
            ),
          ],
        ),

        // Mode 1: Device-Local Keep-Alive (clean hairline row)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '本机直连挂时长',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: palette.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hasDirectSession
                              ? '${hasMultipleAccounts && selectedUsername.isNotEmpty ? '@$selectedUsername · ' : ''}全员免费 · 本机 IPv4 保活 · 成功 ${localState.pingSuccessCount} 次'
                              : '需先连接${hasMultipleAccounts && selectedUsername.isNotEmpty ? ' @$selectedUsername 的' : ''}本机河畔直连后开启',
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    value: localState.enabled,
                    activeTrackColor: _kXBlue,
                    onChanged: hasDirectSession ? onToggleLocal : null,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: hasDirectSession
                    ? OutlinedButton(
                        onPressed: localState.pinging ? null : onPingLocal,
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                          side: BorderSide(color: palette.divider),
                          foregroundColor: palette.inkPrimary,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: Text(
                          localState.pinging ? '同步中…' : '立即检测并同步时长',
                        ),
                      )
                    : TextButton(
                        onPressed: onOpenConnect,
                        style: TextButton.styleFrom(
                          foregroundColor: _kXBlue,
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('前往连接河畔直连 ›'),
                      ),
              ),
              if (localState.lastError.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  localState.lastError,
                  style: const TextStyle(fontSize: 12.5, color: _kXRed),
                ),
              ],
            ],
          ),
        ),

        Divider(color: palette.divider, height: 1),

        // Mode 2: Server 24x7 Cloud Keep-Alive (Whitelist)
        if (cloudStatus != null) ...<Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '云端 24×7 托管挂时长',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            cloudStatus!.whitelisted
                                ? '关掉客户端也在服务端错峰保活 · 成功 ${cloudStatus!.pingSuccessCount} 次'
                                : '仅向白名单账号开放，可优先使用上方本机直连挂时长',
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.inkSecondary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (cloudStatus!.whitelisted && cloudStatus!.featureEnabled)
                      Switch.adaptive(
                        value: cloudStatus!.enabled,
                        activeTrackColor: _kXBlue,
                        onChanged: (!cloudBusy &&
                                (cloudStatus!.hasUsableSession ||
                                    cloudStatus!.enabled))
                            ? onToggleCloud
                            : null,
                      )
                    else
                      Text(
                        '仅白名单',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.inkTertiary,
                        ),
                      ),
                  ],
                ),
                if (cloudStatus!.whitelisted &&
                    cloudStatus!.featureEnabled) ...<Widget>[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: (!cloudBusy && cloudStatus!.hasUsableSession)
                          ? onPingCloud
                          : null,
                      style: OutlinedButton.styleFrom(
                        shape: const StadiumBorder(),
                        side: BorderSide(color: palette.divider),
                        foregroundColor: palette.inkPrimary,
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(cloudBusy ? '同步中…' : '云端立即同步'),
                    ),
                  ),
                ],
                if (cloudStatus!.lastError.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    cloudStatus!.lastError,
                    style: const TextStyle(fontSize: 12.5, color: _kXRed),
                  ),
                ],
              ],
            ),
          ),
          Divider(color: palette.divider, height: 1),
        ],

        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Text(
            '本机保活已强制纯 IPv4 复用 /forum.php 会话（约 2 分钟周期，规避 IPv6 频繁重置 sid），云端保活由服务端固定 IPv4 独立错峰运行；每小时自动触发原站小时数结算，点「立即检测并同步时长」可立即刷新小时数。'
            '${hasMultipleAccounts ? '\n多账号模式下，上方切换仅用于分别查看/配置各账号，不会暂停其他账号的挂时长。' : ''}',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: palette.inkTertiary,
            ),
          ),
        ),
      ],
    );
  }
}

class _MetricStrip extends StatelessWidget {
  const _MetricStrip({required this.items});
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surfaceElevated.withValues(alpha: 0.55),
        border: Border(
          top: BorderSide(color: palette.divider),
          bottom: BorderSide(color: palette.divider),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: Container(
                decoration: i > 0
                    ? BoxDecoration(
                        border: Border(
                          left: BorderSide(color: palette.divider),
                        ),
                      )
                    : null,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      items[i].$1,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: palette.inkTertiary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      items[i].$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                        fontFeatures: XTheme.tabularFigures,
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

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.title,
    this.hint,
    required this.trailing,
  });

  final String title;
  final String? hint;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkPrimary,
                  ),
                ),
                if (hint != null && hint!.isNotEmpty)
                  Text(
                    hint!,
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.inkTertiary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          trailing,
        ],
      ),
    );
  }
}
