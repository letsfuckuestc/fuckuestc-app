import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../core/network/thread_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_toast.dart';

/// Built-in emoji fallback catalog when offline or before `GET /api/emojis` responds.
const List<EmojiItem> kDefaultFallbackEmojis = <EmojiItem>[
  EmojiItem(key: 'u-joy', kind: 'unicode', id: '😂', code: '😂', label: '笑哭'),
  EmojiItem(key: 'u-sweat', kind: 'unicode', id: '😅', code: '😅', label: '流汗'),
  EmojiItem(key: 'u-thumbs', kind: 'unicode', id: '👍', code: '👍', label: '赞'),
  EmojiItem(key: 'u-fire', kind: 'unicode', id: '🔥', code: '🔥', label: '火'),
  EmojiItem(key: 'u-heart', kind: 'unicode', id: '❤️', code: '❤️', label: '爱心'),
  EmojiItem(key: 'u-think', kind: 'unicode', id: '🤔', code: '🤔', label: '思考'),
  EmojiItem(key: 'u-sob', kind: 'unicode', id: '😭', code: '😭', label: '大哭'),
  EmojiItem(key: 'u-tada', kind: 'unicode', id: '🎉', code: '🎉', label: '庆祝'),
  EmojiItem(key: 'u-eyes', kind: 'unicode', id: '👀', code: '👀', label: '围观'),
  EmojiItem(key: 'u-pray', kind: 'unicode', id: '🙏', code: '🙏', label: '感谢'),
  EmojiItem(key: 'u-cool', kind: 'unicode', id: '😎', code: '😎', label: '墨镜'),
  EmojiItem(key: 'u-handshake', kind: 'unicode', id: '🤝', code: '🤝', label: '赞同'),
  EmojiItem(key: 'a-1', kind: 'a', id: '1', code: '[a:1]', label: '阿鲁1', group: '阿鲁经典'),
  EmojiItem(key: 'a-2', kind: 'a', id: '2', code: '[a:2]', label: '阿鲁2', group: '阿鲁经典'),
  EmojiItem(key: 'a-3', kind: 'a', id: '3', code: '[a:3]', label: '阿鲁3', group: '阿鲁经典'),
  EmojiItem(key: 'a-5', kind: 'a', id: '5', code: '[a:5]', label: '阿鲁5', group: '阿鲁经典'),
  EmojiItem(key: 'a-8', kind: 'a', id: '8', code: '[a:8]', label: '阿鲁8', group: '阿鲁经典'),
  EmojiItem(key: 'a-12', kind: 'a', id: '12', code: '[a:12]', label: '阿鲁12', group: '阿鲁经典'),
  EmojiItem(key: 'a-15', kind: 'a', id: '15', code: '[a:15]', label: '阿鲁15', group: '阿鲁经典'),
  EmojiItem(key: 'a-20', kind: 'a', id: '20', code: '[a:20]', label: '阿鲁20', group: '阿鲁经典'),
  EmojiItem(key: 's-1', kind: 's', id: '1', code: '[s:1]', label: '河畔1', group: '新版表情'),
  EmojiItem(key: 's-2', kind: 's', id: '2', code: '[s:2]', label: '河畔2', group: '新版表情'),
  EmojiItem(key: 's-3', kind: 's', id: '3', code: '[s:3]', label: '河畔3', group: '新版表情'),
  EmojiItem(key: 's-5', kind: 's', id: '5', code: '[s:5]', label: '河畔5', group: '新版表情'),
  EmojiItem(key: 's-8', kind: 's', id: '8', code: '[s:8]', label: '河畔8', group: '新版表情'),
  EmojiItem(key: 's-10', kind: 's', id: '10', code: '[s:10]', label: '河畔10', group: '新版表情'),
];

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

/// Compact collapsible Topic Map strip placed below OP post.
/// Gracefully hides when `topicMap` is absent or empty.
class ThreadTopicMapBar extends StatefulWidget {
  const ThreadTopicMapBar({
    super.key,
    required this.topicMap,
    this.timelineMeta,
    required this.replyCount,
    required this.onSelectAuthor,
    required this.onJumpFloor,
    required this.onToggleHasImages,
  });

  final ThreadTopicMap topicMap;
  final ThreadTimelineMeta? timelineMeta;
  final int replyCount;
  final void Function(int authorId, String authorName) onSelectAuthor;
  final void Function(int floor) onJumpFloor;
  final VoidCallback onToggleHasImages;

  @override
  State<ThreadTopicMapBar> createState() => _ThreadTopicMapBarState();
}

