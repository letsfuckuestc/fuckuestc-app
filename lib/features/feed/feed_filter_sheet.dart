import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';

/// Cached taxonomy provider fetching `/api/app/bootstrap` taxonomy with
/// instant [FeedTaxonomy.defaults] fallback.
final feedTaxonomyProvider = FutureProvider<FeedTaxonomy>((ref) async {
  final session = ref.watch(authSessionProvider);
  if (!session.isAuthenticated || session.isDemoMode) {
    return FeedTaxonomy.defaults;
  }
  return ref.read(fuckUestcClientProvider).fetchTaxonomy();
});

/// User-selected feed filter state shared across the Home timeline filter sheet.
@immutable
class FeedFilterSelection {
  const FeedFilterSelection({
    this.topic,
    this.hideMask,
    this.guardMask = 0,
    this.lens,
  });

  /// Selected topic slug or `group:<slug>` (`null` = all topics).
  final String? topic;

  /// Explicit 7-bit `hide_mask` (`null` = inherit server/account default).
  final int? hideMask;

  /// 5-bit content guardrail mask (`0` = none).
  final int guardMask;

  /// Active discovery lens slug (`null` = none).
  final String? lens;

  int get effectiveHideMask => hideMask ?? FeedTaxonomy.kDefaultHideMask;

  int get activeFilterCount {
    var count = 0;
    if (topic != null && topic!.isNotEmpty) count++;
    if (hideMask != null && hideMask != FeedTaxonomy.kDefaultHideMask) count++;
    if (guardMask != 0) {
      var m = guardMask;
      while (m > 0) {
        if ((m & 1) == 1) count++;
        m >>= 1;
      }
    }
    if (lens != null && lens!.isNotEmpty) count++;
    return count;
  }

  bool get hasAnyCustomFilter => activeFilterCount > 0;

  FeedFilterSelection copyWith({
    String? topic,
    bool clearTopic = false,
    int? hideMask,
    bool clearHideMask = false,
    int? guardMask,
    String? lens,
    bool clearLens = false,
  }) {
    return FeedFilterSelection(
      topic: clearTopic ? null : (topic ?? this.topic),
      hideMask: clearHideMask ? null : (hideMask ?? this.hideMask),
      guardMask: guardMask ?? this.guardMask,
      lens: clearLens ? null : (lens ?? this.lens),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is FeedFilterSelection &&
            other.topic == topic &&
            other.hideMask == hideMask &&
            other.guardMask == guardMask &&
            other.lens == lens);
  }

  @override
  int get hashCode => Object.hash(topic, hideMask, guardMask, lens);
}

/// Opens the full Web-parity feed filter drawer/sheet (9 topic groups / 22 topics,
/// 7-bit `hide_mask` + presets, 5-item `guard_mask`, 7 discovery `lens`).
Future<FeedFilterSelection?> showFeedFilterSheet(
  BuildContext context, {
  required FeedTaxonomy taxonomy,
  required FeedFilterSelection initial,
}) {
  return showModalBottomSheet<FeedFilterSelection>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _FeedFilterSheetBody(
      taxonomy: taxonomy,
      initial: initial,
    ),
  );
}

class _FeedFilterSheetBody extends StatefulWidget {
  const _FeedFilterSheetBody({
    required this.taxonomy,
    required this.initial,
  });

  final FeedTaxonomy taxonomy;
  final FeedFilterSelection initial;

  @override
  State<_FeedFilterSheetBody> createState() => _FeedFilterSheetBodyState();
}

class _FeedFilterSheetBodyState extends State<_FeedFilterSheetBody> {
  late String? _topic;
  late int _hideMask;
  late bool _explicitHideMask;
  late int _guardMask;
  late String? _lens;
  String? _expandedGroupSlug;

  @override
  void initState() {
    super.initState();
    _topic = widget.initial.topic;
    _explicitHideMask = widget.initial.hideMask != null;
    _hideMask = widget.initial.effectiveHideMask;
    _guardMask = widget.initial.guardMask;
    _lens = widget.initial.lens;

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
    setState(() => _guardMask ^= bit);
  }

  void _resetAll() {
    setState(() {
      _topic = null;
      _explicitHideMask = false;
      _hideMask = FeedTaxonomy.kDefaultHideMask;
      _guardMask = 0;
      _lens = null;
      _expandedGroupSlug = null;
    });
  }

  FeedFilterSelection _buildResult() {
    return FeedFilterSelection(
      topic: _topic,
      hideMask: _explicitHideMask ? _hideMask : null,
      guardMask: _guardMask,
      lens: _lens,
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
