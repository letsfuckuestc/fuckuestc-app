import 'package:flutter/material.dart';

import '../../../core/core.dart';
import 'explore_models_and_history.dart';

/// Opens the Explore advanced Tantivy filter bottom sheet and returns the
/// confirmed [ExploreFilterDraft], or `null` if cancelled.
Future<ExploreFilterDraft?> showExploreAdvancedFilterSheet(
  BuildContext context, {
  required ExploreFilterDraft initial,
  required List<ForumItem> forums,
  required String Function() readCurrentInput,
  required void Function(String token) onInsertSyntaxChip,
}) async {
  final authorCtrl = TextEditingController(text: initial.authorFilter);
  var draftScope = initial.scope;
  var draftSort = initial.sort;
  var draftGroupBy = initial.groupBy;
  var draftForumId = initial.forumId;
  var draftForumLabel = initial.forumLabel;
  var draftHasImages = initial.hasImages;
  var draftHasAttachments = initial.hasAttachments;
  var draftPreset = initial.timePreset;
  var draftAfter = initial.afterDate;
  var draftBefore = initial.beforeDate;

  final applied = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          final palette = ctx.xPalette;

          Future<void> pickDate({required bool isAfter}) async {
            final now = DateTime.now();
            final initialDate = DateTime.tryParse(
                  (isAfter ? draftAfter : draftBefore) ?? '',
                ) ??
                now;
            final picked = await showDatePicker(
              context: ctx,
              initialDate: initialDate.isAfter(now) ? now : initialDate,
              firstDate: DateTime(2005),
              lastDate: now,
            );
            if (picked == null) return;
            setSheetState(() {
              draftPreset = ExploreTimeRangePreset.custom;
              if (isAfter) {
                draftAfter = formatExploreYmd(picked);
              } else {
                draftBefore = formatExploreYmd(picked);
              }
            });
          }

          final currentRawInput = readCurrentInput();
          return Align(
            alignment: Alignment.bottomCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 640,
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
              ),
              child: Material(
                color: palette.surface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(22)),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                      child: Row(
                        children: <Widget>[
                          Text(
                            '高级搜索筛选',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: palette.inkPrimary,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () {
                              authorCtrl.clear();
                              setSheetState(() {
                                draftScope = 'all';
                                draftSort = 'newest';
                                draftGroupBy = 'none';
                                draftForumId = null;
                                draftForumLabel = null;
                                draftHasImages = false;
                                draftHasAttachments = false;
                                draftPreset = ExploreTimeRangePreset.all;
                                draftAfter = null;
                                draftBefore = null;
                              });
                            },
                            child: const Text('重置'),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                    Divider(color: palette.divider, height: 1),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const _SheetLabel('匹配范围'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                for (final item in const <(String, String)>[
                                  ('all', '全部'),
                                  ('title', '仅标题'),
                                  ('body', '仅正文'),
                                  ('author', '仅作者'),
                                  ('forum', '仅版面'),
                                ])
                                  _FilterPill(
                                    label: item.$2,
                                    selected: draftScope == item.$1,
                                    onTap: () => setSheetState(
                                      () => draftScope = item.$1,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            const _SheetLabel('排序与聚合'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                for (final item in const <(String, String)>[
                                  ('newest', '最新'),
                                  ('relevance', '相关度'),
                                  ('hot', '最热'),
                                  ('oldest', '最早'),
                                ])
                                  _FilterPill(
                                    label: item.$2,
                                    selected: draftSort == item.$1,
                                    onTap: () => setSheetState(
                                      () => draftSort = item.$1,
                                    ),
                                  ),
                                _FilterPill(
                                  label: '按主题聚合',
                                  selected: draftGroupBy == 'thread',
                                  onTap: () => setSheetState(
                                    () => draftGroupBy =
                                        draftGroupBy == 'thread'
                                            ? 'none'
                                            : 'thread',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            const _SheetLabel('媒体与附件'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: <Widget>[
                                _FilterPill(
                                  label: '仅含图片',
                                  selected: draftHasImages,
                                  onTap: () => setSheetState(
                                    () => draftHasImages = !draftHasImages,
                                  ),
                                ),
                                _FilterPill(
                                  label: '仅含附件',
                                  selected: draftHasAttachments,
                                  onTap: () => setSheetState(
                                    () => draftHasAttachments =
                                        !draftHasAttachments,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            const _SheetLabel('按作者限定'),
                            const SizedBox(height: 8),
                            TextField(
                              controller: authorCtrl,
                              decoration: const InputDecoration(
                                hintText: '输入河畔用户名（精确匹配）…',
                                prefixIcon: Icon(
                                  Icons.person_outline_rounded,
                                  size: 18,
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            const _SheetLabel('限定版面'),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<int?>(
                              value: forums.any((f) => f.forumId == draftForumId)
                                  ? draftForumId
                                  : null,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                prefixIcon: Icon(
                                  Icons.grid_view_outlined,
                                  size: 18,
                                ),
                              ),
                              items: <DropdownMenuItem<int?>>[
                                const DropdownMenuItem<int?>(
                                  child: Text('全部版面'),
                                ),
                                for (final f in forums)
                                  DropdownMenuItem<int?>(
                                    value: f.forumId,
                                    child: Text(
                                      f.forumName,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (val) {
                                setSheetState(() {
                                  draftForumId = val;
                                  draftForumLabel = val == null
                                      ? null
                                      : forums
                                          .where((f) => f.forumId == val)
                                          .firstOrNull
                                          ?.forumName;
                                });
                              },
                            ),
                            const SizedBox(height: 18),
                            const _SheetLabel('时间范围'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                for (final p in ExploreTimeRangePreset.values)
                                  if (p != ExploreTimeRangePreset.custom)
                                    _FilterPill(
                                      label: p.label,
                                      selected: draftPreset == p,
                                      onTap: () {
                                        final now = DateTime.now();
                                        setSheetState(() {
                                          draftPreset = p;
                                          draftBefore = null;
                                          draftAfter = switch (p) {
                                            ExploreTimeRangePreset.all => null,
                                            ExploreTimeRangePreset.d7 =>
                                              formatExploreYmd(
                                                now.subtract(
                                                  const Duration(days: 7),
                                                ),
                                              ),
                                            ExploreTimeRangePreset.d30 =>
                                              formatExploreYmd(
                                                now.subtract(
                                                  const Duration(days: 30),
                                                ),
                                              ),
                                            ExploreTimeRangePreset.y1 =>
                                              formatExploreYmd(
                                                now.subtract(
                                                  const Duration(days: 365),
                                                ),
                                              ),
                                            ExploreTimeRangePreset.custom =>
                                              draftAfter,
                                          };
                                        });
                                      },
                                    ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () => pickDate(isAfter: true),
                                    icon: const Icon(
                                      Icons.calendar_today_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      draftAfter ?? '起始日期',
                                      style: const TextStyle(
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 8),
                                  child: Text('至'),
                                ),
                                Expanded(
                                  child: OutlinedButton.icon(
                                    onPressed: () => pickDate(isAfter: false),
                                    icon: const Icon(
                                      Icons.event_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      draftBefore ?? '截止日期',
                                      style: const TextStyle(
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            const _SheetLabel('行内语法快捷插入'),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                for (final chip in kExploreInlineSyntaxChips)
                                  _FilterPill(
                                    label: chip.$1,
                                    selected:
                                        currentRawInput.contains(chip.$2.trim()) &&
                                            chip.$2.trim().length > 2,
                                    onTap: () {
                                      onInsertSyntaxChip(chip.$2);
                                      setSheetState(() {});
                                    },
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    Divider(color: palette.divider, height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('取消'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: const Text('应用并搜索'),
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
        },
      );
    },
  );

  final nextAuthor = authorCtrl.text.trim();
  authorCtrl.dispose();
  if (applied != true) return null;
  return ExploreFilterDraft(
    scope: draftScope,
    sort: draftSort,
    groupBy: draftGroupBy,
    forumId: draftForumId,
    forumLabel: draftForumLabel,
    authorFilter: nextAuthor,
    hasImages: draftHasImages,
    hasAttachments: draftHasAttachments,
    timePreset: draftPreset,
    afterDate: draftAfter,
    beforeDate: draftBefore,
  );
}

/// Prompts the user to name a saved search condition. Returns `null` if cancelled.
Future<String?> showSaveSearchNameDialog(
  BuildContext context, {
  required String defaultName,
}) async {
  final nameCtrl = TextEditingController(text: defaultName);
  final confirmed = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('保存搜索条件'),
      content: TextField(
        controller: nameCtrl,
        autofocus: true,
        decoration: const InputDecoration(hintText: '为这条常用搜索起个名字…'),
        onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()),
          child: const Text('保存'),
        ),
      ],
    ),
  );
  nameCtrl.dispose();
  return confirmed;
}

class _SheetLabel extends StatelessWidget {
  const _SheetLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Text(
      text,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
        color: palette.inkPrimary,
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        selectedColor: palette.accentSoft,
        backgroundColor: palette.surfaceElevated,
        side: BorderSide(
          color: selected ? palette.accent : palette.divider,
        ),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: selected ? palette.accent : palette.inkSecondary,
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}