class _ThreadTopicMapBarState extends State<ThreadTopicMapBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final map = widget.topicMap;
    if (!map.hasContent) return const SizedBox.shrink();
    final palette = context.xPalette;
    final topParticipants = map.participants.take(4).toList(growable: false);

    return Container(
      key: const Key('x_thread_topic_map'),
      decoration: BoxDecoration(
        color: palette.surfaceElevated.withValues(alpha: 0.55),
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.hub_outlined,
                    size: 15,
                    color: palette.inkSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        if (map.participantCount > 0)
                          _TopicMetric(
                            value: '${map.participantCount}',
                            label: '参与',
                          ),
                        _TopicMetric(
                          value: '${widget.replyCount}',
                          label: '回复',
                        ),
                        if (map.imageCount > 0)
                          _TopicMetric(
                            value: '${map.imageCount}',
                            label: '图',
                          ),
                      ],
                    ),
                  ),
                  if (topParticipants.isNotEmpty) ...<Widget>[
                    SizedBox(
                      height: 22,
                      width: 22.0 + (topParticipants.length - 1) * 14.0,
                      child: Stack(
                        children: <Widget>[
                          for (var i = 0; i < topParticipants.length; i++)
                            Positioned(
                              left: i * 14.0,
                              child: XAvatar(
                                name: topParticipants[i].author,
                                authorId: topParticipants[i].authorId,
                                avatarUrl: topParticipants[i].avatarUrl,
                                size: 20,
                                borderWidth: 1,
                                borderColor: palette.surface,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: palette.inkSecondary,
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: xMotionDuration(context, kFastDuration),
            curve: kEaseOut,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (map.participants.isNotEmpty) ...<Widget>[
                          Text(
                            '活跃参与者（点击只看 TA）',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final pItem in map.participants.take(12))
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: XAvatar(
                                    name: pItem.author,
                                    authorId: pItem.authorId,
                                    avatarUrl: pItem.avatarUrl,
                                    size: 18,
                                  ),
                                  label: Text(
                                    '${pItem.author} · ${pItem.postCount}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontFeatures: XTheme.tabularFigures,
                                    ),
                                  ),
                                  onPressed: pItem.authorId != null &&
                                          pItem.authorId! > 0
                                      ? () => widget.onSelectAuthor(
                                            pItem.authorId!,
                                            pItem.author,
                                          )
                                      : (pItem.firstSeq != null
                                          ? () =>
                                              widget.onJumpFloor(pItem.firstSeq!)
                                          : null),
                                ),
                            ],
                          ),
                        ],
                        if (map.hotFloors.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 10),
                          Text(
                            '热门楼层',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final floor in map.hotFloors.take(8))
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: Icon(
                                    Icons.local_fire_department_rounded,
                                    size: 14,
                                    color: palette.actionLike,
                                  ),
                                  label: Text(
                                    '#$floor楼',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontFeatures: XTheme.tabularFigures,
                                    ),
                                  ),
                                  onPressed: () => widget.onJumpFloor(floor),
                                ),
                              if (map.imageCount > 0)
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  avatar: Icon(
                                    Icons.photo_library_outlined,
                                    size: 14,
                                    color: palette.accent,
                                  ),
                                  label: Text(
                                    '查看 ${map.imageCount} 张图',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  onPressed: widget.onToggleHasImages,
                                ),
                            ],
                          ),
                        ],
                        if (widget.timelineMeta != null &&
                            widget.timelineMeta!.dateAnchors.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 10),
                          Text(
                            '时间轴锚点',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: <Widget>[
                              for (final anchor
                                  in widget.timelineMeta!.dateAnchors.take(6))
                                ActionChip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(
                                    '${formatShortDate(anchor.postedAt)} · #${anchor.floor}楼',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontFeatures: XTheme.tabularFigures,
                                    ),
                                  ),
                                  onPressed: () =>
                                      widget.onJumpFloor(anchor.floor),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _TopicMetric extends StatelessWidget {
  const _TopicMetric({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: palette.inkPrimary,
            fontFeatures: XTheme.tabularFigures,
          ),
        ),
        const SizedBox(width: 2),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: palette.inkSecondary,
          ),
        ),
      ],
    );
  }
}

