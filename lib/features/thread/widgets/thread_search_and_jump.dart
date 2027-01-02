import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../../shared/utils/time_format.dart' show formatRelativeTime;
import 'thread_topic_map_bar.dart';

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
