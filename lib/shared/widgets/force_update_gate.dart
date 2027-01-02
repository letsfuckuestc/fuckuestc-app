import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../state/force_update_provider.dart';
import 'x_toast.dart';

/// Top-level gate that enforces the server-controlled Force-Update policy on
/// startup, on app resume (throttled), and immediately mid-session when any
/// API call receives HTTP `426 APP_UPDATE_REQUIRED`.
class ForceUpdateGate extends ConsumerStatefulWidget {
  const ForceUpdateGate({
    super.key,
    required this.child,
    this.enableLifecycleChecks = true,
  });

  final Widget child;
  final bool enableLifecycleChecks;

  @override
  ConsumerState<ForceUpdateGate> createState() => _ForceUpdateGateState();
}

class _ForceUpdateGateState extends ConsumerState<ForceUpdateGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Eagerly initialize forceUpdateProvider so FuckUestcClient's HTTP 426
    // callback is always registered even before the first build completes.
    ref.read(forceUpdateProvider);
    if (widget.enableLifecycleChecks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          ref.read(forceUpdateProvider.notifier).checkPolicy(force: true),
        );
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.enableLifecycleChecks) {
      unawaited(ref.read(forceUpdateProvider.notifier).checkPolicy());
    }
  }

  @override
  Widget build(BuildContext context) {
    final forceState = ref.watch(forceUpdateProvider);
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Offstage(
          offstage: forceState.isBlocked,
          child: widget.child,
        ),
        if (forceState.isBlocked)
          Positioned.fill(
            child: PopScope(
              canPop: false,
              child: _ForceUpdateBlockingScreen(forceState: forceState),
            ),
          ),
      ],
    );
  }
}

class _ForceUpdateBlockingScreen extends ConsumerWidget {
  const _ForceUpdateBlockingScreen({
    required this.forceState,
  });

  final ForceUpdateState forceState;

