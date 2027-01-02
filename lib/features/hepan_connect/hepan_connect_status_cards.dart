part of 'hepan_connect_screen.dart';

mixin _HepanConnectStatusCardsMixin
    on _HepanConnectScreenStateBase, _HepanConnectActionsMixin {
  Widget _buildCloudStatusCard(
    BuildContext context,
    XPalette palette, {
    required BbsBindingInfo? binding,
    required List<BbsBindingInfo> bindings,
    required int? maxBindings,
  }) {
    final hasLimit = maxBindings != null && maxBindings > 0;
    final canAddMore = !hasLimit || bindings.length < maxBindings;
    final savedPw = binding?.savedPasswordEnabled ?? false;
    final hasSession = binding?.hasServerSession ?? false;
    final dotColor = binding == null
        ? palette.inkTertiary
        : (savedPw || hasSession
            ? palette.statusConnected
            : palette.statusWarning);

    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: savedPw
              ? palette.statusConnected.withValues(alpha: 0.45)
              : palette.divider,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    bindings.length > 1
                        ? (hasLimit
                            ? '云端河畔绑定（${bindings.length}/$maxBindings · 可切换多账号）'
                            : '云端河畔绑定（已绑 ${bindings.length} 个 · 可切换多账号）')
                        : (binding != null
                            ? '云端河畔绑定：@${binding.bbsUsername} · UID ${binding.bbsUid}'
                            : '云端河畔绑定：未绑定'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ),
                if (canAddMore)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: _cloudBusy
                        ? null
                        : () {
                            _didPrefillCloudUser = true;
                            _cloudUserController.clear();
                            _cloudPassController.clear();
                            _tabController.animateTo(0);
                          },
                    child: const Text('+ 添加账号'),
                  ),
                if (_cloudLoading)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (savedPw)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: palette.statusConnected.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: palette.statusConnected.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.verified_user_rounded,
                      size: 16,
                      color: palette.statusConnected,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '服务端已保存河畔密码，可直接点赞/回复，免每台设备重登',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: palette.statusConnected,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (binding != null && hasSession)
              Text(
                '服务端会话当前有效，可直接点赞/回复；若需免过期自动续期，可在下方「云端绑定河畔」重新勾选保存密码。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.inkSecondary,
                ),
              )
            else if (binding != null)
              Text(
                '已绑定河畔身份，但服务端未保存密码且会话已过期。可在下方重新绑定并选择是否保存密码，或使用本机直连。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.statusWarning,
                ),
              )
            else
              Text(
                hasLimit
                    ? '最多支持绑定 $maxBindings 个清水河畔账号并随时一键切换；各账号的挂时长与自动水水相互独立运行。'
                    : '支持绑定多个清水河畔账号并随时一键切换（不限数量）；各账号的挂时长与自动水水相互独立运行。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.inkSecondary,
                ),
              ),
            if (bindings.length > 1) ...<Widget>[
              const SizedBox(height: 10),
              for (var i = 0; i < bindings.length; i++) ...<Widget>[
                Divider(color: palette.divider, height: 1),
                _buildCloudBindingRow(palette, bindings[i]),
              ],
            ] else if (binding != null) ...<Widget>[
              const SizedBox(height: 10),
              Divider(color: palette.divider, height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  '公开展示绑定身份',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  binding.showBbsAccount
                      ? '其他登录用户可在个人资料中看到你的河畔绑定标识'
                      : '已对其他用户隐藏河畔绑定标识',
                  style: TextStyle(fontSize: 12, color: palette.inkSecondary),
                ),
                value: binding.showBbsAccount,
                onChanged: _cloudBusy
                    ? null
                    : (v) => _toggleCloudVisibility(binding, v),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (binding.savedPasswordEnabled)
                    OutlinedButton.icon(
                      onPressed: _cloudBusy
                          ? null
                          : () => _clearCloudSavedPassword(binding),
                      icon: const Icon(Icons.key_off_outlined, size: 16),
                      label: const Text('清除已保存密码'),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.statusError,
                      side: BorderSide(
                        color: palette.statusError.withValues(alpha: 0.45),
                      ),
                    ),
                    onPressed:
                        _cloudBusy ? null : () => _unbindCloudAccount(binding),
                    icon: const Icon(Icons.link_off_rounded, size: 16),
                    label: const Text('解绑河畔账号'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCloudBindingRow(XPalette palette, BbsBindingInfo item) {
    final rowDot = item.savedPasswordEnabled || item.hasServerSession
        ? palette.statusConnected
        : palette.statusWarning;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: rowDot,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '@${item.bbsUsername} · UID ${item.bbsUid}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight:
                        item.isPrimary ? FontWeight.w800 : FontWeight.w600,
                    color: palette.inkPrimary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
              if (item.isPrimary)
                Text(
                  '当前活跃',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.accent,
                  ),
                )
              else
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed:
                      _cloudBusy ? null : () => _switchCloudBinding(item),
                  child: const Text('切换为主账号'),
                ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${item.savedPasswordEnabled ? '已存密自动续期' : (item.hasServerSession ? '会话有效' : '会话已过期')} · '
            '${item.showBbsAccount ? '公开展示' : '已隐藏'}',
            style: TextStyle(fontSize: 12, color: palette.inkSecondary),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: _cloudBusy
                    ? null
                    : () => _toggleCloudVisibility(item, !item.showBbsAccount),
                child: Text(item.showBbsAccount ? '设为隐藏' : '公开展示'),
              ),
              if (item.savedPasswordEnabled)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed:
                      _cloudBusy ? null : () => _clearCloudSavedPassword(item),
                  child: const Text('清密'),
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: palette.statusError,
                  side: BorderSide(
                    color: palette.statusError.withValues(alpha: 0.45),
                  ),
                ),
                onPressed: _cloudBusy ? null : () => _unbindCloudAccount(item),
                child: const Text('解绑'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDirectStatusCard(
    BuildContext context,
    XPalette palette, {
    required HepanDirectSession? hepan,
    required List<HepanDirectAccountEntry> directAccounts,
    required int? activeDirectUid,
    required BbsBindingInfo? binding,
    required List<BbsBindingInfo> bindings,
    required AccountMatchResult? match,
  }) {
    final directDotColor = hepan == null
        ? palette.inkTertiary
        : (match != null && match.isMismatch
            ? palette.statusWarning
            : palette.statusConnected);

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
          Row(
            children: <Widget>[
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: directDotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  directAccounts.length > 1
                      ? '本机直连会话（${directAccounts.length} 个 · 本机 IP）'
                      : (hepan != null
                          ? '本机直连会话：@${hepan.bbsUsername} · UID ${hepan.bbsUid}'
                          : '本机直连会话（可选 · 走本机 IP）：未连接'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  _didPrefillDirectUser = true;
                  _usernameController.clear();
                  _passwordController.clear();
                  _tabController.animateTo(1);
                },
                child: Text(directAccounts.isEmpty ? '去连接' : '+ 新增'),
              ),
            ],
          ),
          if (directAccounts.isEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              binding != null && binding.hasServerSession
                  ? '当前已由云端绑定自动处理点赞/回复；仅当你希望由本机 IP 直发原站、本机多号挂时长或拉取实时最新楼层时，才需建立本机直连。'
                  : '建立本机直连后，点赞、点踩、回复、实时刷楼与 IPv4 挂时长将由你的设备 IP 直接发往 bbs.uestc.edu.cn。',
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: palette.inkSecondary,
              ),
            ),
          ] else ...<Widget>[
            const SizedBox(height: 6),
            for (var i = 0; i < directAccounts.length; i++) ...<Widget>[
              if (i > 0) Divider(color: palette.divider, height: 1),
              _buildDirectAccountRow(
                palette,
                entry: directAccounts[i],
                isActive: directAccounts[i].bbsUid == activeDirectUid ||
                    directAccounts.length == 1,
                showHeaderName: directAccounts.length > 1,
              ),
            ],
          ],
          if (match != null && match.isMismatch) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.statusWarning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: palette.statusWarning.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: palette.statusWarning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'UID 不一致：本机 ${match.directUid} ≠ 站内绑定 ${match.boundUid}，已暂停同步站内「赞过」。',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final hasMatchCloud =
                          bindings.any((b) => b.bbsUid == match.directUid);
                      final choice = await showAccountMismatchDialog(
                        context,
                        match: match,
                        canSwitchBoundToDirect: hasMatchCloud,
                      );
                      if (!mounted) return;
                      if (choice == MismatchResolution.switchBoundAccount &&
                          hasMatchCloud) {
                        await ref
                            .read(authSessionProvider.notifier)
                            .switchActiveHepanAccount(bbsUid: match.directUid);
                        unawaited(_loadCloudBindingStatus());
                      } else if (choice ==
                          MismatchResolution.reloginBoundAccount) {
                        await ref
                            .read(authSessionProvider.notifier)
                            .disconnectHepan();
                      }
                    },
                    child: const Text('处理'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDirectAccountRow(
    XPalette palette, {
    required HepanDirectAccountEntry entry,
    required bool isActive,
    required bool showHeaderName,
  }) {
    final s = entry.session;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: showHeaderName ? 8 : 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (showHeaderName)
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '@${s.bbsUsername} · UID ${s.bbsUid}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      color: palette.inkPrimary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ),
                if (isActive)
                  Text(
                    '当前活跃',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  )
                else
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () async {
                      await ref
                          .read(authSessionProvider.notifier)
                          .switchActiveHepanAccount(bbsUid: s.bbsUid);
                      unawaited(_loadCloudBindingStatus());
                      if (mounted) {
                        ref.read(xToastProvider.notifier).show(
                              '已切换活跃河畔账号为 @${s.bbsUsername}',
                              kind: XToastKind.success,
                            );
                      }
                    },
                    child: const Text('切换'),
                  ),
              ],
            ),
          Text(
            '通道：${s.authChannel} · 刷新于 ${formatShortDate(s.refreshedAt.toLocal())}'
            '${entry.hasSavedPassword ? ' · 本机已加密存密（自动重登）' : ' · 未存密码'}',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: entry.hasSavedPassword
                  ? palette.statusConnected
                  : palette.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              if (entry.hasSavedPassword)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () async {
                    await ref
                        .read(authSessionProvider.notifier)
                        .clearHepanLocalPassword(s.bbsUid);
                    if (mounted) {
                      ref.read(xToastProvider.notifier).show(
                            '已清除 @${s.bbsUsername} 的本机加密密码',
                          );
                    }
                  },
                  child: const Text('清除本机密码'),
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () async {
                  await ref
                      .read(authSessionProvider.notifier)
                      .disconnectHepanAccount(s.bbsUid);
                  if (mounted) {
                    ref.read(xToastProvider.notifier).show(
                          '已断开 @${s.bbsUsername} 本机直连',
                        );
                  }
                },
                child: const Text('断开'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
