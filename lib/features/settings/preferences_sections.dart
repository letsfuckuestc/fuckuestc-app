import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_toast.dart';

/// Reading ergonomics card (font scale, card density, posts/page) persisted
/// locally via [readingPreferencesProvider].
class ReadingPreferencesCard extends ConsumerWidget {
  const ReadingPreferencesCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final prefs = ref.watch(readingPreferencesProvider);
    final notifier = ref.read(readingPreferencesProvider.notifier);

    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '字体大小倍率',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                ),
              ),
              const Spacer(),
              Text(
                '${(prefs.fontScale * 100).round()}%',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: palette.accent,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final scale in ReadingPreferences.fontScaleChoices)
                ChoiceChip(
                  label: Text('${(scale * 100).round()}%'),
                  selected: (prefs.fontScale - scale).abs() < 0.01,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => unawaited(notifier.setFontScale(scale)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),
          Text(
            '列表卡片密度',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final density in CardDensity.values)
                ChoiceChip(
                  label: Text(density.label),
                  selected: prefs.cardDensity == density,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      unawaited(notifier.setCardDensity(density)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),
          Text(
            '帖子每页楼层数',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final count in ReadingPreferences.postsPerPageChoices)
                ChoiceChip(
                  label: Text('$count 楼/页'),
                  selected: prefs.postsPerPage == count,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => unawaited(notifier.setPostsPerPage(count)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 4),
          SwitchListTile(
            key: const Key('settings_show_rec_reason_switch'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              '显示推荐来源',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: palette.inkPrimary,
              ),
            ),
            subtitle: Text(
              '在信息流卡片顶部显示「常看版块」「综合热门」等推荐理由',
              style: TextStyle(
                fontSize: 12,
                color: palette.inkSecondary,
              ),
            ),
            value: prefs.showRecommendationReason,
            onChanged: (v) =>
                unawaited(notifier.setShowRecommendationReason(v)),
          ),
        ],
      ),
      ),
    );
  }
}

/// Real on-disk image & avatar cache stats panel backed by
/// [mediaCacheStatsProvider] and [clearAllMediaCaches].
class MediaCacheStatsCard extends ConsumerStatefulWidget {
  const MediaCacheStatsCard({super.key});

  @override
  ConsumerState<MediaCacheStatsCard> createState() =>
      _MediaCacheStatsCardState();
}

class _MediaCacheStatsCardState extends ConsumerState<MediaCacheStatsCard> {
  bool _clearing = false;