  static String _formatBytes(int bytes) {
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

  Future<void> _openBrowserDownload(
    BuildContext context,
    WidgetRef ref,
    String rawUrl,
  ) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return;
    }
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ref.read(xToastProvider.notifier).show(
            '无法打开外部浏览器，请手动访问下载页升级',
            kind: XToastKind.warning,
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final update = ref.watch(appUpdateProvider);
    final notifier = ref.read(forceUpdateProvider.notifier);
    final policy = forceState.policy ?? AppUpdatePolicy.disabled;

    final isAndroid = !kIsWeb && Platform.isAndroid;
    final isBusy = update.status == AppUpdateStatus.checking ||
        update.status == AppUpdateStatus.downloading ||
        update.status == AppUpdateStatus.verifying ||
        update.status == AppUpdateStatus.installing;

    final latestVersion = policy.latestVersion.isNotEmpty
        ? policy.latestVersion
        : (update.result?.manifest.version ?? '');
    final browserUrl = policy.downloadUrl.isNotEmpty
        ? policy.downloadUrl
        : (policy.releaseUrl.isNotEmpty
            ? policy.releaseUrl
            : config.githubReleasesPageUrl);
    final cutoffDateZh = policy.formattedCutoffDateZh;
    final cutoffHeadline = cutoffDateZh.isNotEmpty
        ? '不允许早于 $cutoffDateZh 发布的版本继续使用'
        : (policy.minVersion.isNotEmpty
            ? '最低要求客户端版本 v${policy.minVersion}'
            : '当前客户端版本已停止支持，请升级至最新版本');
    final versionLine =
        '当前版本 v${notifier.currentVersion}（${notifier.currentBuildDate}）'
        '${latestVersion.isNotEmpty ? '  →  v$latestVersion' : ''}';
    final effectiveError = (update.errorMessage?.isNotEmpty ?? false)
        ? update.errorMessage
        : forceState.checkError;

    return Scaffold(
      key: const Key('force_update_gate_screen'),
      backgroundColor: palette.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: palette.surfaceElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: palette.divider),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: palette.accentSoft,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.system_update_rounded,
                          size: 26,
                          color: palette.accent,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '需要更新客户端',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: palette.statusError.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: palette.statusError.withValues(alpha: 0.28),
                        ),
                      ),
                      child: Text(
                        cutoffHeadline,
                        key: const Key('force_update_cutoff_text'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: palette.statusError,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      versionLine,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                        fontFeatures: XTheme.tabularFigures,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: palette.divider),
                      ),
                      child: Text(
                        policy.effectiveReasonMessage,
                        key: const Key('force_update_reason_text'),
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: palette.inkPrimary,
                        ),
                      ),
                    ),
                    if (update.status == AppUpdateStatus.checking ||
                        update.status == AppUpdateStatus.downloading ||
                        update.status == AppUpdateStatus.verifying ||
                        update.status == AppUpdateStatus.installing) ...<Widget>[
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          key: const Key('force_update_progress_bar'),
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
                          AppUpdateStatus.checking => '正在获取最新版本安装包信息…',
                          AppUpdateStatus.downloading => () {
                              final src =
                                  (update.downloadSourceLabel ?? '').isNotEmpty
                                      ? '${update.downloadSourceLabel} · '
                                      : '';
                              final speed = update.bytesPerSecond > 0
                                  ? ' · ${_formatBytes(update.bytesPerSecond)}/s'
                                  : '';
                              if (update.totalBytes > 0) {
                                final pct =
                                    ((update.downloadProgress ?? 0) * 100)
                                        .toStringAsFixed(0);
                                return '$src正在下载 ${_formatBytes(update.receivedBytes)} / '
                                    '${_formatBytes(update.totalBytes)} ($pct%)$speed';
                              }
                              return '$src正在下载 ${_formatBytes(update.receivedBytes)}…$speed';
                            }(),
                          AppUpdateStatus.verifying =>
                            '下载完成，正在进行 SHA-256 完整性校验…',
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
                    if (update.manualInstruction != null &&
                        update.manualInstruction!.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: palette.accentSoft,
                          borderRadius: BorderRadius.circular(12),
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
                    if (effectiveError != null &&
                        effectiveError.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: palette.statusError.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: palette.statusError.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          effectiveError,
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.45,
                            color: palette.statusError,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    if (update.status == AppUpdateStatus.downloading)
                      OutlinedButton.icon(
                        key: const Key('force_update_cancel_btn'),
                        onPressed: () => ref
                            .read(appUpdateProvider.notifier)
                            .cancelDownload(),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        label: const Text('取消下载'),
                      )
                    else if (isAndroid &&
                        update.status == AppUpdateStatus.manualActionRequired &&
                        update.downloadedFilePath != null)
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => ref
                                  .read(appUpdateProvider.notifier)
                                  .openAndroidPermissionSettings(),
                              child: const Text('去授权'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              key: const Key('force_update_download_btn'),
                              onPressed: () => ref
                                  .read(appUpdateProvider.notifier)
                                  .retryInstallDownloaded(),
                              child: const Text('立即安装'),
                            ),
                          ),
                        ],
                      )
                    else
                      FilledButton.icon(
                        key: const Key('force_update_download_btn'),
                        onPressed: isBusy
                            ? null
                            : () => unawaited(
                                  ref
                                      .read(appUpdateProvider.notifier)
                                      .downloadAndInstallForForceUpdate(
                                        policy: policy,
                                      ),
                                ),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(
                          update.downloadedFilePath != null
                              ? '重新安装更新'
                              : '立即下载并更新',
                        ),
                      ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('force_update_recheck_btn'),
                            onPressed: (forceState.isChecking || isBusy)
                                ? null
                                : () => unawaited(
                                      ref
                                          .read(forceUpdateProvider.notifier)
                                          .checkPolicy(force: true),
                                    ),
                            icon: forceState.isChecking
                                ? SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: palette.accent,
                                    ),
                                  )
                                : const Icon(Icons.refresh_rounded, size: 16),
                            label: Text(
                              forceState.isChecking ? '检查中…' : '重新检查',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextButton.icon(
                            key: const Key('force_update_browser_btn'),
                            onPressed: () => _openBrowserDownload(
                              context,
                              ref,
                              browserUrl,
                            ),
                            icon: const Icon(Icons.open_in_new_rounded, size: 16),
                            label: const Text('浏览器下载'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
