import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';

/// Cached taxonomy provider fetching `/api/app/bootstrap` taxonomy with
/// instant [FeedTaxonomy.defaults] fallback.
final feedTaxonomyProvider = FutureProvider<FeedTaxonomy>((ref) async {
  final (isAuthenticated, isDemoMode) = ref.watch(
    authSessionProvider.select((s) => (s.isAuthenticated, s.isDemoMode)),
  );
  if (!isAuthenticated || isDemoMode) {
    return FeedTaxonomy.defaults;
  }
  return ref.read(fuckUestcClientProvider).fetchTaxonomy();
});

/// User-selected feed filter & recommendation adjustment state shared across
/// the Home timeline top-right adjust sheet.
@immutable
class FeedFilterSelection {
  const FeedFilterSelection({
    this.topic,
    this.hideMask,
    this.guardMask,
    this.lens,
    this.showRead = false,
    this.relaxSkips = false,
    this.stage = 'auto',
  });

  /// Selected topic slug or `group:<slug>` (`null` = all topics).
  final String? topic;

  /// Explicit 7-bit `hide_mask` (`null` = inherit server/account default).
  final int? hideMask;

  /// 5-bit content guardrail mask (`null` = inherit server preference,
  /// `0` = explicitly disable all guardrails, `> 0` = explicit bitmask).
  final int? guardMask;

  /// Active discovery lens slug (`null` = none).
  final String? lens;

  /// Temporarily show already-read threads in recommended/quality feeds.
  final bool showRead;

  /// Temporarily relax swipe-skip demotion in recommended/quality feeds.
  final bool relaxSkips;

  /// Historical exploration window (`auto | h1 | h2 | h3`).
  final String stage;

  int get effectiveHideMask => hideMask ?? FeedTaxonomy.kDefaultHideMask;
  int get effectiveGuardMask => guardMask ?? 0;

  int get activeFilterCount {
    var count = 0;
    if (topic != null && topic!.isNotEmpty) count++;
    if (hideMask != null && hideMask != FeedTaxonomy.kDefaultHideMask) count++;
    final gm = guardMask;
    if (gm != null) {
      if (gm == 0) {
        count++;
      } else {
        var m = gm;
        while (m > 0) {
          if ((m & 1) == 1) count++;
          m >>= 1;
        }
      }
    }
    if (lens != null && lens!.isNotEmpty) count++;
    if (showRead) count++;
    if (relaxSkips) count++;
    if (stage != 'auto') count++;
    return count;
  }

  bool get hasAnyCustomFilter => activeFilterCount > 0;

  FeedFilterSelection copyWith({
    String? topic,
    bool clearTopic = false,
    int? hideMask,
    bool clearHideMask = false,
    int? guardMask,
    bool clearGuardMask = false,
    String? lens,
    bool clearLens = false,
    bool? showRead,
    bool? relaxSkips,
    String? stage,
  }) {
    return FeedFilterSelection(
      topic: clearTopic ? null : (topic ?? this.topic),
      hideMask: clearHideMask ? null : (hideMask ?? this.hideMask),
      guardMask: clearGuardMask ? null : (guardMask ?? this.guardMask),
      lens: clearLens ? null : (lens ?? this.lens),
      showRead: showRead ?? this.showRead,
      relaxSkips: relaxSkips ?? this.relaxSkips,
      stage: stage ?? this.stage,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedFilterSelection &&
            other.topic == topic &&
            other.hideMask == hideMask &&
            other.guardMask == guardMask &&
            other.lens == lens &&
            other.showRead == showRead &&
            other.relaxSkips == relaxSkips &&
            other.stage == stage);
  }

  @override
  int get hashCode => Object.hash(
        topic,
        hideMask,
        guardMask,
        lens,
        showRead,
        relaxSkips,
        stage,
      );
}

/// Opens the full Web-parity feed filter & recommendation adjustment sheet
/// (read/skip/history controls, recommendation reason toggle, 9 topic groups /
/// 22 topics, 7-bit `hide_mask` + presets, 5-item `guard_mask`, 7 `lens`).
Future<FeedFilterSelection?> showFeedFilterSheet(
  BuildContext context, {
  required FeedTaxonomy taxonomy,
  required FeedFilterSelection initial,
  FeedExhaustionMeta? exhaustionMeta,
}) {
  return showModalBottomSheet<FeedFilterSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _FeedFilterSheetBody(
      taxonomy: taxonomy,
      initial: initial,
      exhaustionMeta: exhaustionMeta,
    ),
  );
}

class _FeedFilterSheetBody extends ConsumerStatefulWidget {
  const _FeedFilterSheetBody({
    required this.taxonomy,
    required this.initial,
    this.exhaustionMeta,
  });

  final FeedTaxonomy taxonomy;
  final FeedFilterSelection initial;
  final FeedExhaustionMeta? exhaustionMeta;

  @override
  ConsumerState<_FeedFilterSheetBody> createState() =>
      _FeedFilterSheetBodyState();
}