  Future<void> _handleClearMediaCaches() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    try {
      clearFailedImageUrlCache();
      final freed = await clearAllMediaCaches(ref);
      // Force fresh read so UI reflects zero bytes immediately.
      ref.invalidate(mediaCacheStatsProvider);
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已清理图片与头像缓存（释放 ${freed.formattedTotal}）',
            kind: XToastKind.success,
          );
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '清理媒体缓存失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final statsAsync = ref.watch(mediaCacheStatsProvider);

    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.storage_rounded, size: 18, color: palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '持久化图片与头像缓存',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
              ),
              IconButton(
                tooltip: '重新统计',
                visualDensity: VisualDensity.compact,
                onPressed: () => ref.invalidate(mediaCacheStatsProvider),
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 18,
                  color: palette.inkSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          statsAsync.when(
            loading: () => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.folder_outlined,
                    size: 16,
                    color: palette.inkSecondary,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '正在统计真实磁盘缓存占用…',
                    style: TextStyle(fontSize: 12.5, color: palette.inkSecondary),
                  ),
                ],
              ),
            ),
            error: (_, __) => Text(
              '暂无法读取磁盘缓存占用',
              style: TextStyle(fontSize: 12.5, color: palette.inkSecondary),
            ),
            data: (stats) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  stats.summaryText,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _CacheMetricPill(
                      label: '头像缓存',
                      value:
                          '${stats.formattedAvatars} · ${stats.avatarFileCount} 个',
                    ),
                    _CacheMetricPill(
                      label: '帖子图片',
                      value:
                          '${stats.formattedMedia} · ${stats.mediaFileCount} 个',
                    ),
                    _CacheMetricPill(
                      label: '404 负缓存',
                      value: '${stats.negativeCacheEntries} 条',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              key: const Key('settings_clear_media_cache_btn'),
              onPressed: _clearing ? null : _handleClearMediaCaches,
              icon: _clearing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline_rounded, size: 17),
              label: const Text('清理图片与头像缓存'),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _CacheMetricPill extends StatelessWidget {
  const _CacheMetricPill({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(fontSize: 11, color: palette.inkSecondary),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

/// Modal dialog for configuring 9-group / 22-topic preferences
/// (`POST /api/preferences/topics`).
Future<void> showTopicsPreferencesSheet(
  BuildContext context, {
  required Map<String, String> initialTopics,
  required Future<Map<String, String>?> Function(String topic, String state)
      onUpdate,
}) async {
  var current = Map<String, String>.from(initialTopics);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final palette = ctx.xPalette;
        Future<void> select(String key, String next) async {
          final prev = current[key];
          setSheetState(() {
            if (next == 'clear') {
              current.remove(key);
            } else {
              current[key] = next;
            }
          });
          final updated = await onUpdate(key, next);
          if (!ctx.mounted) return;
          if (updated != null) {
            setSheetState(() => current = Map<String, String>.from(updated));
          } else {
            setSheetState(() {
              if (prev == null) {
                current.remove(key);
              } else {
                current[key] = prev;
              }
            });
          }
        }

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          maxChildSize: 0.94,
          minChildSize: 0.45,
          builder: (_, scrollCtrl) => Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        '话题兴趣偏好（9 组 · 22 细分）',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Divider(color: palette.divider, height: 1),
              Expanded(
                child: ListView.builder(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: kTopicGroupCatalog.length,
                  itemBuilder: (_, idx) {
                    final group = kTopicGroupCatalog[idx];
                    final groupState = current[group.preferenceKey] ?? 'clear';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: palette.divider),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          _TopicPrefRow(
                            title: group.label,
                            isGroup: true,
                            state: groupState,
                            onChanged: (next) =>
                                unawaited(select(group.preferenceKey, next)),
                          ),
                          const SizedBox(height: 6),
                          Divider(color: palette.divider, height: 1),
                          for (final t in group.topics)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: _TopicPrefRow(
                                title: t.label,
                                isGroup: false,
                                state: current[t.key] ?? 'clear',
                                onChanged: (next) =>
                                    unawaited(select(t.key, next)),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _TopicPrefRow extends StatelessWidget {
  const _TopicPrefRow({
    required this.title,
    required this.isGroup,
    required this.state,
    required this.onChanged,
  });

  final String title;
  final bool isGroup;
  final String state;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: isGroup ? 14 : 13,
              fontWeight: isGroup ? FontWeight.w800 : FontWeight.w500,
              color: palette.inkPrimary,
            ),
          ),
        ),
        Wrap(
          spacing: 4,
          children: <Widget>[
            for (final opt in const <(String, String)>[
              ('follow', '多看'),
              ('less', '少看'),
              ('mute', '屏蔽'),
            ])
              ChoiceChip(
                label: Text(opt.$2, style: const TextStyle(fontSize: 11.5)),
                selected: state == opt.$1,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: (selected) =>
                    onChanged(selected ? opt.$1 : 'clear'),
              ),
          ],
        ),
      ],
    );
  }
}

/// Modal sheet for configuring 10-dimension abstract style preferences
/// (`POST /api/preferences/styles`).
Future<void> showStylesPreferencesSheet(
  BuildContext context, {
  required Map<String, String> initialStyles,
  required Future<Map<String, String>?> Function(String style, String state)
      onUpdate,
}) async {
  var current = Map<String, String>.from(initialStyles);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final palette = ctx.xPalette;
        Future<void> select(String slug, String next) async {
          final prev = current[slug];
          setSheetState(() {
            if (next == 'clear') {
              current.remove(slug);
            } else {
              current[slug] = next;
            }
          });
          final updated = await onUpdate(slug, next);
          if (!ctx.mounted) return;
          if (updated != null) {
            setSheetState(() => current = Map<String, String>.from(updated));
          } else {
            setSheetState(() {
              if (prev == null) {
                current.remove(slug);
              } else {
                current[slug] = prev;
              }
            });
          }
        }

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.75,
          maxChildSize: 0.92,
          minChildSize: 0.45,
          builder: (_, scrollCtrl) => Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        '10 维内容画风偏好',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Divider(color: palette.divider, height: 1),
              Expanded(
                child: ListView.separated(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: kStyleDimCatalog.length,
                  separatorBuilder: (_, __) =>
                      Divider(color: palette.divider, height: 1),
                  itemBuilder: (_, idx) {
                    final spec = kStyleDimCatalog[idx];
                    final state = current[spec.slug] ?? 'clear';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  spec.label,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: palette.inkPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  spec.description,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Wrap(
                            spacing: 6,
                            children: <Widget>[
                              ChoiceChip(
                                label: const Text('多看'),
                                selected: state == 'more',
                                visualDensity: VisualDensity.compact,
                                onSelected: (sel) => unawaited(
                                  select(spec.slug, sel ? 'more' : 'clear'),
                                ),
                              ),
                              ChoiceChip(
                                label: const Text('少看'),
                                selected: state == 'less',
                                visualDensity: VisualDensity.compact,
                                onSelected: (sel) => unawaited(
                                  select(spec.slug, sel ? 'less' : 'clear'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Modal sheet for managing muted/favorited forums and followed/muted authors.
Future<void> showForumAuthorModerationSheet(
  BuildContext context, {
  required WidgetRef ref,
  required ForumModerationPreferences initialForumPrefs,
  required AuthorPreferencesState initialAuthorPrefs,
  required Map<int, String> forumNamesById,
  required VoidCallback onChanged,
}) async {
  var forumPrefs = initialForumPrefs;
  var authorPrefs = initialAuthorPrefs;

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final palette = ctx.xPalette;

        Future<void> clearForum(int fid, String action) async {
          try {
            await ref.read(fuckUestcClientProvider).setForumPreferenceItem(
                  forumId: fid,
                  action: action,
                );
            final refreshed = await ref
                .read(fuckUestcClientProvider)
                .fetchForumModerationPreferences();
            if (ctx.mounted) {
              setSheetState(() => forumPrefs = refreshed);
            }
            onChanged();
          } catch (_) {
            ref
                .read(xToastProvider.notifier)
                .show('更新版面偏好失败', kind: XToastKind.error);
          }
        }

        Future<void> clearAuthor(
          AuthorPreferenceEntry entry,
          String action,
        ) async {
          try {
            await ref.read(fuckUestcClientProvider).setAuthorPreferenceItem(
                  authorId: entry.authorId,
                  action: action,
                  authorName: entry.authorName,
                );
            final refreshed = await ref
                .read(fuckUestcClientProvider)
                .fetchAuthorPreferencesState();
            if (ctx.mounted) {
              setSheetState(() => authorPrefs = refreshed);
            }
            onChanged();
          } catch (_) {
            ref
                .read(xToastProvider.notifier)
                .show('更新作者偏好失败', kind: XToastKind.error);
          }
        }

        String forumTitle(int fid) {
          final fromItem = forumPrefs.items[fid]?.forumName ?? '';
          if (fromItem.isNotEmpty) return fromItem;
          return forumNamesById[fid] ?? '版面 #$fid';
        }

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          maxChildSize: 0.94,
          minChildSize: 0.45,
          builder: (_, scrollCtrl) => Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                child: Row(
                  children: <Widget>[
                    const Expanded(
                      child: Text(
                        '版面与作者屏蔽 / 关注管理',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Divider(color: palette.divider, height: 1),
              Expanded(
                child: ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: <Widget>[
                    _GroupLabel(
                      title: '已屏蔽版面 (${forumPrefs.muted.length})',
                    ),
                    if (forumPrefs.muted.isEmpty)
                      _EmptyHint(text: '暂无已屏蔽版面', palette: palette)
                    else
                      for (final fid in forumPrefs.muted)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(forumTitle(fid)),
                          subtitle: Text('版面 ID $fid'),
                          trailing: TextButton(
                            onPressed: () => unawaited(
                              clearForum(fid, 'unmute'),
                            ),
                            child: const Text('解除屏蔽'),
                          ),
                        ),
                    const SizedBox(height: 14),
                    _GroupLabel(
                      title: '已收藏版面 (${forumPrefs.favorites.length})',
                    ),
                    if (forumPrefs.favorites.isEmpty)
                      _EmptyHint(text: '暂无已收藏版面', palette: palette)
                    else
                      for (final fid in forumPrefs.favorites)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(forumTitle(fid)),
                          subtitle: Text('版面 ID $fid'),
                          trailing: TextButton(
                            onPressed: () => unawaited(
                              clearForum(fid, 'unfavorite'),
                            ),
                            child: const Text('取消收藏'),
                          ),
                        ),
                    const SizedBox(height: 14),
                    _GroupLabel(
                      title: '已屏蔽作者 (${authorPrefs.muted.length})',
                    ),
                    if (authorPrefs.muted.isEmpty)
                      _EmptyHint(text: '暂无已屏蔽作者', palette: palette)
                    else
                      for (final entry in authorPrefs.muted)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            unawaited(context.push('/author/${entry.authorId}'));
                          },
                          leading: XAvatar(
                            name: entry.displayName,
                            authorId: entry.authorId,
                            size: 32,
                          ),
                          title: Text(entry.displayName),
                          subtitle: Text('UID ${entry.authorId}'),
                          trailing: TextButton(
                            onPressed: () => unawaited(
                              clearAuthor(entry, 'unmute'),
                            ),
                            child: const Text('解除屏蔽'),
                          ),
                        ),
                    const SizedBox(height: 14),
                    _GroupLabel(
                      title: '已关注作者 (${authorPrefs.followed.length})',
                    ),
                    if (authorPrefs.followed.isEmpty)
                      _EmptyHint(text: '暂无已关注作者', palette: palette)
                    else
                      for (final entry in authorPrefs.followed)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          onTap: () {
                            Navigator.of(ctx).pop();
                            unawaited(context.push('/author/${entry.authorId}'));
                          },
                          leading: XAvatar(
                            name: entry.displayName,
                            authorId: entry.authorId,
                            size: 32,
                          ),
                          title: Text(entry.displayName),
                          subtitle: Text('UID ${entry.authorId}'),
                          trailing: TextButton(
                            onPressed: () => unawaited(
                              clearAuthor(entry, 'unfollow'),
                            ),
                            child: const Text('取消关注'),
                          ),
                        ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
          color: context.xPalette.accent,
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.text, required this.palette});

  final String text;
  final XPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 12.5, color: palette.inkSecondary),
      ),
    );
  }
}
