import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/core.dart';
import '../../../core/network/thread_parity_api.dart';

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
