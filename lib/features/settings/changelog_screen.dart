import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';

/// Public product changelog viewer backed by B10 `GET /api/changelog`.
class ChangelogScreen extends ConsumerStatefulWidget {
  const ChangelogScreen({super.key});

  @override
  ConsumerState<ChangelogScreen> createState() => _ChangelogScreenState();
}

class _ChangelogScreenState extends ConsumerState<ChangelogScreen> {
  bool _loading = true;
  String? _error;
  List<ChangelogRelease> _releases = const <ChangelogRelease>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (!mounted) return;
      setState(() {
        _releases = const <ChangelogRelease>[
          ChangelogRelease(
            date: '2026-12-29',
            title: '原生客户端全量 Web 对齐与云端河畔绑定升级',
            summary: '支持服务端河畔账号绑定管理、持久化头像/图片缓存面板、收藏夹与阅读历史批量管理、个人资料编辑及偏好设置全量同步。',
            items: <String>[
              '新增云端河畔绑定状态卡与「保存密码到服务端」二次确认闭环，支持在客户端内公开/隐藏、清除密码与解绑。',
              '新增持久化图片与头像磁盘缓存统计与一键清空面板，避免头像与附件反复下载。',
              '收藏夹支持主题/楼层分栏、合法排序、移除撤销、批量操作与 Markdown/JSON 导出；阅读历史支持一键清空与单条标已读。',
            ],
          ),
        ];
        _loading = false;
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() {
        _loading = false;
        _error = '请先登录后查看更新日志。';
      });
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchChangelog();
      if (!mounted) return;
      setState(() {
        _releases = resp.releases;
        _loading = false;
      });
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _error = err.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '加载更新日志失败，请稍后重试。';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        title: const Text('更新日志'),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _buildBody(context, palette),
    );
  }

  Widget _buildBody(BuildContext context, XPalette palette) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.history_edu_outlined,
                size: 40,
                color: palette.inkSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.inkSecondary),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: _load,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_releases.isEmpty) {
      return Center(
        child: Text(
          '暂无公开更新记录',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        itemCount: _releases.length,
        separatorBuilder: (_, __) => const SizedBox(height: 14),
        itemBuilder: (context, index) {
          final rel = _releases[index];
          return _ChangelogReleaseCard(
            release: rel,
            isLatest: index == 0,
          );
        },
      ),
    );
  }
}

class _ChangelogReleaseCard extends StatelessWidget {
  const _ChangelogReleaseCard({
    required this.release,
    required this.isLatest,
  });

  final ChangelogRelease release;
  final bool isLatest;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isLatest
              ? palette.accent.withValues(alpha: 0.45)
              : palette.divider,
        ),
      ),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isLatest
                        ? palette.accentSoft
                        : palette.surfaceSubtle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    release.date.isNotEmpty ? release.date : '近期更新',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isLatest ? palette.accent : palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ),
                if (isLatest) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    '最新',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Text(
              release.title,
              style: TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                height: 1.35,
                color: palette.inkPrimary,
              ),
            ),
            if (release.summary.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                release.summary,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.inkSecondary,
                ),
              ),
            ],
            if (release.items.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Divider(color: palette.divider, height: 1),
              const SizedBox(height: 12),
              for (int i = 0; i < release.items.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 7, right: 8),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: palette.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _InlineCodeText(
                        text: release.items[i],
                        palette: palette,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _InlineCodeText extends StatelessWidget {
  const _InlineCodeText({required this.text, required this.palette});

  final String text;
  final XPalette palette;

  static final RegExp _codeRe = RegExp(r'`([^`\n]+)`');

  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _codeRe.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(1) ?? '',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 12.5,
            color: palette.accent,
            backgroundColor: palette.surfaceSubtle,
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(
      TextSpan(
        style: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: palette.inkPrimary,
        ),
        children: spans,
      ),
    );
  }
}
