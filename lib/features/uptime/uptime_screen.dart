import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/notifications_keepalive_providers.dart';

const Color _kUpGreen = Color(0xFF00BA7C);
const Color _kUpAmber = Color(0xFFF59E0B);
const Color _kUpRed = Color(0xFFF4212E);

/// X-style system health, crawler success rate, and AI tagging dashboard (`/uptime`).
class UptimeScreen extends ConsumerWidget {
  const UptimeScreen({super.key});

  Color _statusColor(String status, XPalette palette) {
    return switch (status) {
      'operational' || 'ok' => _kUpGreen,
      'degraded' => _kUpAmber,
      'outage' => _kUpRed,
      _ => palette.inkTertiary,
    };
  }

  String _statusLabel(String status) {
    return switch (status) {
      'operational' => '正常',
      'degraded' => '降级',
      'outage' => '异常',
      _ => '未启用',
    };
  }

  String _fmtPct(double? val) => val == null ? '—' : '${val.toStringAsFixed(2)}%';

  String _fmtTime(int ts) {
    if (ts <= 0) return '—';
    final dt =
        DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true).toLocal();
    String p2(int n) => n.toString().padLeft(2, '0');
    return '${p2(dt.month)}-${p2(dt.day)} ${p2(dt.hour)}:${p2(dt.minute)}:${p2(dt.second)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final asyncSnap = ref.watch(uptimeSnapshotProvider);

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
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
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '服务状态',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () async {
                      final url = asyncSnap.valueOrNull?.externalUrl ??
                          'https://uptime.fuckuestc.com/';
                      final uri = Uri.tryParse(url);
                      if (uri != null) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                    child: const Text('外网探针 ↗'),
                  ),
                  IconButton(
                    tooltip: '刷新状态',
                    onPressed: () => ref.invalidate(uptimeSnapshotProvider),
                    icon: Icon(
                      Icons.refresh_rounded,
                      size: 21,
                      color: palette.inkPrimary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: asyncSnap.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(strokeWidth: 2.2),
                ),
                error: (err, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '加载服务状态失败：$err',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.inkSecondary,
                            fontSize: 14,
                          ),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () =>
                              ref.invalidate(uptimeSnapshotProvider),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                ),
                data: (snap) => RefreshIndicator(
                  onRefresh: () async {
                    ref.invalidate(uptimeSnapshotProvider);
                    await ref.read(uptimeSnapshotProvider.future);
                  },
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: <Widget>[
                      // Overall status hero banner
                      _buildBanner(palette, snap),
                      const SizedBox(height: 14),

                      // 4 crisp tabular-nums KPI cards (2x2 on mobile, 4x1 on wide)
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final cols = constraints.maxWidth >= 560 ? 4 : 2;
                          return GridView.count(
                            crossAxisCount: cols,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: cols == 4 ? 1.45 : 1.75,
                            children: <Widget>[
                              _KpiCard(
                                label: '爬虫 24h 成功率',
                                value: _fmtPct(snap.crawlerSuccessRate24h),
                                sub: '${snap.syncRuns24h} 轮同步',
                              ),
                              _KpiCard(
                                label: 'AI 打标 24h 成功率',
                                value: _fmtPct(snap.taggingSuccessRate24h),
                                sub: snap.taggingCoverage200Pct != null
                                    ? '${snap.taggedThreads24h} 帖 · 覆盖 ${snap.taggingCoverage200Pct!.toStringAsFixed(1)}%'
                                    : '${snap.taggedThreads24h} 帖',
                              ),
                              _KpiCard(
                                label: '附件 24h 成功率',
                                value: _fmtPct(snap.attachmentSuccessRate24h),
                                sub: '仅计有效原站附件',
                              ),
                              _KpiCard(
                                label: '全文索引延迟',
                                value: snap.tantivySyncLagRows != null
                                    ? '${snap.tantivySyncLagRows} 行'
                                    : '—',
                                sub: 'Tantivy 实时追平',
                              ),
                            ],
                          );
                        },
                      ),

                      for (final grp in snap.groups) ...<Widget>[
                        const SizedBox(height: 18),
                        Padding(
                          padding: const EdgeInsets.only(left: 2, bottom: 8),
                          child: Text(
                            grp.title,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.inkSecondary,
                            ),
                          ),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            color: palette.surface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: palette.divider),
                          ),
                          child: Column(
                            children: <Widget>[
                              for (var i = 0; i < grp.items.length; i++) ...<Widget>[
                                if (i > 0)
                                  Divider(color: palette.divider, height: 1),
                                _buildComponentRow(palette, grp.items[i]),
                              ],
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBanner(XPalette palette, UptimeSnapshot snap) {
    final c = _statusColor(snap.overallStatus, palette);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: c.withValues(alpha: 0.28),
                  blurRadius: 0,
                  spreadRadius: 3,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  snap.overallLabel,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${snap.operationalCount}/${snap.totalCount} 项正常 · 更新于 ${_fmtTime(snap.generatedAt)}',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: palette.inkSecondary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComponentRow(XPalette palette, UptimeComponentItem item) {
    final c = _statusColor(item.status, palette);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  item.name,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                item.rateLabel,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _statusLabel(item.status),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c,
                  ),
                ),
              ),
            ],
          ),
          if (item.summary.isNotEmpty) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              item.summary,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: palette.inkSecondary,
                fontFeatures: XTheme.tabularFigures,
              ),
            ),
          ],
          if (item.bars.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            SizedBox(
              height: 18,
              child: Row(
                children: <Widget>[
                  for (var i = 0; i < item.bars.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(width: 2.5),
                    Expanded(
                      child: Tooltip(
                        message: item.bars[i].rate != null
                            ? '成功 ${item.bars[i].ok} / 失败 ${item.bars[i].fail} (${item.bars[i].rate!.toStringAsFixed(1)}%)'
                            : '无任务',
                        child: Container(
                          decoration: BoxDecoration(
                            color: item.bars[i].state == 'idle'
                                ? palette.inkTertiary.withValues(alpha: 0.22)
                                : _statusColor(item.bars[i].state, palette),
                            borderRadius: BorderRadius.circular(2.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  '24 小时前',
                  style: TextStyle(fontSize: 10.5, color: palette.inkTertiary),
                ),
                Text(
                  '逐小时状态',
                  style: TextStyle(fontSize: 10.5, color: palette.inkTertiary),
                ),
                Text(
                  '现在',
                  style: TextStyle(fontSize: 10.5, color: palette.inkTertiary),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({
    required this.label,
    required this.value,
    required this.sub,
  });

  final String label;
  final String value;
  final String sub;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: palette.inkTertiary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: palette.inkPrimary,
              fontFeatures: XTheme.tabularFigures,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            sub,
            style: TextStyle(
              fontSize: 11,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