class _FeedFilterSheetBodyState extends ConsumerState<_FeedFilterSheetBody> {
  late String? _topic;
  late int _hideMask;
  late bool _explicitHideMask;
  late int _guardMask;
  late bool _explicitGuardMask;
  late String? _lens;
  late bool _showRead;
  late bool _relaxSkips;
  late String _stage;
  String? _expandedGroupSlug;

  @override
  void initState() {
    super.initState();
    _topic = widget.initial.topic;
    _explicitHideMask = widget.initial.hideMask != null;
    _hideMask = widget.initial.effectiveHideMask;
    _explicitGuardMask = widget.initial.guardMask != null;
    _guardMask = widget.initial.effectiveGuardMask;
    _lens = widget.initial.lens;
    _showRead = widget.initial.showRead;
    _relaxSkips = widget.initial.relaxSkips;
    _stage = widget.initial.stage;

    // Auto-expand the parent group of an active topic if selected.
    if (_topic != null && _topic!.isNotEmpty) {
      if (_topic!.startsWith('group:')) {
        _expandedGroupSlug = _topic!.substring(6);
      } else {
        for (final t in widget.taxonomy.topics) {
          if (t.slug == _topic) {
            _expandedGroupSlug = t.groupSlug;
            break;
          }
        }
      }
    }
  }

  void _toggleHideBit(int bit) {
    setState(() {
      _explicitHideMask = true;
      _hideMask ^= bit;
    });
  }

  void _applyHidePreset(int mask, {bool explicit = true}) {
    setState(() {
      _explicitHideMask = explicit;
      _hideMask = mask;
    });
  }

  void _toggleGuardBit(int bit) {
    setState(() {
      _explicitGuardMask = true;
      _guardMask ^= bit;
    });
  }

  void _resetAll() {
    setState(() {
      _topic = null;
      _explicitHideMask = false;
      _hideMask = FeedTaxonomy.kDefaultHideMask;
      _explicitGuardMask = false;
      _guardMask = 0;
      _lens = null;
      _showRead = false;
      _relaxSkips = false;
      _stage = 'auto';
      _expandedGroupSlug = null;
    });
  }

