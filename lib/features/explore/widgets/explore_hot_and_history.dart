import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import '../../../shared/state/app_state.dart';
import '../../../shared/widgets/x_motion_widgets.dart';
import '../../../shared/widgets/x_pressable.dart';
import 'explore_models_and_history.dart';

/// Default Explore body before executing a search: collapsible saved searches
/// & local search history strip above the 3-tab hotlist (`今日热榜 / 24h 热议 / 7日精华`).
class ExploreLandingBody extends StatelessWidget {
  const ExploreLandingBody({
    super.key,
    required this.hotTabController,
    required this.savedSearches,
    required this.history,
    required this.showAllSavedSearches,
    required this.showAllHistory,
    required this.onToggleShowAllSaved,
    required this.onToggleShowAllHistory,
    required this.onApplySavedSearch,
    required this.onDeleteSavedSearch,
    required this.onSelectHistoryQuery,
    required this.onRemoveHistoryQuery,
    required this.onClearHistory,
  });

  final TabController hotTabController;
  final List<SavedSearchItem> savedSearches;
  final List<String> history;
  final bool showAllSavedSearches;
  final bool showAllHistory;
  final VoidCallback onToggleShowAllSaved;
  final VoidCallback onToggleShowAllHistory;
  final ValueChanged<SavedSearchItem> onApplySavedSearch;
  final ValueChanged<SavedSearchItem> onDeleteSavedSearch;
  final ValueChanged<String> onSelectHistoryQuery;
  final ValueChanged<String> onRemoveHistoryQuery;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxStripHeight =
            (constraints.maxHeight * 0.42).clamp(0.0, 280.0);
        return Column(
          children: <Widget>[
            if ((savedSearches.isNotEmpty || history.isNotEmpty) &&
                maxStripHeight >= 60)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxStripHeight),
                child: SingleChildScrollView(
                  child: ExploreSavedAndHistoryStrip(
                    savedSearches: savedSearches,
                    history: history,
                    showAllSavedSearches: showAllSavedSearches,
                    showAllHistory: showAllHistory,
                    onToggleShowAllSaved: onToggleShowAllSaved,
                    onToggleShowAllHistory: onToggleShowAllHistory,
                    onApplySavedSearch: onApplySavedSearch,
                    onDeleteSavedSearch: onDeleteSavedSearch,
                    onSelectHistoryQuery: onSelectHistoryQuery,
                    onRemoveHistoryQuery: onRemoveHistoryQuery,
                    onClearHistory: onClearHistory,
                  ),
                ),
              ),
            TabBar(
              controller: hotTabController,
              tabs: <Tab>[
                for (final t in ExploreHotWindowTab.values) Tab(text: t.label),
              ],
            ),
            Expanded(
              child: XAnimatedTabView(
                controller: hotTabController,
                children: <Widget>[
                  for (final t in ExploreHotWindowTab.values)
                    ExploreHotlistTabView(window: t.window),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class ExploreSavedAndHistoryStrip extends StatelessWidget {
  const ExploreSavedAndHistoryStrip({
    super.key,
    required this.savedSearches,
    required this.history,
    required this.showAllSavedSearches,
    required this.showAllHistory,
    required this.onToggleShowAllSaved,
    required this.onToggleShowAllHistory,
    required this.onApplySavedSearch,
    required this.onDeleteSavedSearch,
    required this.onSelectHistoryQuery,
    required this.onRemoveHistoryQuery,
    required this.onClearHistory,
  });

  final List<SavedSearchItem> savedSearches;
  final List<String> history;
  final bool showAllSavedSearches;
  final bool showAllHistory;
  final VoidCallback onToggleShowAllSaved;
  final VoidCallback onToggleShowAllHistory;
  final ValueChanged<SavedSearchItem> onApplySavedSearch;
  final ValueChanged<SavedSearchItem> onDeleteSavedSearch;
  final ValueChanged<String> onSelectHistoryQuery;
  final ValueChanged<String> onRemoveHistoryQuery;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final visibleSaved = showAllSavedSearches
        ? savedSearches
        : savedSearches.take(3).toList(growable: false);
    final visibleHistory =
        showAllHistory ? history : history.take(4).toList(growable: false);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (visibleSaved.isNotEmpty) ...<Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: <Widget>[
                  Text(
                    '已保存搜索',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: palette.inkSecondary,
                    ),
                  ),
                  const Spacer(),
                  if (savedSearches.length > 3)
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: onToggleShowAllSaved,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          showAllSavedSearches
                              ? '收起'
                              : '全部 ${savedSearches.length}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.accent,
                            fontWeight: FontWeight.w600,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            for (final item in visibleSaved)
              _SearchHistoryRow(
                icon: Icons.bookmark_outline_rounded,
                iconColor: palette.accent,
                label: item.name,
                subtitle: item.scope == 'title'
                    ? '仅标题'
                    : (item.hasImages ? '含图' : null),
                onTap: () => onApplySavedSearch(item),
                onDelete: () => onDeleteSavedSearch(item),
              ),
          ],
          if (visibleHistory.isNotEmpty) ...<Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                visibleSaved.isNotEmpty ? 8 : 10,
                16,
                4,
              ),
              child: Row(
                children: <Widget>[
                  Text(
                    '最近搜索',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: palette.inkSecondary,
                    ),
                  ),
                  const Spacer(),
                  if (history.length > 4) ...<Widget>[
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: onToggleShowAllHistory,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Text(
                          showAllHistory ? '收起' : '全部 ${history.length}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontWeight: FontWeight.w600,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: onClearHistory,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Text(
                        '清空',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (final q in visibleHistory)
              _SearchHistoryRow(
                icon: Icons.search_rounded,
                iconColor: palette.inkTertiary,
                label: q,
                onTap: () => onSelectHistoryQuery(q),
                onDelete: () => onRemoveHistoryQuery(q),
              ),
          ],
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class ExploreHotlistTabView extends ConsumerWidget {
  const ExploreHotlistTabView({super.key, required this.window});

  final String window;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final asyncHot = ref.watch(hotlistProvider(window));

    return asyncHot.when(
      data: (items) {
        if (items.isEmpty) {
          return Center(
            child: Text(
              '暂无热榜数据，请登录后刷新',
              style: TextStyle(color: palette.inkSecondary),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(hotlistProvider(window)),
          child: ListView.builder(
            key: PageStorageKey<String>('explore_hot_$window'),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final rank = index + 1;
              return XHoverSurface(
                onTap: () => context.push('/thread/${item.threadId}'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: palette.divider)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        width: 28,
                        child: Text(
                          '$rank',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: rank <= 3
                                ? palette.accent
                                : palette.inkTertiary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Text(
                                  item.forumName.isEmpty
                                      ? '清水河畔'
                                      : item.forumName,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                                if (item.author.isNotEmpty)
                                  Text(
                                    ' · ${item.author}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.inkSecondary,
                                    ),
                                  ),
                                const Spacer(),
                                Text(
                                  '${item.replyCount} 回复',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.inkSecondary,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item.subject,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: palette.inkPrimary,
                                height: 1.35,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
      loading: () =>
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      error: (_, __) => Center(
        child: FilledButton(
          onPressed: () => ref.invalidate(hotlistProvider(window)),
          child: const Text('重试加载热榜'),
        ),
      ),
    );
  }
}

class _SearchHistoryRow extends StatelessWidget {
  const _SearchHistoryRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    this.subtitle,
    required this.onTap,
    required this.onDelete,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String? subtitle;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 17, color: iconColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: palette.inkPrimary,
                  ),
                  children: <InlineSpan>[
                    if (subtitle != null && subtitle!.isNotEmpty)
                      TextSpan(
                        text: ' · $subtitle',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w400,
                          color: palette.inkTertiary,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            IconButton(
              tooltip: '移除',
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              color: palette.inkTertiary,
              onPressed: onDelete,
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
