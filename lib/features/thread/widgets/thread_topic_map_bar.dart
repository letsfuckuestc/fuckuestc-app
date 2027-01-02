import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../../shared/widgets/x_avatar.dart';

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

