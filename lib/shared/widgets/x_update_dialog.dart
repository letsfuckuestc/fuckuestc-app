import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import 'x_toast.dart';

/// Opens the X-styled in-app update dialog bound live to [appUpdateProvider].
Future<void> showXUpdateDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => const XUpdateDialog(),
  );
}

/// X-styled modal dialog for displaying release notes, streaming download
/// progress, SHA-256 verification status, and native install handoff.
class XUpdateDialog extends ConsumerWidget {
  const XUpdateDialog({super.key});

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    if (bytes >= mb) {
      return '${(bytes / mb).toStringAsFixed(1)} MB';
    }
    if (bytes >= kb) {
      return '${(bytes / kb).toStringAsFixed(0)} KB';
    }
    return '$bytes B';
  }

  Future<void> _openReleasePage(
    BuildContext context,
    WidgetRef ref,
    String rawUrl,
  ) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ref.read(xToastProvider.notifier).show(
            '无法打开外部浏览器，请手动访问 GitHub Releases',
            kind: XToastKind.warning,
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final update = ref.watch(appUpdateProvider);
    final result = update.result;
    final manifest = result?.manifest;
    final asset = result?.recommendedAsset;
    final releaseUrl = (manifest?.releaseUrl.isNotEmpty ?? false)
        ? manifest!.releaseUrl
        : config.githubReleasesPageUrl;
    final isBusy = update.status == AppUpdateStatus.downloading ||
        update.status == AppUpdateStatus.verifying ||
        update.status == AppUpdateStatus.installing;
    final isMandatory = result?.isMandatory ?? false;
    final notes = (manifest?.notes.trim().isNotEmpty ?? false)
        ? manifest!.notes.trim()
        : '包含体验优化与稳定性修复，建议及时更新。';

    return PopScope(
      canPop: !isBusy && !isMandatory,
      child: AlertDialog(
        key: const Key('x_update_dialog'),
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: palette.divider),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
        contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: palette.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.system_update_alt_rounded,
                size: 20,
                color: palette.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          '发现新版本 ${manifest?.tag ?? ''}',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: palette.inkPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isMandatory) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.statusError.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '重要更新',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: palette.statusError,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'v${result?.currentVersion ?? config.appVersion} → v${manifest?.version ?? ''}'
                    '${asset != null && asset.sizeBytes > 0 ? ' · ${_formatBytes(asset.sizeBytes)}' : ''}',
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
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (asset != null) ...<Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.verified_outlined,
                          size: 15,
                          color: asset.hasSha256
                              ? palette.statusConnected
                              : palette.statusWarning,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '${asset.kind.label}'
                            '${asset.url.contains('fuckuestc.com') ? ' · 本机高速分发' : ''}'
                            '${asset.hasSha256 ? ' · SHA-256 校验' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                // Release notes box
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 180),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.divider),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      notes,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                ),

                // Live download & SHA-256 verification progress
                if (update.status == AppUpdateStatus.downloading ||
                    update.status == AppUpdateStatus.verifying ||
                    update.status == AppUpdateStatus.installing) ...<Widget>[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: update.status == AppUpdateStatus.downloading
                          ? update.downloadProgress
                          : null,
                      minHeight: 6,
                      backgroundColor: palette.divider,
                      color: palette.accent,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    switch (update.status) {
                      AppUpdateStatus.downloading => () {
                          final src =
                              (update.downloadSourceLabel ?? '').isNotEmpty
                                  ? '${update.downloadSourceLabel} · '
                                  : '';
                          final speed = update.bytesPerSecond > 0
                              ? ' · ${_formatBytes(update.bytesPerSecond)}/s'
                              : '';
                          if (update.totalBytes > 0) {
                            final pct = ((update.downloadProgress ?? 0) * 100)
                                .toStringAsFixed(0);
                            return '$src正在下载 ${_formatBytes(update.receivedBytes)} / '
                                '${_formatBytes(update.totalBytes)} ($pct%)$speed';
                          }
                          return '$src正在下载 ${_formatBytes(update.receivedBytes)}…$speed';
                        }(),
                      AppUpdateStatus.verifying => '下载完成，正在进行 SHA-256 完整性校验…',
                      AppUpdateStatus.installing => '校验通过，正在拉起系统安装升级…',
                      _ => '',
                    },
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ],

                // Guidance banner (e.g. Android permission / Linux .deb command / ready hint)
                if (update.manualInstruction != null &&
                    update.manualInstruction!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: palette.accent.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          update.manualInstruction!,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: palette.inkPrimary,
                          ),
                        ),
                        if (update.manualCommand != null &&
                            update.manualCommand!.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: palette.divider),
                            ),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: SelectableText(
                                    update.manualCommand!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontFamily: 'monospace',
                                      color: palette.inkPrimary,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '复制安装命令',
                                  visualDensity: VisualDensity.compact,
                                  icon: Icon(
                                    Icons.copy_rounded,
                                    size: 16,
                                    color: palette.accent,
                                  ),
                                  onPressed: () {
                                    unawaited(
                                      Clipboard.setData(
                                        ClipboardData(
                                          text: update.manualCommand!,
                                        ),
                                      ),
                                    );
                                    ref.read(xToastProvider.notifier).show(
                                          '已复制安装命令',
                                          kind: XToastKind.success,
                                        );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                // Error banner
                if (update.errorMessage != null &&
                    update.errorMessage!.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: palette.statusError.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: palette.statusError.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      update.errorMessage!,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.45,
                        color: palette.statusError,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: <Widget>[
          if (update.status == AppUpdateStatus.downloading)
            TextButton(
              onPressed: () =>
                  ref.read(appUpdateProvider.notifier).cancelDownload(),
              child: const Text('取消下载'),
            )
          else ...<Widget>[
            TextButton(
              onPressed: () => _openReleasePage(context, ref, releaseUrl),
              child: const Text('浏览器查看'),
            ),
            if (!isMandatory && !isBusy)
              TextButton(
                onPressed: () async {
                  await ref.read(appUpdateProvider.notifier).skipCurrentUpdate();
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: const Text('跳过此版本'),
              ),
            if (!isMandatory && !isBusy)
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('稍后再说'),
              ),
            if (Platform.isAndroid &&
                update.status == AppUpdateStatus.manualActionRequired &&
                update.downloadedFilePath != null) ...<Widget>[
              OutlinedButton(
                onPressed: () => ref
                    .read(appUpdateProvider.notifier)
                    .openAndroidPermissionSettings(),
                child: const Text('去授权'),
              ),
              FilledButton(
                onPressed: () => ref
                    .read(appUpdateProvider.notifier)
                    .retryInstallDownloaded(),
                child: const Text('立即安装'),
              ),
            ] else if (asset != null && asset.hasSha256 && !isBusy)
              FilledButton(
                key: const Key('x_update_install_btn'),
                onPressed: () => ref
                    .read(appUpdateProvider.notifier)
                    .downloadAndInstall(),
                child: Text(
                  update.downloadedFilePath != null ? '重新安装' : '立即更新',
                ),
              )
            else if (!isBusy)
              FilledButton(
                onPressed: () => _openReleasePage(context, ref, releaseUrl),
                child: const Text('前往下载'),
              ),
          ],
        ],
      ),
    );
  }
}
