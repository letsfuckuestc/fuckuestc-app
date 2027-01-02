import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import '../../../shared/utils/time_format.dart';
import '../../../shared/widgets/x_pressable.dart';

class ExploreSearchResultsView extends StatelessWidget {
  const ExploreSearchResultsView({
    super.key,
    required this.scrollController,
    required this.searching,
    required this.loadingMore,
    required this.hasMore,
    required this.searchError,
    required this.searchMeta,
    required this.hits,
    required this.submittedQuery,
    required this.forumLabel,
    required this.authorFilter,
    required this.afterDate,
    required this.beforeDate,
    required this.groupBy,
    required this.onRetry,
    required this.onResetAll,
    required this.onSaveCurrentSearch,
  });

  final ScrollController scrollController;
  final bool searching;
  final bool loadingMore;
  final bool hasMore;
  final String? searchError;
  final SearchResponse? searchMeta;
  final List<SearchHit> hits;
  final String submittedQuery;
  final String? forumLabel;
  final String authorFilter;
  final String? afterDate;
  final String? beforeDate;
  final String groupBy;
  final VoidCallback onRetry;
  final VoidCallback onResetAll;
  final VoidCallback onSaveCurrentSearch;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    if (searching) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (searchError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(searchError!, style: TextStyle(color: palette.inkSecondary)),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: onRetry,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final result = searchMeta;
    if (result == null || hits.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                submittedQuery.isEmpty
                    ? '当前筛选条件下没有找到归档帖'
                    : '未找到与「$submittedQuery」相关的归档帖',
                style: TextStyle(color: palette.inkSecondary),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onResetAll,
                child: const Text('清空筛选返回热榜'),
              ),
            ],
          ),
        ),
      );
    }

    final activeFilterSummaries = <String>[
      if (forumLabel != null) '版面：$forumLabel',
      if (authorFilter.isNotEmpty) '作者：@$authorFilter',
      if (afterDate != null || beforeDate != null)
        '日期：${afterDate ?? '..'}~${beforeDate ?? '..'}',
      if (groupBy == 'thread') '按主题聚合',
    ];

    return ListView.builder(
      controller: scrollController,
      itemCount: hits.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${result.totalIsExact ? '' : '约 '}${result.totalEstimate ?? hits.length} 条命中 · Tantivy 全文引擎',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                      if (activeFilterSummaries.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            activeFilterSummaries.join(' · '),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.accent,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: onSaveCurrentSearch,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                  label: const Text('保存搜索', style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          );
        }

        if (index == hits.length + 1) {
          if (loadingMore) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          if (!hasMore) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Text(
                  '已展示全部 ${hits.length} 条结果',
                  style: TextStyle(
                    fontSize: 12,
                    color: palette.inkTertiary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
            );
          }
          return const SizedBox(height: 24);
        }

        final hit = hits[index - 1];
        final timeStr = formatRelativeTime(hit.postedAt ?? hit.createdAt);
        return XHoverSurface(
          onTap: () {
            final q = hit.sourcePostId != null
                ? '?pid=${hit.sourcePostId}'
                : (hit.sequenceNo != null && hit.sequenceNo! > 1
                    ? '?floor=${hit.sequenceNo}'
                    : '');
            context.push('/thread/${hit.threadId}$q');
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      hit.author.isEmpty ? '匿名' : hit.author,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                    if (hit.forumName.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        hit.forumName,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                    if (timeStr.isNotEmpty)
                      Text(
                        ' · $timeStr',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    const Spacer(),
                    if (hit.hasImages)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(
                          Icons.image_outlined,
                          size: 14,
                          color: palette.inkTertiary,
                        ),
                      ),
                    if (hit.hasAttachments)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(
                          Icons.attach_file_rounded,
                          size: 14,
                          color: palette.inkTertiary,
                        ),
                      ),
                    if (hit.sequenceNo != null && hit.sequenceNo! > 1)
                      Text(
                        '#${hit.sequenceNo}楼',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  hit.subject,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkPrimary,
                    height: 1.35,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (hit.snippet.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    hit.snippet.trim(),
                    style: TextStyle(
                      fontSize: 13.5,
                      color: palette.inkSecondary,
                      height: 1.42,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
