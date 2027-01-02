import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/widgets/x_toast.dart';

part 'tools_keepalive_panel.dart';
part 'tools_water_panel.dart';
part 'tools_water_panel_view.dart';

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
