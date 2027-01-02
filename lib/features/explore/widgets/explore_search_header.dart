import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';

/// Sticky Explore search bar, advanced filter trigger, instant Hepan jump tile
/// (supporting both `/thread/:tid` and post-only `/goto/:pid`), and live
/// autocomplete dropdown.
class ExploreSearchHeader extends StatelessWidget {
  const ExploreSearchHeader({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.rawInput,
    required this.hasExecutedSearch,
    required this.advancedFilterCount,
    required this.jumpTarget,
    required this.suggestions,
    required this.onInputChanged,
    required this.onSubmitted,
    required this.onClearAll,
    required this.onOpenAdvancedFilter,
    required this.onSelectSuggestion,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String rawInput;
  final bool hasExecutedSearch;
  final int advancedFilterCount;
  final ThreadJumpTarget? jumpTarget;
  final List<SearchSuggestItem> suggestions;
  final ValueChanged<String> onInputChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClearAll;
  final VoidCallback onOpenAdvancedFilter;
  final ValueChanged<SearchSuggestItem> onSelectSuggestion;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final target = jumpTarget;

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('x_explore_search_field'),
                    controller: controller,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.search,
                    onChanged: onInputChanged,
                    onSubmitted: onSubmitted,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: palette.surfaceElevated,
                      hintText: '搜索归档帖或粘贴河畔链接 / tid / goto…',
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(
                          color: palette.accent,
                          width: 1.5,
                        ),
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: palette.inkSecondary,
                      ),
                      suffixIcon: (rawInput.isNotEmpty || hasExecutedSearch)
                          ? IconButton(
                              tooltip: '清空',
                              onPressed: onClearAll,
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 17,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  key: const Key('x_explore_advanced_filter_btn'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: onOpenAdvancedFilter,
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: advancedFilterCount > 0
                          ? palette.accentSoft
                          : palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                      border: advancedFilterCount > 0
                          ? Border.all(color: palette.accent)
                          : null,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.tune_rounded,
                          size: 17,
                          color: advancedFilterCount > 0
                              ? palette.accent
                              : palette.inkSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          advancedFilterCount > 0
                              ? '筛选·$advancedFilterCount'
                              : '筛选',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: advancedFilterCount > 0
                                ? palette.accent
                                : palette.inkPrimary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),

            // Instant Jump Tile (`直达归档帖 #2513226 →` or `按帖子编号定位楼层 #42058027`)
            if (target != null) ...<Widget>[
              const SizedBox(height: 10),
              Material(
                key: const Key('x_explore_instant_jump_tile'),
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => context.push(target.toAppRoute()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.bolt_rounded,
                          size: 20,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                target.isPostOnly
                                    ? '按帖子编号定位楼层 #${target.pid}'
                                    : '直达归档帖 #${target.threadId} →',
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.accent,
                                  fontFeatures: XTheme.tabularFigures,
                                ),
                              ),
                              if (!target.isPostOnly &&
                                  (target.floor != null ||
                                      target.page != null ||
                                      target.pid != null))
                                Text(
                                  <String>[
                                    if (target.floor != null)
                                      '定位 #${target.floor}楼',
                                    if (target.page != null)
                                      '第 ${target.page} 页',
                                    if (target.pid != null)
                                      'PID ${target.pid}',
                                  ].join(' · '),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.inkSecondary,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.arrow_forward_ios_rounded,
                          size: 14,
                          color: palette.accent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],

            // Live Autocomplete Suggestions (forums / authors / queries)
            if (suggestions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Material(
                color: palette.surfaceElevated,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: palette.divider),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: <Widget>[
                    for (final sug in suggestions)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          switch (sug.kind) {
                            'forum' => Icons.grid_view_rounded,
                            'author' => Icons.person_outline_rounded,
                            _ => sug.threadId != null
                                ? Icons.article_outlined
                                : Icons.search_rounded,
                          },
                          size: 18,
                          color: palette.inkSecondary,
                        ),
                        title: Text(
                          sug.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: sug.subtitle != null
                            ? Text(
                                sug.subtitle!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.inkSecondary,
                                ),
                              )
                            : null,
                        onTap: () => onSelectSuggestion(sug),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
