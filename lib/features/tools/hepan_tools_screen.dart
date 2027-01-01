import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/widgets/x_toast.dart';

const Color _kXBlue = Color(0xFF1D9BF0);
const Color _kXGreen = Color(0xFF00BA7C);
const Color _kXRed = Color(0xFFF4212E);

/// Dedicated X-style Hepan Tools screen (`/tools` — 「河畔助手」)
/// housing Online-Time Keep-Alive (Local + Cloud) and DaHongLou Auto-Water,
/// kept cleanly separated from the pure X Notifications feed.
class HepanToolsScreen extends ConsumerStatefulWidget {
  const HepanToolsScreen({
    super.key,
    this.initialTab = 'keepalive',
  });

  final String initialTab;

  @override
  ConsumerState<HepanToolsScreen> createState() => _HepanToolsScreenState();
}

class _ToolsAccountOption {
  const _ToolsAccountOption({
    required this.bbsUid,
    required this.bbsUsername,
    this.bindingId,
    this.isPrimaryCloud = false,
    this.hasDirect = false,
  });

  final int bbsUid;
  final String bbsUsername;
  final int? bindingId;
  final bool isPrimaryCloud;
  final bool hasDirect;
}

class _HepanToolsScreenState extends ConsumerState<HepanToolsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _cloudBusy = false;
  bool _waterBusy = false;
  int? _selectedBbsUid;

  @override
  void initState() {
    super.initState();
    final initialIndex =
        widget.initialTab.trim().toLowerCase() == 'water' ? 1 : 0;
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: initialIndex,
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  List<_ToolsAccountOption> _collectAccounts(
    AuthSessionState auth,
    CloudKeepaliveStatus? primaryCloudKa,
    CloudWaterStatus? primaryWater,
  ) {
    final byUid = <int, _ToolsAccountOption>{};
    final directUids = auth.hepanVaultState.accounts.keys.toSet();
    if (auth.hepanSession?.isValid == true) {
      directUids.add(auth.hepanSession!.bbsUid);
    }

    for (final b in auth.bbsBindings) {
      if (b.bbsUid <= 0) continue;
      byUid[b.bbsUid] = _ToolsAccountOption(
        bbsUid: b.bbsUid,
        bbsUsername: b.bbsUsername,
        bindingId: b.id > 0 ? b.id : null,
        isPrimaryCloud: b.isPrimary || b.bbsUid == auth.bbsBinding?.bbsUid,
        hasDirect: directUids.contains(b.bbsUid),
      );
    }
    for (final a in primaryCloudKa?.accounts ?? const <CloudKeepaliveAccountItem>[]) {
      if (a.bbsUid <= 0 || byUid.containsKey(a.bbsUid)) continue;
      byUid[a.bbsUid] = _ToolsAccountOption(
        bbsUid: a.bbsUid,
        bbsUsername: a.bbsUsername,
        bindingId: a.bindingId > 0 ? a.bindingId : null,
        isPrimaryCloud: a.isPrimary,
        hasDirect: directUids.contains(a.bbsUid),
      );
    }
    for (final a in primaryWater?.accounts ?? const <CloudWaterAccountItem>[]) {
      if (a.bbsUid <= 0 || byUid.containsKey(a.bbsUid)) continue;
      byUid[a.bbsUid] = _ToolsAccountOption(
        bbsUid: a.bbsUid,
        bbsUsername: a.bbsUsername,
        bindingId: a.bindingId > 0 ? a.bindingId : null,
        isPrimaryCloud: a.isPrimary,
        hasDirect: directUids.contains(a.bbsUid),
      );
    }
    for (final d in auth.hepanDirectAccounts) {
      if (d.bbsUid <= 0) continue;
      final existing = byUid[d.bbsUid];
      if (existing != null) {
        byUid[d.bbsUid] = _ToolsAccountOption(
          bbsUid: existing.bbsUid,
          bbsUsername: existing.bbsUsername.isNotEmpty
              ? existing.bbsUsername
              : d.bbsUsername,
          bindingId: existing.bindingId,
          isPrimaryCloud: existing.isPrimaryCloud,
          hasDirect: true,
        );
      } else {
        byUid[d.bbsUid] = _ToolsAccountOption(
          bbsUid: d.bbsUid,
          bbsUsername: d.bbsUsername,
          hasDirect: true,
        );
      }
    }
    if (auth.hepanSession?.isValid == true &&
        !byUid.containsKey(auth.hepanSession!.bbsUid)) {
      final s = auth.hepanSession!;
      byUid[s.bbsUid] = _ToolsAccountOption(
        bbsUid: s.bbsUid,
        bbsUsername: s.bbsUsername,
        hasDirect: true,
      );
    }

    final list = byUid.values.toList(growable: true);
    final activeUid = auth.boundBbsUid ?? auth.hepanSession?.bbsUid;
    list.sort((a, b) {
      final aPrimary = a.bbsUid == activeUid ? 0 : (a.isPrimaryCloud ? 1 : 2);
      final bPrimary = b.bbsUid == activeUid ? 0 : (b.isPrimaryCloud ? 1 : 2);
      if (aPrimary != bPrimary) return aPrimary.compareTo(bPrimary);
      return a.bbsUid.compareTo(b.bbsUid);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final auth = ref.watch(authSessionProvider);
    final localPool = ref.watch(localKeepalivePoolProvider);
    final primaryCloudKaAsync = ref.watch(cloudKeepaliveProvider);
    final primaryWaterAsync = ref.watch(cloudWaterProvider);

    final accounts = _collectAccounts(
      auth,
      primaryCloudKaAsync.valueOrNull,
      primaryWaterAsync.valueOrNull,
    );

    _ToolsAccountOption? selectedAccount;
    if (accounts.isNotEmpty) {
      if (_selectedBbsUid != null) {
        for (final a in accounts) {
          if (a.bbsUid == _selectedBbsUid) {
            selectedAccount = a;
            break;
          }
        }
      }
      selectedAccount ??= accounts.first;
    }

    final effectiveUid =
        selectedAccount?.bbsUid ?? auth.hepanSession?.bbsUid ?? 0;
    final effectiveBindingId = selectedAccount?.bindingId;
    final isLocalOnlySelected =
        selectedAccount != null && effectiveBindingId == null;
    final usePrimaryCloud = selectedAccount == null ||
        selectedAccount.isPrimaryCloud ||
        effectiveBindingId == auth.bbsBinding?.id;

    final localKa = effectiveUid > 0
        ? ref.watch(localKeepaliveByUidProvider(effectiveUid))
        : ref.watch(localKeepaliveProvider);

    final cloudKaAsync = isLocalOnlySelected
        ? const AsyncValue<CloudKeepaliveStatus?>.data(null)
        : (usePrimaryCloud
            ? primaryCloudKaAsync
            : ref.watch(cloudKeepaliveByBindingProvider(effectiveBindingId)));

    final cloudWaterAsync = isLocalOnlySelected
        ? const AsyncValue<CloudWaterStatus?>.data(null)
        : (usePrimaryCloud
            ? primaryWaterAsync
            : ref.watch(cloudWaterByBindingProvider(effectiveBindingId)));

    final cloudKa = cloudKaAsync.valueOrNull;
    final waterStatus = cloudWaterAsync.valueOrNull;

    final hasDirectForSelected = selectedAccount != null
        ? selectedAccount.hasDirect
        : (auth.hepanSession?.isValid ?? false);

    final kaActive = localKa.enabled || (cloudKa?.enabled ?? false);
    final kaWarn = localKa.lastStatus == 'expired' ||
        localKa.lastStatus == 'rate_limited' ||
        cloudKa?.lastStatus == 'expired' ||
        cloudKa?.lastStatus == 'rate_limited';
    final kaDotColor = kaWarn
        ? _kXRed
        : (kaActive ? _kXGreen : palette.inkTertiary.withValues(alpha: 0.55));

    final waDotColor = waterStatus == null
        ? palette.inkTertiary.withValues(alpha: 0.55)
        : (waterStatus.isWarningStatus
            ? _kXRed
            : (waterStatus.isActiveHealthy
                ? _kXGreen
                : palette.inkTertiary.withValues(alpha: 0.55)));

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // X-style flat header
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    tooltip: '返回',
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/');
                      }
                    },
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      size: 21,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '河畔助手',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  if (selectedAccount != null && accounts.length == 1) ...<Widget>[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '@${selectedAccount.bbsUsername}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Multi-account selector strip (only when >1 Hepan account exists)
            if (accounts.length > 1)
              Container(
                key: const Key('tools_account_selector_bar'),
                height: 46,
                decoration: BoxDecoration(
                  color: palette.surface,
                  border: Border(bottom: BorderSide(color: palette.divider)),
                ),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  itemCount: accounts.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final acct = accounts[idx];
                    final isSel = acct.bbsUid == selectedAccount?.bbsUid;
                    final localOn = localPool[acct.bbsUid]?.enabled ?? false;
                    final cloudKaOn = primaryCloudKaAsync.valueOrNull?.accounts
                            .any((e) => e.bbsUid == acct.bbsUid && e.enabled) ??
                        false;
                    final cloudWaterOn = primaryWaterAsync.valueOrNull?.accounts
                            .any((e) => e.bbsUid == acct.bbsUid && e.enabled) ??
                        false;
                    final running = localOn || cloudKaOn || cloudWaterOn;
                    return GestureDetector(
                      onTap: () =>
                          setState(() => _selectedBbsUid = acct.bbsUid),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: isSel
                              ? palette.inkPrimary
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: isSel ? palette.inkPrimary : palette.divider,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            if (running) ...<Widget>[
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: _kXGreen,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              '@${acct.bbsUsername}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight:
                                    isSel ? FontWeight.w700 : FontWeight.w600,
                                color: isSel
                                    ? palette.surface
                                    : palette.inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

            // Clean 2-tab X underline bar
            Container(
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: TabBar(
                controller: _tabController,
                labelColor: palette.inkPrimary,
                unselectedLabelColor: palette.inkSecondary,
                indicatorColor: _kXBlue,
                indicatorWeight: 3,
                indicatorSize: TabBarIndicatorSize.label,
                dividerColor: Colors.transparent,
                labelStyle: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelStyle: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
                tabs: <Tab>[
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: kaDotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        const Text('在线时长'),
                      ],
                    ),
                  ),
                  Tab(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: waDotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        const Text('大红楼自动水水'),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: <Widget>[
                  _KeepaliveTabPanel(
                    hasDirectSession: hasDirectForSelected,
                    hasMultipleAccounts: accounts.length > 1,
                    selectedUsername: selectedAccount?.bbsUsername ?? '',
                    localState: localKa,
                    cloudStatus: cloudKa,
                    cloudBusy: _cloudBusy,
                    onOpenConnect: () => context.push('/hepan-connect'),
                    onToggleLocal: (val) => ref
                        .read(localKeepalivePoolProvider.notifier)
                        .setEnabledForUid(effectiveUid, val),
                    onPingLocal: () => ref
                        .read(localKeepalivePoolProvider.notifier)
                        .pingNowForUid(effectiveUid),
                    onToggleCloud: (val) => _handleToggleCloudKeepalive(
                      val,
                      bindingId: effectiveBindingId,
                    ),
                    onPingCloud: () => _handlePingCloudKeepalive(
                      bindingId: effectiveBindingId,
                    ),
                  ),
                  _WaterTabPanel(
                    key: ValueKey<String>(
                      'water_panel_${auth.bootstrap?.user.id ?? 0}_${effectiveBindingId ?? 0}_$effectiveUid',
                    ),
                    status: waterStatus,
                    loading: cloudWaterAsync.isLoading && waterStatus == null,
                    loadError: cloudWaterAsync.hasError && waterStatus == null
                        ? '加载大红楼自动水水状态失败，请检查网络后重试。'
                        : null,
                    onRetry: () => _invalidateCloudWater(effectiveBindingId),
                    busy: _waterBusy,
                    onOpenConnect: () => context.push('/hepan-connect'),
                    onDisable: () =>
                        _handleDisableWater(bindingId: effectiveBindingId),
                    onSave: ({
                      required enabled,
                      required threadId,
                      required burstCountMin,
                      required burstCountMax,
                      required intervalMinSeconds,
                      required intervalMaxSeconds,
                      required dailyLimitMin,
                      required dailyLimitMax,
                      required messageTemplate,
                      required randomizeMessage,
                    }) =>
                        _handleSaveWater(
                      bindingId: effectiveBindingId,
                      enabled: enabled,
                      threadId: threadId,
                      burstCountMin: burstCountMin,
                      burstCountMax: burstCountMax,
                      intervalMinSeconds: intervalMinSeconds,
                      intervalMaxSeconds: intervalMaxSeconds,
                      dailyLimitMin: dailyLimitMin,
                      dailyLimitMax: dailyLimitMax,
                      messageTemplate: messageTemplate,
                      randomizeMessage: randomizeMessage,
                    ),
                    onRunOnce: (tid) => _handleRunWaterOnce(
                      tid,
                      bindingId: effectiveBindingId,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _invalidateCloudKeepalive(int? bindingId) {
    ref.invalidate(cloudKeepaliveProvider);
    ref.invalidate(cloudKeepaliveByBindingProvider(null));
    if (bindingId != null && bindingId > 0) {
      ref.invalidate(cloudKeepaliveByBindingProvider(bindingId));
    }
  }

  void _invalidateCloudWater(int? bindingId) {
    ref.invalidate(cloudWaterProvider);
    ref.invalidate(cloudWaterByBindingProvider(null));
    if (bindingId != null && bindingId > 0) {
      ref.invalidate(cloudWaterByBindingProvider(bindingId));
    }
  }

  Future<void> _handleToggleCloudKeepalive(bool val, {int? bindingId}) async {
    setState(() => _cloudBusy = true);
    try {
      await ref.read(fuckUestcClientProvider).updateCloudKeepalive(
            enabled: val,
            bindingId: bindingId,
          );
      if (!mounted) return;
      _invalidateCloudKeepalive(bindingId);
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
  }

  Future<void> _handlePingCloudKeepalive({int? bindingId}) async {
    setState(() => _cloudBusy = true);
    try {
      final res = await ref
          .read(fuckUestcClientProvider)
          .pingCloudKeepalive(bindingId: bindingId);
      if (!mounted) return;
      _invalidateCloudKeepalive(bindingId);
      final ok = res.lastStatus == 'ok' || res.lastStatus == 'renewed';
      ref.read(xToastProvider.notifier).show(
            ok
                ? '云端心跳成功${res.lastOnlineHours != null ? ' · 在线 ${res.lastOnlineHours}h' : ''}'
                : (res.lastError.isNotEmpty ? res.lastError : '本次云端心跳未成功'),
            kind: ok ? XToastKind.success : XToastKind.warning,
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
  }

  Future<void> _handleDisableWater({int? bindingId}) async {
    setState(() => _waterBusy = true);
    try {
      final updated = await ref.read(fuckUestcClientProvider).updateCloudWater(
            enabled: false,
            bindingId: bindingId,
          );
      if (!mounted) return;
      _invalidateCloudWater(bindingId);
      ref.read(xToastProvider.notifier).show(
            updated.message.isNotEmpty
                ? updated.message
                : (updated.ok ? '已关闭大红楼自动水水' : '关闭大红楼自动水水未生效'),
            kind: updated.ok ? XToastKind.success : XToastKind.warning,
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
  }

  Future<void> _handleSaveWater({
    int? bindingId,
    required bool enabled,
    required int threadId,
    required int burstCountMin,
    required int burstCountMax,
    required int intervalMinSeconds,
    required int intervalMaxSeconds,
    required int dailyLimitMin,
    required int dailyLimitMax,
    required String messageTemplate,
    required bool randomizeMessage,
  }) async {
    setState(() => _waterBusy = true);
    try {
      final updated = await ref.read(fuckUestcClientProvider).updateCloudWater(
            bindingId: bindingId,
            enabled: enabled,
            threadId: threadId,
            burstCount: burstCountMax,
            burstCountMin: burstCountMin,
            burstCountMax: burstCountMax,
            intervalSeconds: intervalMinSeconds,
            intervalMinSeconds: intervalMinSeconds,
            intervalMaxSeconds: intervalMaxSeconds,
            dailyLimit: dailyLimitMax,
            dailyLimitMin: dailyLimitMin,
            dailyLimitMax: dailyLimitMax,
            messageTemplate: messageTemplate,
            randomizeMessage: randomizeMessage,
          );
      if (!mounted) return;
      _invalidateCloudWater(bindingId);
      final savedOk = updated.ok && (!enabled || updated.enabled);
      ref.read(xToastProvider.notifier).show(
            updated.message.isNotEmpty
                ? updated.message
                : (savedOk
                    ? (enabled ? '已开启大红楼自动水水' : '已保存大红楼自动水水配置')
                    : '配置未生效，请检查账号会话或参数范围'),
            kind: savedOk ? XToastKind.success : XToastKind.warning,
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
  }

  Future<void> _handleRunWaterOnce(int threadId, {int? bindingId}) async {
    setState(() => _waterBusy = true);
    try {
      final res = await ref.read(fuckUestcClientProvider).runCloudWaterOnce(
            threadId: threadId,
            bindingId: bindingId,
          );
      if (!mounted) return;
      _invalidateCloudWater(bindingId);
      ref.read(xToastProvider.notifier).show(
            res.message.isNotEmpty
                ? res.message
                : (res.roundSent > 0 ? '已安全发送 ${res.roundSent} 条水水' : '本轮未发送'),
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
  }
}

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

class _WaterTabPanel extends StatefulWidget {
  const _WaterTabPanel({
    super.key,
    required this.status,
    required this.loading,
    this.loadError,
    this.onRetry,
    required this.busy,
    required this.onOpenConnect,
    required this.onDisable,
    required this.onSave,
    required this.onRunOnce,
  });

  final CloudWaterStatus? status;
  final bool loading;
  final String? loadError;
  final VoidCallback? onRetry;
  final bool busy;
  final VoidCallback onOpenConnect;
  final Future<void> Function() onDisable;
  final Future<void> Function({
    required bool enabled,
    required int threadId,
    required int burstCountMin,
    required int burstCountMax,
    required int intervalMinSeconds,
    required int intervalMaxSeconds,
    required int dailyLimitMin,
    required int dailyLimitMax,
    required String messageTemplate,
    required bool randomizeMessage,
  }) onSave;
  final Future<void> Function(int threadId) onRunOnce;

  @override
  State<_WaterTabPanel> createState() => _WaterTabPanelState();
}

class _WaterTabPanelState extends State<_WaterTabPanel> {
  int _selectedTid = 0;
  String _unit = 'm';
  bool _randomize = true;
  int _lastPositiveDailyMin = 50;
  int _lastPositiveDailyMax = 50;
  late final TextEditingController _burstMinCtrl;
  late final TextEditingController _burstMaxCtrl;
  late final TextEditingController _intvMinCtrl;
  late final TextEditingController _intvMaxCtrl;
  late final TextEditingController _dailyMinCtrl;
  late final TextEditingController _dailyMaxCtrl;
  late final TextEditingController _msgCtrl;
  String? _validationError;

  static (int, int, String) _splitIntervalRange(int minSec, int maxSec) {
    final lo = minSec.clamp(30, 86400);
    final hi = maxSec.clamp(lo, 86400);
    if (lo % 3600 == 0 && hi % 3600 == 0 && lo >= 3600) {
      return (lo ~/ 3600, hi ~/ 3600, 'h');
    }
    if (lo % 60 == 0 && hi % 60 == 0 && lo >= 60) {
      return (lo ~/ 60, hi ~/ 60, 'm');
    }
    return (lo, hi, 's');
  }

  static bool _allowedChanged(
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
    final bMin = st.burstCountMin.clamp(1, st.maxBurstCount);
    final bMax = st.burstCountMax.clamp(bMin, st.maxBurstCount);
    final (ivMin, ivMax, u) =
        _splitIntervalRange(st.intervalMinSeconds, st.intervalMaxSeconds);
    _unit = u;
    _randomize = st.randomizeMessage;
    if (st.dailyLimitMax > 0) {
      _lastPositiveDailyMin = st.dailyLimitMin > 0 ? st.dailyLimitMin : st.dailyLimitMax;
      _lastPositiveDailyMax = st.dailyLimitMax;
    }
    _burstMinCtrl.text = '$bMin';
    _burstMaxCtrl.text = '$bMax';
    _intvMinCtrl.text = '$ivMin';
    _intvMaxCtrl.text = '$ivMax';
    _dailyMinCtrl.text = '${st.dailyLimitMin}';
    _dailyMaxCtrl.text = '${st.dailyLimitMax}';
    _msgCtrl.text = st.messageTemplate;
    _validationError = null;
  }

  @override
  void initState() {
    super.initState();
    _burstMinCtrl = TextEditingController();
    _burstMaxCtrl = TextEditingController();
    _intvMinCtrl = TextEditingController();
    _intvMaxCtrl = TextEditingController();
    _dailyMinCtrl = TextEditingController();
    _dailyMaxCtrl = TextEditingController();
    _msgCtrl = TextEditingController();
    if (widget.status != null) {
      _syncFromStatus(widget.status!);
    }
  }

  @override
  void didUpdateWidget(covariant _WaterTabPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final a = oldWidget.status;
    final b = widget.status;
    if (b == null) return;
    if (a == null) {
      _syncFromStatus(b);
      return;
    }
    final changed = a.threadId != b.threadId ||
        a.burstCountMin != b.burstCountMin ||
        a.burstCountMax != b.burstCountMax ||
        a.intervalMinSeconds != b.intervalMinSeconds ||
        a.intervalMaxSeconds != b.intervalMaxSeconds ||
        a.dailyLimitMin != b.dailyLimitMin ||
        a.dailyLimitMax != b.dailyLimitMax ||
        a.messageTemplate != b.messageTemplate ||
        a.randomizeMessage != b.randomizeMessage ||
        _allowedChanged(a.allowedThreads, b.allowedThreads);
    if (changed) {
      _syncFromStatus(b);
    }
  }

  @override
  void dispose() {
    _burstMinCtrl.dispose();
    _burstMaxCtrl.dispose();
    _intvMinCtrl.dispose();
    _intvMaxCtrl.dispose();
    _dailyMinCtrl.dispose();
    _dailyMaxCtrl.dispose();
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

  Widget _buildRangeInput({
    Key? fieldKey,
    required TextEditingController controller,
    required double width,
    required XPalette palette,
    ValueChanged<String>? onChanged,
  }) {
    return SizedBox(
      width: width,
      height: 34,
      child: TextField(
        key: fieldKey,
        controller: controller,
        enabled: !widget.busy,
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        onChanged: onChanged,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: palette.inkPrimary,
          fontFeatures: XTheme.tabularFigures,
        ),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: palette.divider),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: palette.divider),
          ),
        ),
      ),
    );
  }

  void _submit({bool? enabledOverride}) {
    final st = widget.status;
    if (st == null) return;
    final effectiveTid = _resolveEffectiveTid(st);

    final bMin = int.tryParse(_burstMinCtrl.text.trim());
    final bMax = int.tryParse(_burstMaxCtrl.text.trim());
    if (bMin == null ||
        bMax == null ||
        bMin < 1 ||
        bMax > st.maxBurstCount ||
        bMin > bMax) {
      setState(
        () => _validationError =
            '受河畔 9 连硬规限制，每轮条数范围须满足 1 ≤ 最小 ≤ 最大 ≤ ${st.maxBurstCount}。',
      );
      return;
    }

    final rawIntvMin = int.tryParse(_intvMinCtrl.text.trim()) ?? 0;
    final rawIntvMax = int.tryParse(_intvMaxCtrl.text.trim()) ?? 0;
    final mult = _unit == 'h' ? 3600 : (_unit == 'm' ? 60 : 1);
    final intvMinSec = rawIntvMin * mult;
    final intvMaxSec = rawIntvMax * mult;
    if (rawIntvMin <= 0 ||
        rawIntvMax <= 0 ||
        intvMinSec < st.minIntervalSeconds ||
        intvMaxSec > st.maxIntervalSeconds ||
        intvMinSec > intvMaxSec) {
      setState(
        () => _validationError =
            '发帖周期范围须满足 ${st.minIntervalSeconds} 秒 ≤ 最小 ≤ 最大 ≤ 24 小时。',
      );
      return;
    }

    final rawDailyMinText = _dailyMinCtrl.text.trim();
    final rawDailyMaxText = _dailyMaxCtrl.text.trim();
    final dailyMin =
        rawDailyMinText.isEmpty ? null : int.tryParse(rawDailyMinText);
    final dailyMax =
        rawDailyMaxText.isEmpty ? null : int.tryParse(rawDailyMaxText);
    final maxDaily = st.maxDailyLimit;
    if (dailyMin == null ||
        dailyMax == null ||
        dailyMin < 0 ||
        dailyMax < 0 ||
        dailyMin > 9007199254740991 ||
        dailyMax > 9007199254740991) {
      setState(
        () => _validationError = '请输入有效的单日上限整数（显式填 0 表示不限）。',
      );
      return;
    }
    if ((dailyMin == 0) != (dailyMax == 0)) {
      setState(
        () => _validationError = '单日上限不限时请将最小值与最大值均设为 0，否则两者须均 ≥ 1。',
      );
      return;
    }
    if (dailyMin > dailyMax) {
      setState(
        () => _validationError = '单日上限最小值不能大于最大值。',
      );
      return;
    }
    if (maxDaily != null &&
        maxDaily > 0 &&
        (dailyMax == 0 || dailyMax > maxDaily)) {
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
        burstCountMin: bMin,
        burstCountMax: bMax,
        intervalMinSeconds: intvMinSec,
        intervalMaxSeconds: intvMaxSec,
        dailyLimitMin: dailyMin,
        dailyLimitMax: dailyMax,
        messageTemplate: msg,
        randomizeMessage: _randomize,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    if (widget.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (widget.loadError != null && widget.status == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                widget.loadError!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  color: palette.inkSecondary,
                ),
              ),
              if (widget.onRetry != null) ...<Widget>[
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: widget.onRetry,
                  child: const Text('重试'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final st = widget.status;
    if (st == null || !st.bbsBound) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '尚未绑定清水河畔账号',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '绑定河畔账号后，白名单用户可在指定大红楼开启服务端自动水水。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: widget.onOpenConnect,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.inkPrimary,
                  foregroundColor: palette.surface,
                  shape: const StadiumBorder(),
                ),
                child: const Text('前往绑定河畔账号'),
              ),
            ],
          ),
        ),
      );
    }

    final effectiveTid = _resolveEffectiveTid(st);
    final hasDailyCap = st.maxDailyLimit != null && st.maxDailyLimit! > 0;
    final isDailyZero =
        _dailyMinCtrl.text.trim() == '0' && _dailyMaxCtrl.text.trim() == '0';
    final effectiveDaily = st.effectiveDailyLimit;
    final hasDailyRange =
        st.dailyLimitMax > 0 && st.dailyLimitMin != st.dailyLimitMax;

    return ListView(
      key: const Key('tools_water_panel'),
      padding: EdgeInsets.zero,
      children: <Widget>[
        // Hero toggle row
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '开启服务端自动水水',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${st.statusLabel} · 下次 ${_fmtNext(st.nextRunAt)}'
                      '${hasDailyRange ? ' · 今日随机上限 $effectiveDaily (${st.dailyLimitMin}–${st.dailyLimitMax})' : ''}',
                      style: TextStyle(
                        fontSize: 13,
                        color: st.isWarningStatus
                            ? _kXRed
                            : palette.inkSecondary,
                        fontFeatures: XTheme.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              if (st.whitelisted &&
                  st.featureEnabled &&
                  st.allowedThreads.isNotEmpty)
                Switch.adaptive(
                  key: const Key('notif_water_enable_switch'),
                  value: st.enabled,
                  activeTrackColor: _kXBlue,
                  onChanged: (widget.busy ||
                          (!st.enabled && !st.hasUsableSession))
                      ? null
                      : (val) {
                          if (!val) {
                            setState(() => _validationError = null);
                            unawaited(widget.onDisable());
                          } else {
                            _submit(enabledOverride: true);
                          }
                        },
                )
              else
                Text(
                  !st.featureEnabled || st.allowedThreads.isEmpty
                      ? '暂未开放'
                      : '仅白名单',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkTertiary,
                  ),
                ),
            ],
          ),
        ),

        // 4-column tabular stat strip
        _MetricStrip(
          items: <(String, String)>[
            (
              '今日',
              effectiveDaily == 0
                  ? '${st.todaySentCount} 条 · 不限'
                  : '${st.todaySentCount}/$effectiveDaily 条',
            ),
            ('累计', '${st.totalSentCount}'),
            ('连楼', '${st.lastStreakSeen}/${st.hardStreakLimit}'),
            ('楼层', st.lastPostPosition > 0 ? '#${st.lastPostPosition}' : '—'),
          ],
        ),

        if (!st.featureEnabled || st.allowedThreads.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '服务端大红楼自动水水暂未开启或尚未配置指定帖子。',
              style: TextStyle(fontSize: 13.5, color: palette.inkSecondary),
            ),
          )
        else if (!st.whitelisted)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '大红楼自动水水仅对白名单账号与指定水楼开放，如需开通请联系管理员。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.inkSecondary,
              ),
            ),
          )
        else ...<Widget>[
          // Clean X hairline settings rows
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Row 1: Allowed thread selector
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            '指定水楼',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkPrimary,
                            ),
                          ),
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
                              '#$effectiveTid ↗',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _kXBlue,
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int>(
                        value: effectiveTid,
                        isExpanded: true,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.divider),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.divider),
                          ),
                        ),
                        items: <DropdownMenuItem<int>>[
                          for (final t in st.allowedThreads)
                            DropdownMenuItem<int>(
                              value: t.threadId,
                              child: Text(
                                '#${t.threadId} ${t.label}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                        ],
                        onChanged: widget.busy
                            ? null
                            : (v) {
                                if (v != null) setState(() => _selectedTid = v);
                              },
                      ),
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 2: Burst count range (min – max, 1–9 hard limit)
                _SettingRow(
                  title: '每轮条数',
                  hint: '随机范围 · 9 连硬限',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_burst_min_input'),
                        controller: _burstMinCtrl,
                        width: 44,
                        palette: palette,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: Text(
                          '–',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_burst_max_input'),
                        controller: _burstMaxCtrl,
                        width: 44,
                        palette: palette,
                      ),
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 3: Interval range (min – max) + segmented unit (秒 / 分 / 时)
                _SettingRow(
                  title: '发帖周期',
                  hint: '随机范围',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_intv_min_input'),
                        controller: _intvMinCtrl,
                        width: 46,
                        palette: palette,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '–',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_intv_max_input'),
                        controller: _intvMaxCtrl,
                        width: 46,
                        palette: palette,
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (final pair in const <(String, String)>[
                              ('s', '秒'),
                              ('m', '分'),
                              ('h', '时'),
                            ])
                              GestureDetector(
                                onTap: widget.busy
                                    ? null
                                    : () => setState(() => _unit = pair.$1),
                                child: Container(
                                  height: 30,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _unit == pair.$1
                                        ? palette.surface
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Text(
                                    pair.$2,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: _unit == pair.$1
                                          ? palette.inkPrimary
                                          : palette.inkSecondary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 4: Daily limit range (min – max) + one-tap 不限 toggle pill
                _SettingRow(
                  title: '单日上限',
                  hint: hasDailyCap ? '上限 ${st.maxDailyLimit}' : '0 为不限',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_daily_input'),
                        controller: _dailyMinCtrl,
                        width: 54,
                        palette: palette,
                        onChanged: (v) {
                          final parsed = int.tryParse(v.trim());
                          if (parsed != null && parsed > 0) {
                            _lastPositiveDailyMin = parsed;
                          }
                          setState(() {});
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '–',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_daily_max_input'),
                        controller: _dailyMaxCtrl,
                        width: 54,
                        palette: palette,
                        onChanged: (v) {
                          final parsed = int.tryParse(v.trim());
                          if (parsed != null && parsed > 0) {
                            _lastPositiveDailyMax = parsed;
                          }
                          setState(() {});
                        },
                      ),
                      if (!hasDailyCap) ...<Widget>[
                        const SizedBox(width: 6),
                        GestureDetector(
                          key: const Key('tools_water_unlim_toggle'),
                          onTap: widget.busy
                              ? null
                              : () {
                                  setState(() {
                                    if (isDailyZero) {
                                      final lo = _lastPositiveDailyMin > 0
                                          ? _lastPositiveDailyMin
                                          : 50;
                                      final hi = _lastPositiveDailyMax >= lo
                                          ? _lastPositiveDailyMax
                                          : lo;
                                      _dailyMinCtrl.text = '$lo';
                                      _dailyMaxCtrl.text = '$hi';
                                    } else {
                                      final curMin = int.tryParse(
                                        _dailyMinCtrl.text.trim(),
                                      );
                                      final curMax = int.tryParse(
                                        _dailyMaxCtrl.text.trim(),
                                      );
                                      if (curMin != null && curMin > 0) {
                                        _lastPositiveDailyMin = curMin;
                                      }
                                      if (curMax != null && curMax > 0) {
                                        _lastPositiveDailyMax = curMax;
                                      }
                                      _dailyMinCtrl.text = '0';
                                      _dailyMaxCtrl.text = '0';
                                    }
                                  });
                                },
                          child: Container(
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isDailyZero
                                  ? _kXBlue.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isDailyZero ? _kXBlue : palette.divider,
                              ),
                            ),
                            child: Text(
                              '不限',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDailyZero
                                    ? _kXBlue
                                    : palette.inkSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 5: Message template
                _SettingRow(
                  title: '水贴文案',
                  trailing: SizedBox(
                    width: 170,
                    height: 34,
                    child: TextField(
                      controller: _msgCtrl,
                      enabled: !widget.busy,
                      maxLength: 120,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.inkPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: '水水',
                        counterText: '',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: palette.divider),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: palette.divider),
                        ),
                      ),
                    ),
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 6: Random Hepan smiley switch
                _SettingRow(
                  title: '随机河畔表情',
                  hint: '防原站重复拦截',
                  trailing: Switch.adaptive(
                    value: _randomize,
                    activeTrackColor: _kXBlue,
                    onChanged: widget.busy
                        ? null
                        : (v) => setState(() => _randomize = v),
                  ),
                ),
              ],
            ),
          ),

          if (!st.hasUsableSession)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                '河畔登录态已过期，请先在「河畔直连管理」重新验证。',
                style: TextStyle(fontSize: 12.5, color: _kXRed),
              ),
            ),
          if (_validationError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _validationError!,
                style: const TextStyle(fontSize: 12.5, color: _kXRed),
              ),
            )
          else if (st.lastError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                st.lastError,
                style: const TextStyle(fontSize: 12.5, color: _kXRed),
              ),
            ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Text(
              '每轮发前实时查原站倒序尾楼严守 9 连硬规 · 条数、周期与单日上限均在所设范围内随机取值 · 连发条间自动冷却 18–24s',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: palette.inkTertiary,
              ),
            ),
          ),

          Divider(color: palette.divider, height: 1),

          // Clean X action footer: ghost test button + high-contrast primary save pill
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                OutlinedButton(
                  onPressed: (widget.busy || !st.hasUsableSession)
                      ? null
                      : () => unawaited(widget.onRunOnce(effectiveTid)),
                  style: OutlinedButton.styleFrom(
                    shape: const StadiumBorder(),
                    side: BorderSide(color: palette.divider),
                    foregroundColor: palette.inkPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                  ),
                  child: Text(
                    widget.busy ? '执行中…' : '试水 1 条',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                FilledButton(
                  onPressed: (widget.busy || !st.hasUsableSession)
                      ? null
                      : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inkPrimary,
                    foregroundColor: palette.surface,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 10,
                    ),
                  ),
                  child: const Text(
                    '保存设置',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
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