/// Formats epoch seconds into `YYYY-MM-DD`.
String formatShortDate(int? epochSeconds) {
  if (epochSeconds == null || epochSeconds <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// In-thread search bar supporting both instant current-page highlighting +
/// prev/next jump AND full-thread `/api/search?thread_id=` remote search hits.
class ThreadSearchBar extends StatelessWidget {
  const ThreadSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.localMatchCount,
    required this.activeMatchIndex,
    required this.searchingRemote,
    required this.remoteHits,
    this.hasMoreRemote = false,
    this.onLoadMoreRemote,
    required this.onQueryChanged,
    required this.onSearchRemote,
    required this.onPrevMatch,
    required this.onNextMatch,
    required this.onHitTap,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final int localMatchCount;
  final int activeMatchIndex;
  final bool searchingRemote;
  final List<SearchHit> remoteHits;
  final bool hasMoreRemote;
  final VoidCallback? onLoadMoreRemote;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onSearchRemote;
  final VoidCallback onPrevMatch;
  final VoidCallback onNextMatch;
  final void Function(SearchHit hit) onHitTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final hasQuery = controller.text.trim().isNotEmpty;

    return Container(
      key: const Key('x_thread_search_bar'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              children: <Widget>[
                Icon(Icons.search_rounded, size: 18, color: palette.inkSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('x_thread_search_field'),
                    controller: controller,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.search,
                    onChanged: onQueryChanged,
                    onSubmitted: (_) => onSearchRemote(),
                    style: TextStyle(fontSize: 14, color: palette.inkPrimary),
                    decoration: InputDecoration(
                      hintText: '搜索帖内内容（回车搜全帖）',
                      hintStyle: TextStyle(
                        fontSize: 13.5,
                        color: palette.inkSecondary,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    ),
                  ),
                ),
                if (hasQuery && localMatchCount > 0) ...<Widget>[
                  Text(
                    '${activeMatchIndex + 1}/$localMatchCount',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  IconButton(
                    tooltip: '上一处匹配',
                    visualDensity: VisualDensity.compact,
                    onPressed: onPrevMatch,
                    icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 19),
                  ),
                  IconButton(
                    tooltip: '下一处匹配',
                    visualDensity: VisualDensity.compact,
                    onPressed: onNextMatch,
                    icon:
                        const Icon(Icons.keyboard_arrow_down_rounded, size: 19),
                  ),
                ],
                if (hasQuery)
                  TextButton(
                    onPressed: searchingRemote ? null : onSearchRemote,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: searchingRemote
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('搜全帖'),
                  ),
                IconButton(
                  tooltip: '关闭帖内搜索',
                  visualDensity: VisualDensity.compact,
                  onPressed: onClose,
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
              ],
            ),
          ),
          if (remoteHits.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 200),
              child: Container(
                decoration: BoxDecoration(
                  color: palette.surfaceElevated,
                  border: Border(top: BorderSide(color: palette.divider)),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: remoteHits.length + (hasMoreRemote ? 1 : 0),
                  separatorBuilder: (_, __) =>
                      Divider(color: palette.divider, height: 1),
                  itemBuilder: (context, index) {
                    if (index >= remoteHits.length) {
                      return Center(
                        child: TextButton(
                          onPressed: searchingRemote ? null : onLoadMoreRemote,
                          child: Text(
                            searchingRemote ? '正在加载更多…' : '加载更多匹配楼层',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                      );
                    }
                    final hit = remoteHits[index];
                    return InkWell(
                      onTap: () => onHitTap(hit),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Text(
                                  hit.author.isEmpty ? '匿名用户' : hit.author,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.inkPrimary,
                                  ),
                                ),
                                if (hit.sequenceNo != null) ...<Widget>[
                                  const SizedBox(width: 6),
                                  Text(
                                    '#${hit.sequenceNo}楼',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: palette.accent,
                                      fontFeatures: XTheme.tabularFigures,
                                    ),
                                  ),
                                ],
                                const Spacer(),
                                if (hit.postedAt != null)
                                  Text(
                                    formatRelativeTime(hit.postedAt),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: palette.inkTertiary,
                                    ),
                                  ),
                              ],
                            ),
                            if (hit.snippet.isNotEmpty) ...<Widget>[
                              const SizedBox(height: 3),
                              Text(
                                hit.snippet.replaceAll(RegExp(r'<[^>]+>'), ''),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.inkSecondary,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Result returned by [showThreadJumpDialog].
@immutable
class ThreadJumpRequest {
  const ThreadJumpRequest({this.floor, this.date});

  final int? floor;
  final String? date;
}

/// Opens a compact `#楼层 / YYYY-MM-DD` jump dialog supporting both floor
/// numbers and dates (with optional timeline date anchor shortcuts).
Future<ThreadJumpRequest?> showThreadJumpDialog(
  BuildContext context, {
  required int totalPosts,
  ThreadTimelineMeta? timelineMeta,
}) {
  return showDialog<ThreadJumpRequest>(
    context: context,
    builder: (ctx) => _ThreadJumpDialogBody(
      totalPosts: totalPosts,
      timelineMeta: timelineMeta,
    ),
  );
}

class _ThreadJumpDialogBody extends StatefulWidget {
  const _ThreadJumpDialogBody({
    required this.totalPosts,
    this.timelineMeta,
  });

  final int totalPosts;
  final ThreadTimelineMeta? timelineMeta;

  @override
  State<_ThreadJumpDialogBody> createState() => _ThreadJumpDialogBodyState();
}

class _ThreadJumpDialogBodyState extends State<_ThreadJumpDialogBody> {
  final TextEditingController _inputController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _inputController.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _inputController.text.trim();
    if (raw.isEmpty) {
      setState(() => _validationError = '请输入楼层号（如 42）或日期（如 2026-12-29）');
      return;
    }
    final cleanedFloor = raw.replaceFirst(RegExp(r'^[#第]\s*'), '').replaceFirst(RegExp(r'\s*楼$'), '');
    final floorNum = int.tryParse(cleanedFloor);
    if (floorNum != null && floorNum > 0) {
      Navigator.of(context).pop(ThreadJumpRequest(floor: floorNum));
      return;
    }
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) {
      Navigator.of(context).pop(ThreadJumpRequest(date: raw));
      return;
    }
    setState(() => _validationError = '格式不支持：请输入正整数楼层或 YYYY-MM-DD 日期');
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final firstTs = widget.timelineMeta?.firstPostedAt;
    final lastTs = widget.timelineMeta?.lastPostedAt;
    final firstDate = firstTs != null && firstTs > 0
        ? DateTime.fromMillisecondsSinceEpoch(firstTs * 1000)
        : DateTime(2007);
    final lastDate = lastTs != null && lastTs > 0
        ? DateTime.fromMillisecondsSinceEpoch(lastTs * 1000)
        : now;
    final initial = lastDate.isBefore(firstDate) ? firstDate : lastDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate.isBefore(DateTime(2005)) ? DateTime(2005) : firstDate,
      lastDate: now.isAfter(lastDate) ? now : lastDate,
    );
    if (picked == null || !mounted) return;
    final formatted =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    Navigator.of(context).pop(ThreadJumpRequest(date: formatted));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final anchors = widget.timelineMeta?.dateAnchors ?? const <ThreadTimelineAnchor>[];

    return AlertDialog(
      title: const Text('快速跳楼 / 按日期定位'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              key: const Key('x_thread_jump_input'),
              controller: _inputController,
              autofocus: true,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: '输入 #楼层（1~${widget.totalPosts > 0 ? widget.totalPosts : 999}）或 YYYY-MM-DD',
                errorText: _validationError,
                suffixIcon: IconButton(
                  tooltip: '选择日期',
                  onPressed: _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined, size: 18),
                ),
              ),
            ),
            if (anchors.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                '快捷时间锚点',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final anchor in anchors.take(6))
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${formatShortDate(anchor.postedAt)} (#${anchor.floor}楼)',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: () => Navigator.of(context).pop(
                        ThreadJumpRequest(floor: anchor.floor),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('x_thread_jump_confirm_btn'),
          onPressed: _submit,
          child: const Text('跳转'),
        ),
      ],
    );
  }
}

/// Bottom sheet showing a floor's edit revision history via
/// `GET /api/thread/<tid>/revisions?pid=...`.
Future<void> showPostRevisionsSheet(
  BuildContext context, {
  required int threadId,
  required PostItem post,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.xPalette.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _PostRevisionsSheetBody(
      threadId: threadId,
      post: post,
    ),
  );
}

class _PostRevisionsSheetBody extends ConsumerStatefulWidget {
  const _PostRevisionsSheetBody({
    required this.threadId,
    required this.post,
  });

  final int threadId;
  final PostItem post;

  @override
  ConsumerState<_PostRevisionsSheetBody> createState() =>
      _PostRevisionsSheetBodyState();
}

class _PostRevisionsSheetBodyState
    extends ConsumerState<_PostRevisionsSheetBody> {
  bool _loading = true;
  String? _error;
  PostRevisionsResponse? _data;
  PostRevisionItem? _selected;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({String? revId}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchPostRevisions(
            widget.threadId,
            pid: widget.post.sourcePostId,
            revId: revId,
          );
      if (!mounted) return;
      setState(() {
        if (revId == null) {
          _data = resp;
        }
        _selected = resp.activeRevision ??
            (resp.revisions.isNotEmpty ? resp.revisions.first : null);
        _loading = false;
      });
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = err.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载编辑历史失败，请稍后重试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final data = _data;
    final selected = _selected;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.82,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  '#${widget.post.sequenceNo}楼 编辑历史',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: palette.inkPrimary,
                  ),
                ),
                if (data != null) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    '共 ${data.total} 个历史版本',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ],
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_loading && data == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_error != null && data == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    _error!,
                    style: TextStyle(color: palette.inkSecondary),
                  ),
                ),
              )
            else if (data == null || data.total == 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    '该楼层暂无已归档的历史修改记录',
                    style: TextStyle(color: palette.inkSecondary),
                  ),
                ),
              )
            else ...<Widget>[
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    ChoiceChip(
                      label: const Text('当前归档'),
                      selected: selected?.isCurrent == true,
                      onSelected: (_) => _load(revId: 'current'),
                    ),
                    const SizedBox(width: 6),
                    for (final rev in data.revisions) ...<Widget>[
                      ChoiceChip(
                        label: Text(
                          rev.optionLabel.isNotEmpty
                              ? rev.optionLabel
                              : '${rev.supersededAtDisplay} · ${rev.changeKindLabel}',
                        ),
                        selected: selected?.key == rev.key,
                        onSelected: (_) => _load(
                          revId: rev.revisionId != null
                              ? '${rev.revisionId}'
                              : null,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.divider),
                    ),
                    child: _loading
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(18),
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : SelectionArea(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                if ((selected?.metaText ?? '').isNotEmpty) ...<Widget>[
                                  Text(
                                    selected!.metaText,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: palette.inkSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                Text(
                                  (selected?.bodyText ?? '').isNotEmpty
                                      ? selected!.bodyText
                                      : ((selected?.diffText ?? '').isNotEmpty
                                          ? selected!.diffText
                                          : '（该版本无纯文本内容）'),
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.55,
                                    color: palette.inkPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Collapsible single-line placeholder for floors authored by a muted user (B5).
class ThreadMutedFloorPlaceholder extends StatelessWidget {
  const ThreadMutedFloorPlaceholder({
    super.key,
    required this.post,
    required this.onExpand,
  });

  final PostItem post;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      key: Key('x_muted_floor_${post.sourcePostId}'),
      onTap: onExpand,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        decoration: BoxDecoration(
          color: palette.surfaceElevated.withValues(alpha: 0.45),
          border: Border(bottom: BorderSide(color: palette.divider)),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.visibility_off_outlined,
              size: 16,
              color: palette.inkTertiary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已折叠屏蔽作者 ${post.author.isEmpty ? '匿名用户' : '@${post.author}'} 的回复 · #${post.sequenceNo}楼',
                style: TextStyle(
                  fontSize: 12.5,
                  color: palette.inkSecondary,
                  fontFeatures: XTheme.tabularFigures,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '展开',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: palette.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Enhanced X Borderless Sticky Bottom Reply Bar featuring:
/// - Clean `1px` top divider ONLY (preserves `InputBorder.none`, `filled: false`)
/// - Clear send-channel badge (`本机直连` vs `云端河畔代发` vs `未绑定河畔`)
/// - Quick-format BBCode buttons (`加粗` / `引用` / `代码块` / `链接`)
/// - Collapsible Emoji Picker fetching B6 `GET /api/emojis` with built-in fallback
/// - Secret-forum anonymous toggle & `Ctrl+Enter` / `Cmd+Enter` submit
class ThreadReplyComposer extends ConsumerStatefulWidget {
  const ThreadReplyComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.userName,
    this.userUid,
    this.avatarUrl,
    this.replyTarget,
    required this.allowAnonymous,
    required this.isAnonymous,
    required this.sending,
    required this.hasDirectSession,
    required this.hasCloudRelay,
    this.expanded = false,
    required this.onExpand,
    required this.onCollapse,
    this.onEmojiPanelChanged,
    required this.onClearReplyTarget,
    required this.onToggleAnonymous,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String userName;
  final int? userUid;
  final String? avatarUrl;
  final PostItem? replyTarget;
  final bool allowAnonymous;
  final bool isAnonymous;
  final bool sending;
  final bool hasDirectSession;
  final bool hasCloudRelay;

  /// When `false` (default reading state), renders a slim single-line X pill
  /// with NO live [TextField] mounted so Android IME / focus restoration /
  /// Lightbox dismissal / closing search can NEVER spuriously pop open input.
  final bool expanded;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final ValueChanged<bool>? onEmojiPanelChanged;
  final VoidCallback onClearReplyTarget;
  final ValueChanged<bool> onToggleAnonymous;
  final VoidCallback onSubmit;

  @override
  ConsumerState<ThreadReplyComposer> createState() =>
      _ThreadReplyComposerState();
}

class _ThreadReplyComposerState extends ConsumerState<ThreadReplyComposer> {
  bool _showEmojiPanel = false;
  bool _loadingEmojis = false;
  String _selectedEmojiCategory = 'all';
  List<EmojiItem> _emojis = kDefaultFallbackEmojis;
  List<(String, String)> _emojiCategories = const <(String, String)>[];
  bool _loadedEmojis = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onReplyFocusChanged);
  }

  @override
  void didUpdateWidget(covariant ThreadReplyComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onReplyFocusChanged);
      widget.focusNode.addListener(_onReplyFocusChanged);
    }
    if (oldWidget.expanded && !widget.expanded && _showEmojiPanel) {
      _showEmojiPanel = false;
      widget.onEmojiPanelChanged?.call(false);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onReplyFocusChanged);
    super.dispose();
  }

  void _onReplyFocusChanged() {
    if (widget.focusNode.hasFocus && _showEmojiPanel) {
      setState(() => _showEmojiPanel = false);
      widget.onEmojiPanelChanged?.call(false);
    }
  }

  void _toggleEmojiPanel() {
    final next = !_showEmojiPanel;
    setState(() => _showEmojiPanel = next);
    widget.onEmojiPanelChanged?.call(next);
    if (next) {
      widget.focusNode.unfocus();
      if (!_loadedEmojis) {
        unawaited(_loadEmojis());
      }
    } else if (widget.expanded) {
      widget.focusNode.requestFocus();
    }
  }

  Future<void> _loadEmojis() async {
    _loadedEmojis = true;
    // Always prefer the built-in offline emoji pack (zero network, zero cache).
    await BundledEmojiRegistry.instance.ensureLoaded();
    final bundled = BundledEmojiRegistry.instance.entries;
    if (bundled.isNotEmpty) {
      if (!mounted) return;
      final items = <EmojiItem>[
        ...kDefaultFallbackEmojis.where((e) => e.isUnicode),
        for (final b in bundled)
          EmojiItem(
            key: b.key,
            kind: b.prefix,
            id: '${b.code}',
            code: b.token,
            label: b.categoryLabel,
            group: b.category.isEmpty ? b.prefix : b.category,
          ),
      ];
      setState(() {
        _emojis = items;
        _emojiCategories = BundledEmojiRegistry.instance.categories;
        _loadingEmojis = false;
      });
      return;
    }

    // Fallback to remote catalog ONLY when bundled assets are unavailable (e.g. headless tests).
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode || !session.isAuthenticated) {
      return;
    }
    setState(() => _loadingEmojis = true);
    try {
      final fetched = await ref.read(fuckUestcClientProvider).fetchEmojis();
      if (!mounted) return;
      if (fetched.isNotEmpty) {
        final merged = <EmojiItem>[
          ...kDefaultFallbackEmojis.where((e) => e.isUnicode),
          ...fetched,
        ];
        setState(() {
          _emojis = merged;
          _loadingEmojis = false;
        });
      } else {
        setState(() => _loadingEmojis = false);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingEmojis = false);
    }
  }

  List<EmojiItem> get _filteredEmojis {
    if (_selectedEmojiCategory == 'all') return _emojis;
    if (_selectedEmojiCategory == 'unicode') {
      return _emojis.where((e) => e.isUnicode).toList(growable: false);
    }
    return _emojis
        .where((e) => !e.isUnicode && e.group == _selectedEmojiCategory)
        .toList(growable: false);
  }

  void _insertText(String prefix, [String suffix = '']) {
    final ctrl = widget.controller;
    final text = ctrl.text;
    final sel = ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final selected = text.substring(start, end);
    final replacement = '$prefix$selected$suffix';
    final nextText = text.replaceRange(start, end, replacement);
    final cursorOffset = selected.isEmpty
        ? start + prefix.length
        : start + replacement.length;
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
    if (widget.expanded && !_showEmojiPanel) {
      widget.focusNode.requestFocus();
    }
  }

  Widget _buildChannelBadge(
    BuildContext context, {
    required Color channelColor,
    required IconData channelIcon,
    required String channelLabel,
  }) {
    return InkWell(
      key: const Key('x_reply_channel_badge'),
      borderRadius: BorderRadius.circular(999),
      onTap: (!widget.hasDirectSession && !widget.hasCloudRelay)
          ? () => context.push('/hepan-connect')
          : null,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: channelColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(channelIcon, size: 12.5, color: channelColor),
            const SizedBox(width: 4),
            Text(
              channelLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: channelColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);

    final (Color channelColor, IconData channelIcon, String channelLabel) =
        widget.hasDirectSession
            ? (palette.statusConnected, Icons.bolt_rounded, '本机直连')
            : widget.hasCloudRelay
                ? (palette.accent, Icons.cloud_done_outlined, '云端河畔代发')
                : (palette.statusWarning, Icons.link_off_rounded, '未绑定河畔');

    final channelBadge = _buildChannelBadge(
      context,
      channelColor: channelColor,
      channelIcon: channelIcon,
      channelLabel: channelLabel,
    );

    // Collapsed reading-mode X pill: zero mounted TextField -> immune to
    // spurious Android IME popups, focus restoration, and thumb scroll touches.
    if (!widget.expanded) {
      return Container(
        key: const Key('x_borderless_reply_bar'),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border(top: BorderSide(color: palette.divider)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
            child: Row(
              children: <Widget>[
                XAvatar(
                  name: widget.userName,
                  authorId: widget.userUid,
                  avatarUrl: widget.avatarUrl,
                  size: 28,
                  isAnonymous: widget.allowAnonymous && widget.isAnonymous,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: widget.controller,
                    builder: (context, value, _) {
                      final draft = value.text.trim();
                      final hasDraft = draft.isNotEmpty;
                      final targetPrefix = widget.replyTarget != null
                          ? '回复 @${widget.replyTarget!.author} · '
                          : '';
                      final pillLabel = hasDraft
                          ? '$targetPrefix草稿：$draft'
                          : (widget.replyTarget != null
                              ? '回复 @${widget.replyTarget!.author} (#${widget.replyTarget!.sequenceNo}楼)'
                              : '发布你的回复');
                      return MouseRegion(
                        cursor: SystemMouseCursors.text,
                        child: GestureDetector(
                          key: const Key('x_reply_collapsed_trigger'),
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onExpand,
                          child: Container(
                            height: 36,
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: palette.surfaceElevated,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: hasDraft
                                    ? palette.accent.withValues(alpha: 0.45)
                                    : palette.divider,
                              ),
                            ),
                            child: Text(
                              pillLabel,
                              style: TextStyle(
                                fontSize: 14,
                                color: hasDraft
                                    ? palette.inkPrimary
                                    : palette.inkSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                channelBadge,
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('x_borderless_reply_bar'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 7, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Quote pill + Anonymous toggle
              AnimatedSize(
                duration: xMotionDuration(context, kFastDuration),
                curve: kEaseOut,
                alignment: Alignment.topLeft,
                child: (widget.replyTarget != null || widget.allowAnonymous)
                    ? Padding(
                        padding: const EdgeInsets.only(left: 42, bottom: 6),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            if (widget.replyTarget != null)
                              Container(
                                key: const Key('x_reply_quote_pill'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      '回复 @${widget.replyTarget!.author} · #${widget.replyTarget!.sequenceNo}楼',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: palette.accent,
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    GestureDetector(
                                      onTap: widget.onClearReplyTarget,
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (widget.allowAnonymous)
                              FilterChip(
                                label: const Text('匿名发布'),
                                selected: widget.isAnonymous,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: widget.isAnonymous
                                      ? palette.accent
                                      : palette.inkSecondary,
                                ),
                                selectedColor: palette.accentSoft,
                                onSelected: widget.onToggleAnonymous,
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Main borderless compose row
              CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): widget.onSubmit,
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    meta: true,
                  ): widget.onSubmit,
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: XAvatar(
                        name: widget.userName,
                        authorId: widget.userUid,
                        avatarUrl: widget.avatarUrl,
                        size: 32,
                        isAnonymous:
                            widget.allowAnonymous && widget.isAnonymous,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        key: const Key('x_borderless_reply_field'),
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.newline,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.4,
                          color: palette.inkPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: '发布你的回复',
                          hintStyle: TextStyle(
                            fontSize: 15,
                            color: palette.inkSecondary,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: widget.controller,
                      builder: (context, value, _) {
                        final canSend =
                            value.text.trim().isNotEmpty && !widget.sending;
                        return FilledButton(
                          key: const Key('x_reply_submit_button'),
                          onPressed: canSend ? widget.onSubmit : null,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            minimumSize: const Size(64, 34),
                          ),
                          child: widget.sending
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: palette.onAccent,
                                  ),
                                )
                              : const Text('回复'),
                        );
                      },
                    ),
                  ],
                ),
              ),

              // Compact formatting toolbar + send-channel badge
              // Aligned cleanly below avatar with 8px breathing room so mobile
              // cursor selection handles never obscure the emoji toggle button.
              Padding(
                padding: const EdgeInsets.only(left: 2, top: 8),
                child: Row(
                  children: <Widget>[
                    _FormatIconBtn(
                      key: const Key('x_reply_emoji_toggle'),
                      icon: _showEmojiPanel
                          ? Icons.keyboard_outlined
                          : Icons.sentiment_satisfied_alt_outlined,
                      tooltip: '表情',
                      active: _showEmojiPanel,
                      onTap: _toggleEmojiPanel,
                    ),
                    _FormatIconBtn(
                      icon: Icons.format_bold_rounded,
                      tooltip: '加粗',
                      onTap: () => _insertText('[b]', '[/b]'),
                    ),
                    _FormatIconBtn(
                      icon: Icons.format_quote_rounded,
                      tooltip: '引用',
                      onTap: () => _insertText('[quote]', '[/quote]'),
                    ),
                    _FormatIconBtn(
                      icon: Icons.code_rounded,
                      tooltip: '代码块',
                      onTap: () => _insertText('[code]\n', '\n[/code]'),
                    ),
                    _FormatIconBtn(
                      icon: Icons.link_rounded,
                      tooltip: '插入链接',
                      onTap: () => _insertText('[url=https://]', '[/url]'),
                    ),
                    _FormatIconBtn(
                      key: const Key('x_reply_collapse_btn'),
                      icon: Icons.keyboard_hide_outlined,
                      tooltip: '收起回复栏',
                      onTap: widget.onCollapse,
                    ),
                    const Spacer(),
                    channelBadge,
                  ],
                ),
              ),

              // Collapsible Emoji Picker Panel
              AnimatedSize(
                duration: xMotionDuration(context, kFastDuration),
                curve: kEaseOut,
                alignment: Alignment.topCenter,
                child: _showEmojiPanel
                    ? Container(
                        key: const Key('x_reply_emoji_panel'),
                        margin: const EdgeInsets.only(top: 8),
                        padding: const EdgeInsets.all(8),
                        constraints: const BoxConstraints(maxHeight: 210),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: palette.divider),
                        ),
                        child: _loadingEmojis && _emojis.isEmpty
                            ? const Center(
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  if (_emojiCategories.isNotEmpty) ...<Widget>[
                                    SizedBox(
                                      height: 30,
                                      child: ListView(
                                        scrollDirection: Axis.horizontal,
                                        children: <Widget>[
                                          for (final cat in <(String, String)>[
                                            ('all', '全部'),
                                            ('unicode', '常用'),
                                            ..._emojiCategories,
                                          ])
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                right: 6,
                                              ),
                                              child: ChoiceChip(
                                                label: Text(
                                                  cat.$2,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                  ),
                                                ),
                                                selected:
                                                    _selectedEmojiCategory ==
                                                        cat.$1,
                                                showCheckmark: false,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                onSelected: (_) => setState(
                                                  () => _selectedEmojiCategory =
                                                      cat.$1,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                  ],
                                  Flexible(
                                    child: Builder(
                                      builder: (context) {
                                        final list = _filteredEmojis;
                                        return GridView.builder(
                                          shrinkWrap: true,
                                          gridDelegate:
                                              const SliverGridDelegateWithMaxCrossAxisExtent(
                                            maxCrossAxisExtent: 44,
                                            mainAxisSpacing: 4,
                                            crossAxisSpacing: 4,
                                          ),
                                          itemCount: list.length,
                                          itemBuilder: (context, index) {
                                            final emoji = list[index];
                                            final bundledAsset = emoji.isUnicode
                                                ? null
                                                : BundledEmojiRegistry.instance
                                                    .assetPathFor(
                                                    emoji.kind,
                                                    emoji.id,
                                                  );
                                            return Tooltip(
                                              message:
                                                  '${emoji.label} ${emoji.code}',
                                              child: InkWell(
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                                onTap: () =>
                                                    _insertText(emoji.code),
                                                child: Center(
                                                  child: emoji.isUnicode
                                                      ? Text(
                                                          emoji.code,
                                                          style:
                                                              const TextStyle(
                                                            fontSize: 20,
                                                          ),
                                                        )
                                                      : (bundledAsset != null
                                                          ? Image.asset(
                                                              bundledAsset,
                                                              width: 28,
                                                              height: 28,
                                                              fit: BoxFit
                                                                  .contain,
                                                            )
                                                          : XNetworkImage(
                                                              url: emoji.url ??
                                                                  config
                                                                      .emojiUrl(
                                                                    emoji.kind,
                                                                    emoji.id,
                                                                  ),
                                                              width: 26,
                                                              height: 26,
                                                              fit: BoxFit
                                                                  .contain,
                                                              errorWidget: Text(
                                                                emoji.code,
                                                                style:
                                                                    TextStyle(
                                                                  fontSize: 10,
                                                                  color: palette
                                                                      .inkSecondary,
                                                                ),
                                                                overflow:
                                                                    TextOverflow
                                                                        .clip,
                                                              ),
                                                            )),
                                                ),
                                              ),
                                            );
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormatIconBtn extends StatelessWidget {
  const _FormatIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    this.active = false,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Icon(
            icon,
            size: 18,
            color: active ? palette.accent : palette.inkSecondary,
          ),
        ),
      ),
    );
  }
}
