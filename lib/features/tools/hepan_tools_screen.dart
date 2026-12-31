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

class _HepanToolsScreenState extends ConsumerState<HepanToolsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _cloudBusy = false;
  bool _waterBusy = false;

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

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final auth = ref.watch(authSessionProvider);
    final localKa = ref.watch(localKeepaliveProvider);
    final cloudKaAsync = ref.watch(cloudKeepaliveProvider);
    final cloudWaterAsync = ref.watch(cloudWaterProvider);

    final cloudKa = cloudKaAsync.valueOrNull;
    final waterStatus = cloudWaterAsync.valueOrNull;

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
                ],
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
                    hasDirectSession: auth.hepanSession?.isValid ?? false,
                    localState: localKa,
                    cloudStatus: cloudKa,
                    cloudBusy: _cloudBusy,
                    onOpenConnect: () => context.push('/hepan-connect'),
                    onToggleLocal: (val) => ref
                        .read(localKeepaliveProvider.notifier)
                        .setEnabled(val),
                    onPingLocal: () =>
                        ref.read(localKeepaliveProvider.notifier).pingNow(),
                    onToggleCloud: _handleToggleCloudKeepalive,
                    onPingCloud: _handlePingCloudKeepalive,
                  ),
                  _WaterTabPanel(
                    key: ValueKey<String>(
                      'water_panel_${auth.bootstrap?.user.id ?? 0}_${auth.bbsBinding?.bbsUid ?? 0}',
                    ),
                    status: waterStatus,
                    loading: cloudWaterAsync.isLoading && waterStatus == null,
                    busy: _waterBusy,
                    onOpenConnect: () => context.push('/hepan-connect'),
                    onDisable: _handleDisableWater,
                    onSave: _handleSaveWater,
                    onRunOnce: _handleRunWaterOnce,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleToggleCloudKeepalive(bool val) async {
    setState(() => _cloudBusy = true);
    try {
      await ref
          .read(fuckUestcClientProvider)
          .updateCloudKeepalive(enabled: val);
      if (!mounted) return;
      ref.invalidate(cloudKeepaliveProvider);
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

  Future<void> _handlePingCloudKeepalive() async {
    setState(() => _cloudBusy = true);
    try {
      final res =
          await ref.read(fuckUestcClientProvider).pingCloudKeepalive();
      if (!mounted) return;
      ref.invalidate(cloudKeepaliveProvider);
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

  Future<void> _handleDisableWater() async {
    setState(() => _waterBusy = true);
    try {
      final updated = await ref
          .read(fuckUestcClientProvider)
          .updateCloudWater(enabled: false);
      if (!mounted) return;
      ref.invalidate(cloudWaterProvider);
      ref.read(xToastProvider.notifier).show(
            updated.message.isNotEmpty ? updated.message : '已关闭大红楼自动水水',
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
      if (mounted) setState(() => _waterBusy = false);
    }
  }

  Future<void> _handleSaveWater({
    required bool enabled,
    required int threadId,
    required int burstCount,
    required int intervalSeconds,
    required int dailyLimit,
    required String messageTemplate,
    required bool randomizeMessage,
  }) async {
    setState(() => _waterBusy = true);
    try {
      final updated = await ref.read(fuckUestcClientProvider).updateCloudWater(
            enabled: enabled,
            threadId: threadId,
            burstCount: burstCount,
            intervalSeconds: intervalSeconds,
            dailyLimit: dailyLimit,
            messageTemplate: messageTemplate,
            randomizeMessage: randomizeMessage,
          );
      if (!mounted) return;
      ref.invalidate(cloudWaterProvider);
      ref.read(xToastProvider.notifier).show(
            updated.message.isNotEmpty
                ? updated.message
                : (enabled ? '已开启大红楼自动水水' : '已保存大红楼自动水水配置'),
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
      if (mounted) setState(() => _waterBusy = false);
    }
  }

  Future<void> _handleRunWaterOnce(int threadId) async {
    setState(() => _waterBusy = true);
    try {
      final res = await ref
          .read(fuckUestcClientProvider)
          .runCloudWaterOnce(threadId: threadId);
      if (!mounted) return;
      ref.invalidate(cloudWaterProvider);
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
                              ? '全员免费 · 本机 IP 保活 · 成功 ${localState.pingSuccessCount} 次'
                              : '需先连接本机河畔直连后开启',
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
            '自动复用并合并旧版 /forum.php 会话保持活跃（周期 < 5 分钟），小时数按原站整点结算。',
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
    required this.busy,
    required this.onOpenConnect,
    required this.onDisable,
    required this.onSave,
    required this.onRunOnce,
  });

  final CloudWaterStatus? status;
  final bool loading;
  final bool busy;
  final VoidCallback onOpenConnect;
  final Future<void> Function() onDisable;
  final Future<void> Function({
    required bool enabled,
    required int threadId,
    required int burstCount,
    required int intervalSeconds,
    required int dailyLimit,
    required String messageTemplate,
    required bool randomizeMessage,
  }) onSave;
  final Future<void> Function(int threadId) onRunOnce;

  @override
  State<_WaterTabPanel> createState() => _WaterTabPanelState();
}

class _WaterTabPanelState extends State<_WaterTabPanel> {
  int _selectedTid = 0;
  int _burst = 1;
  String _unit = 'm';
  bool _randomize = true;
  int _lastPositiveDaily = 50;
  late final TextEditingController _intvCtrl;
  late final TextEditingController _dailyCtrl;
  late final TextEditingController _msgCtrl;
  String? _validationError;

  static (int, String) _splitInterval(int seconds) {
    final s = seconds.clamp(30, 86400);
    if (s % 3600 == 0 && s >= 3600) return (s ~/ 3600, 'h');
    if (s % 60 == 0 && s >= 60) return (s ~/ 60, 'm');
    return (s, 's');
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
    final (iv, u) = _splitInterval(st.intervalSeconds);
    _burst = st.burstCount.clamp(1, st.maxBurstCount);
    _unit = u;
    _randomize = st.randomizeMessage;
    if (st.dailyLimit > 0) _lastPositiveDaily = st.dailyLimit;
    _intvCtrl.text = '$iv';
    _dailyCtrl.text = '${st.dailyLimit}';
    _msgCtrl.text = st.messageTemplate;
    _validationError = null;
  }

  @override
  void initState() {
    super.initState();
    _intvCtrl = TextEditingController();
    _dailyCtrl = TextEditingController();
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
        a.burstCount != b.burstCount ||
        a.intervalSeconds != b.intervalSeconds ||
        a.dailyLimit != b.dailyLimit ||
        a.messageTemplate != b.messageTemplate ||
        a.randomizeMessage != b.randomizeMessage ||
        _allowedChanged(a.allowedThreads, b.allowedThreads);
    if (changed) {
      _syncFromStatus(b);
    }
  }

  @override
  void dispose() {
    _intvCtrl.dispose();
    _dailyCtrl.dispose();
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

  void _submit({bool? enabledOverride}) {
    final st = widget.status;
    if (st == null) return;
    final effectiveTid = _resolveEffectiveTid(st);
    if (_burst < 1 || _burst > st.maxBurstCount) {
      setState(
        () => _validationError = '受河畔 9 连硬规限制，每轮条数须在 1–${st.maxBurstCount} 之间。',
      );
      return;
    }
    final rawVal = int.tryParse(_intvCtrl.text.trim()) ?? 0;
    final mult = _unit == 'h' ? 3600 : (_unit == 'm' ? 60 : 1);
    final intvSec = rawVal * mult;
    if (rawVal <= 0 ||
        intvSec < st.minIntervalSeconds ||
        intvSec > st.maxIntervalSeconds) {
      setState(
        () => _validationError =
            '发帖周期须在 ${st.minIntervalSeconds} 秒至 24 小时之间。',
      );
      return;
    }
    final rawDailyText = _dailyCtrl.text.trim();
    final daily = rawDailyText.isEmpty ? null : int.tryParse(rawDailyText);
    final maxDaily = st.maxDailyLimit;
    if (daily == null || daily < 0 || daily > 9007199254740991) {
      setState(
        () => _validationError = '请输入有效的单日上限整数（显式填 0 表示不限）。',
      );
      return;
    }
    if (maxDaily != null && maxDaily > 0 && (daily == 0 || daily > maxDaily)) {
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
        burstCount: _burst,
        intervalSeconds: intvSec,
        dailyLimit: daily,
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
    final isDailyZero = _dailyCtrl.text.trim() == '0';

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
                      '${st.statusLabel} · 下次 ${_fmtNext(st.nextRunAt)}',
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
              st.dailyLimit == 0
                  ? '${st.todaySentCount} 条 · 不限'
                  : '${st.todaySentCount}/${st.dailyLimit} 条',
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

                // Row 2: Burst count inline stepper (1–9)
                _SettingRow(
                  title: '每轮条数',
                  hint: '9 连硬限',
                  trailing: Container(
                    height: 34,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        _StepButton(
                          icon: Icons.remove_rounded,
                          enabled: !widget.busy && _burst > 1,
                          onTap: () => setState(() => _burst--),
                        ),
                        SizedBox(
                          width: 30,
                          child: Text(
                            '$_burst',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ),
                        _StepButton(
                          icon: Icons.add_rounded,
                          enabled: !widget.busy && _burst < st.maxBurstCount,
                          onTap: () => setState(() => _burst++),
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 3: Interval number + segmented unit (秒 / 分 / 时)
                _SettingRow(
                  title: '发帖周期',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 60,
                        height: 34,
                        child: TextField(
                          controller: _intvCtrl,
                          enabled: !widget.busy,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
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
                                    horizontal: 9,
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

                // Row 4: Daily limit + one-tap 不限 toggle pill
                _SettingRow(
                  title: '单日上限',
                  hint: hasDailyCap ? '上限 ${st.maxDailyLimit}' : '0 为不限',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      SizedBox(
                        width: 78,
                        height: 34,
                        child: TextField(
                          key: const Key('notif_water_daily_input'),
                          controller: _dailyCtrl,
                          enabled: !widget.busy,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          onChanged: (v) {
                            final parsed = int.tryParse(v.trim());
                            if (parsed != null && parsed > 0) {
                              _lastPositiveDaily = parsed;
                            }
                            setState(() {});
                          },
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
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
                      if (!hasDailyCap) ...<Widget>[
                        const SizedBox(width: 6),
                        GestureDetector(
                          key: const Key('tools_water_unlim_toggle'),
                          onTap: widget.busy
                              ? null
                              : () {
                                  setState(() {
                                    if (isDailyZero) {
                                      _dailyCtrl.text =
                                          '${_lastPositiveDaily > 0 ? _lastPositiveDaily : 50}';
                                    } else {
                                      final cur =
                                          int.tryParse(_dailyCtrl.text.trim());
                                      if (cur != null && cur > 0) {
                                        _lastPositiveDaily = cur;
                                      }
                                      _dailyCtrl.text = '0';
                                    }
                                  });
                                },
                          child: Container(
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 11),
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
              '每轮发前实时查原站倒序尾楼严守 9 连硬规 · 连发条间自动冷却 18–24s',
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

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: enabled ? onTap : null,
      child: SizedBox(
        width: 32,
        height: 32,
        child: Icon(
          icon,
          size: 16,
          color: enabled
              ? palette.inkPrimary
              : palette.inkTertiary.withValues(alpha: 0.4),
        ),
      ),
    );
  }
}
