import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/core.dart';
import '../../../core/network/thread_parity_api.dart';
import '../../../shared/state/app_state.dart';
import '../../../shared/widgets/x_toast.dart';

/// Formats a byte count cleanly for attachment cards.
String formatFileSize(int? bytes) {
  if (bytes == null || bytes <= 0) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// Shared non-image attachment chips used by BOTH OP and Reply floors (BUG-5).
/// Downloads via Client 1 (`ThreadParityApi.downloadAttachmentBytes`) with
/// Bearer auth instead of unauthenticated `launchUrl`.
class ThreadAttachmentChips extends ConsumerStatefulWidget {
  const ThreadAttachmentChips({
    super.key,
    required this.attachments,
  });

  final List<AttachmentItem> attachments;

  @override
  ConsumerState<ThreadAttachmentChips> createState() =>
      _ThreadAttachmentChipsState();
}

class _ThreadAttachmentChipsState extends ConsumerState<ThreadAttachmentChips> {
  final Set<int> _downloadingIds = <int>{};

  static String _sanitizeFileName(String raw, int attachmentId) {
    final base = p.basename(raw.trim()).replaceAll(RegExp(r'[^\w.\-\u4e00-\u9fff]+'), '_');
    if (base.isEmpty || base == '.' || base == '..') {
      return 'attachment_$attachmentId.bin';
    }
    return base;
  }

  static IconData _iconForFile(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (lower.endsWith('.zip') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.7z') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz')) {
      return Icons.folder_zip_outlined;
    }
    if (lower.endsWith('.doc') ||
        lower.endsWith('.docx') ||
        lower.endsWith('.txt') ||
        lower.endsWith('.md')) {
      return Icons.description_outlined;
    }
    if (lower.endsWith('.xls') ||
        lower.endsWith('.xlsx') ||
        lower.endsWith('.csv')) {
      return Icons.table_chart_outlined;
    }
    if (lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.flac') ||
        lower.endsWith('.m4a')) {
      return Icons.audiotrack_outlined;
    }
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.mov')) {
      return Icons.movie_outlined;
    }
    return Icons.attach_file_rounded;
  }

  Future<Directory> _resolveAttachmentDir() async {
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final target = Directory(p.join(dl.path, 'Qingshuihepan'));
        await target.create(recursive: true);
        return target;
      }
    } catch (_) {
      // Fall back to temporary directory below.
    }
    final tmp = await getTemporaryDirectory();
    final target = Directory(p.join(tmp.path, 'qingshuihepan_attachments'));
    await target.create(recursive: true);
    return target;
  }

  Future<void> _downloadAndOpen(AttachmentItem att) async {
    if (_downloadingIds.contains(att.attachmentId)) return;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '演示模式下不下载真实附件：${att.filename}',
          );
      return;
    }

    setState(() => _downloadingIds.add(att.attachmentId));
    try {
      final bytes = await ref
          .read(fuckUestcClientProvider)
          .downloadAttachmentBytes(
            att.attachmentId,
            originalUrl: att.originalUrl,
          );
      final dir = await _resolveAttachmentDir();
      final safeName = _sanitizeFileName(att.filename, att.attachmentId);
      final file = File(p.join(dir.path, '${att.attachmentId}_$safeName'));
      await file.writeAsBytes(bytes, flush: true);

      if (!mounted) return;
      setState(() => _downloadingIds.remove(att.attachmentId));

      final shareService = ref.read(nativeShareServiceProvider);
      ref.read(xToastProvider.notifier).show(
            '附件已下载：$safeName',
            kind: XToastKind.success,
            actionLabel: '打开',
            onAction: () => _openLocalFile(file.path, shareService),
          );
      await _openLocalFile(file.path, shareService);
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _downloadingIds.remove(att.attachmentId));
      ref.read(xToastProvider.notifier).show(
            '附件下载失败：${err.message}',
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _downloadingIds.remove(att.attachmentId));
      ref.read(xToastProvider.notifier).show(
            '附件下载失败，请检查网络连接',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _openLocalFile(
    String filePath,
    NativeShareService shareService,
  ) async {
    try {
      await shareService.revealSavedFile(filePath);
    } catch (_) {
      try {
        await launchUrl(
          Uri.file(filePath),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        // Non-fatal in headless test environments.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.attachments.isEmpty) return const SizedBox.shrink();
    final palette = context.xPalette;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final att in widget.attachments)
          Builder(
            builder: (context) {
              final busy = _downloadingIds.contains(att.attachmentId);
              final label = att.filename.trim().isEmpty
                  ? '附件 #${att.attachmentId}'
                  : att.filename.trim();
              final sizeStr = formatFileSize(att.size);
              return InkWell(
                key: Key('x_attachment_file_${att.attachmentId}'),
                borderRadius: BorderRadius.circular(10),
                onTap: busy ? null : () => _downloadAndOpen(att),
                child: Container(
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
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (busy)
                        SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        )
                      else
                        Icon(
                          _iconForFile(label),
                          size: 16,
                          color: palette.accent,
                        ),
                      const SizedBox(width: 7),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (sizeStr.isNotEmpty) ...<Widget>[
                        const SizedBox(width: 6),
                        Text(
                          sizeStr,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                      const SizedBox(width: 4),
                      Icon(
                        Icons.download_rounded,
                        size: 14,
                        color: palette.inkSecondary,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