  FeedFilterSelection _buildResult() {
    return FeedFilterSelection(
      topic: _topic,
      hideMask: _explicitHideMask ? _hideMask : null,
      guardMask: _explicitGuardMask ? _guardMask : null,
      lens: _lens,
      showRead: _showRead,
      relaxSkips: _relaxSkips,
      stage: _stage,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final tax = widget.taxonomy;

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 680,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: Material(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              // Drag handle + title bar
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 12, 8),
                child: Column(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: palette.divider,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Text(
                          '信息流筛选与透镜',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: palette.inkPrimary,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: _resetAll,
                          child: const Text('重置默认'),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Divider(color: palette.divider, height: 1),

              // Scrollable filter sections
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // 0. Recommendation & Read-State Adjustment (moved out of top feed banner)
                      _SectionTitle(
                        title: '推荐与已读调节',
                        subtitle: () {
                          final m = widget.exhaustionMeta;
                          if (m != null &&
                              (m.hiddenReadCount > 0 ||
                                  m.demotedSkipCount > 0)) {
                            final parts = <String>[];
                            if (m.hiddenReadCount > 0) {
                              parts.add('已跳过 ${m.hiddenReadCount} 条已读');
                            }
                            if (m.demotedSkipCount > 0) {
                              parts.add('${m.demotedSkipCount} 条划过降权');
                            }
                            return parts.join(' · ');
                          }
                          return '按需切换已读展示、划过降权与历史窗口';
                        }(),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _SelectChip(
                            label: '临时显示已读',
                            selected: _showRead,
                            onTap: () =>
                                setState(() => _showRead = !_showRead),
                          ),
                          _SelectChip(
                            label: '放宽划过',
                            selected: _relaxSkips,
                            onTap: () =>
                                setState(() => _relaxSkips = !_relaxSkips),
                          ),
                          for (final opt in const <(String, String)>[
                            ('auto', '近期推荐'),
                            ('h1', '历史探索 h1'),
                            ('h2', '历史探索 h2'),
                            ('h3', '更早神贴 h3'),
                          ])
                            _SelectChip(
                              label: opt.$2,
                              selected: _stage == opt.$1,
                              onTap: () => setState(() => _stage = opt.$1),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: Text(
                          '显示推荐来源',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                        subtitle: Text(
                          '在卡片顶部展示「常看版块」「综合热门」等来源标签',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: palette.inkSecondary,
                          ),
                        ),
                        value: ref.watch(showRecommendationReasonProvider),
                        onChanged: (v) {
                          ref
                              .read(readingPreferencesProvider.notifier)
                              .setShowRecommendationReason(v);
                        },
                      ),

                      const SizedBox(height: 16),

                      // 1. Discovery Lenses (7 items)
                      const _SectionTitle(
                        title: '发现透镜',
                        subtitle: '单选聚焦特定调性（7 项）',
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final lens in tax.lenses)
                            _SelectChip(
                              label: lens.label,
                              tooltip: lens.description,
                              selected: _lens == lens.slug,
                              onTap: () => setState(
                                () => _lens =
                                    _lens == lens.slug ? null : lens.slug,
                              ),
                            ),
                        ],
                      ),

                      const SizedBox(height: 22),

                      // 2. Content Guardrails (5-bit guard_mask)
                      const _SectionTitle(
                        title: '内容护栏',
                        subtitle: '多选屏蔽不适内容（5 项）',
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final guard in tax.guards)
                            _SelectChip(
                              label: guard.label,
                              tooltip: guard.description,
                              selected: (_guardMask & guard.bit) != 0,
                              onTap: () => _toggleGuardBit(guard.bit),
                            ),
                        ],
                      ),

                      const SizedBox(height: 22),

                      // 3. Business Tag Hide Mask (7 bits + presets)
                      Row(
                        children: <Widget>[
                          const Expanded(
                            child: _SectionTitle(
                              title: '隐藏噪音标签',
                              subtitle: '勾选即隐藏（7 项）',
                            ),
                          ),
                          Wrap(
                            spacing: 6,
                            children: <Widget>[
                              _PresetMiniButton(
                                label: '默认',
                                active: _hideMask ==
                                    FeedTaxonomy.kDefaultHideMask,
                                onTap: () => _applyHidePreset(
                                  FeedTaxonomy.kDefaultHideMask,
                                  explicit: false,
                                ),
                              ),
                              _PresetMiniButton(
                                label: '一键净流',
                                active: _hideMask ==
                                    FeedTaxonomy.kCleanStreamHideMask,
                                onTap: () => _applyHidePreset(
                                  FeedTaxonomy.kCleanStreamHideMask,
                                ),
                              ),
                              _PresetMiniButton(
                                label: '全显',
                                active: _hideMask == 0,
                                onTap: () => _applyHidePreset(0),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final tag in tax.tags)
                            _SelectChip(
                              label: tag.label,
                              selected: (_hideMask & tag.bit) != 0,
                              onTap: () => _toggleHideBit(tag.bit),
                            ),
                        ],
                      ),

                      const SizedBox(height: 22),

                      // 4. Topics (9 parent groups / 22 fine-grained topics)
                      Row(
                        children: <Widget>[
                          const Expanded(
                            child: _SectionTitle(
                              title: '话题分类',
                              subtitle: '9 大分组 · 22 细分话题',
                            ),
                          ),
                          if (_topic != null)
                            TextButton(
                              onPressed: () => setState(() => _topic = null),
                              child: const Text('清除话题'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _SelectChip(
                            label: '全部话题',
                            selected: _topic == null,
                            onTap: () => setState(() {
                              _topic = null;
                              _expandedGroupSlug = null;
                            }),
                          ),
                          for (final group in tax.topicGroups)
                            _SelectChip(
                              label: group.label,
                              selected: _topic == group.filterValue ||
                                  _expandedGroupSlug == group.slug,
                              onTap: () {
                                setState(() {
                                  if (_expandedGroupSlug == group.slug &&
                                      _topic == group.filterValue) {
                                    _topic = null;
                                    _expandedGroupSlug = null;
                                  } else {
                                    _expandedGroupSlug = group.slug;
                                    _topic = group.filterValue;
                                  }
                                });
                              },
                            ),
                        ],
                      ),

                      if (_expandedGroupSlug != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: palette.surfaceElevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: palette.divider),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '细分话题（点击精确聚焦）',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: palette.inkSecondary,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  _SelectChip(
                                    label: '整组全部',
                                    selected:
                                        _topic == 'group:$_expandedGroupSlug',
                                    onTap: () => setState(
                                      () =>
                                          _topic = 'group:$_expandedGroupSlug',
                                    ),
                                  ),
                                  for (final topic
                                      in tax.topicsInGroup(_expandedGroupSlug!))
                                    _SelectChip(
                                      label: topic.label,
                                      selected: _topic == topic.slug,
                                      onTap: () => setState(
                                        () => _topic = _topic == topic.slug
                                            ? 'group:$_expandedGroupSlug'
                                            : topic.slug,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              Divider(color: palette.divider, height: 1),

              // Bottom Action Footer
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(context).pop(_buildResult()),
                        child: const Text('应用筛选'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Row(
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: palette.inkPrimary,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: palette.inkSecondary,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

class _SelectChip extends StatelessWidget {
  const _SelectChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.tooltip,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final chip = ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      selectedColor: palette.accentSoft,
      backgroundColor: palette.surfaceElevated,
      side: BorderSide(color: selected ? palette.accent : palette.divider),
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        color: selected ? palette.accent : palette.inkPrimary,
      ),
      onSelected: (_) => onTap(),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: chip);
    }
    return chip;
  }
}

class _PresetMiniButton extends StatelessWidget {
  const _PresetMiniButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: active ? palette.accentSoft : palette.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? palette.accent : palette.divider),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: active ? palette.accent : palette.inkSecondary,
          ),
        ),
      ),
    );
  }
}
