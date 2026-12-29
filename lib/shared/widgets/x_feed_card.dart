import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../state/app_state.dart';
import '../utils/time_format.dart';
import 'x_avatar.dart';
import 'x_lightbox.dart';
import 'x_media_grid.dart';
import 'x_pressable.dart';
import 'x_toast.dart';

/// Faithful X (Twitter) timeline card for [FeedCardItem]:
/// - `40×40` circular avatar
/// - Author + forum pill + relative time + `···` menu (不感兴趣 / 复制河畔链接 / 原站打开)
/// - `15.5px` SemiBold title + 2–3 line excerpt
/// - 1/2/3/4 rounded `16px` [XMediaGrid]
/// - Bottom 5-slot action row (`回复 / 分享 / 赞 / 踩 / 收藏`) with
///   `FontFeature.tabularFigures()`, `120ms kEaseOut` press scale (`0.94 -> 1.0`),
///   and desktop mouse-only hover tint.
class XFeedCard extends ConsumerWidget {
  const XFeedCard({
    super.key,
    required this.item,
    this.highlighted = false,
    this.onTap,
    this.onReplyTap,
    this.onLikeTap,
    this.onDislikeTap,
    this.onBookmarkTap,
    this.onNotInterested,
    this.onForumTap,
    this.onAuthorTap,
  });

  final FeedCardItem item;
  final bool highlighted;
  final VoidCallback? onTap;
  final VoidCallback? onReplyTap;
  final VoidCallback? onLikeTap;
  final VoidCallback? onDislikeTap;
  final VoidCallback? onBookmarkTap;
  final VoidCallback? onNotInterested;
  final VoidCallback? onForumTap;
  final VoidCallback? onAuthorTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final density = ref.watch(
      readingPreferencesProvider.select((p) => p.cardDensity),
    );
    final (topPad, bottomPad) = switch (density) {
      CardDensity.compact => (8.0, 4.0),
      CardDensity.standard => (12.0, 8.0),
      CardDensity.comfortable => (16.0, 12.0),
    };
    final isAnon = isAnonymousAuthor(name: item.author, authorId: item.authorId);
    final timeStr = formatRelativeTime(item.latestPostAt ?? item.createdAt);

    final mediaItems = item.images
        .map(
          (img) => XMediaItem.fromFeedImage(
            img,
            scopeTag: 'feed:${item.threadId}',
          ),
        )
        .toList(growable: false);

    return XHoverSurface(
      normalColor: highlighted
          ? palette.accentSoft.withValues(alpha: 0.45)
          : palette.surface,
      hoverColor: palette.surfaceHover,
      onTap: onTap ?? () => context.push('/thread/${item.threadId}'),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(color: palette.divider),
            left: highlighted
                ? BorderSide(color: palette.accent, width: 3)
                : BorderSide.none,
          ),
        ),
        padding: EdgeInsets.fromLTRB(
          highlighted ? 13 : 16,
          topPad,
          16,
          bottomPad,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (item.whyShown != null && item.whyShown!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 34, bottom: 6),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.auto_awesome_rounded,
                      size: 13,
                      color: palette.inkSecondary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        item.whyShown!,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.inkSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: XAvatar(
                    name: item.author,
                    authorId: item.authorId,
                    avatarUrl: item.avatarUrl,
                    isAnonymous: isAnon,
                    onTap: !isAnon && (item.authorId ?? 0) > 0
                        ? (onAuthorTap ??
                            () => context.push('/author/${item.authorId}'))
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // Header: Author + Forum/Topic pills + Relative time + flush-right More menu
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Row(
                              children: <Widget>[
                                Flexible(
                                  child: GestureDetector(
                                    onTap: !isAnon && (item.authorId ?? 0) > 0
                                        ? (onAuthorTap ??
                                            () => context.push(
                                                  '/author/${item.authorId}',
                                                ))
                                        : null,
                                    child: Text(
                                      item.author.isEmpty
                                          ? '匿名用户'
                                          : item.author,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.inkPrimary,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                                if (item.forumName.isNotEmpty) ...<Widget>[
                                  const SizedBox(width: 6),
                                  Flexible(
                                    flex: 0,
                                    child: GestureDetector(
                                      onTap: onForumTap ??
                                          () => context.go(
                                                '/forums?fid=${item.forumId}',
                                              ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: palette.surfaceElevated,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          border: Border.all(
                                            color: palette.divider,
                                          ),
                                        ),
                                        child: Text(
                                          item.forumName,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: palette.inkSecondary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                                if (timeStr.isNotEmpty) ...<Widget>[
                                  Text(
                                    ' · $timeStr',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: palette.inkSecondary,
                                      fontFeatures: XTheme.tabularFigures,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 4),
                          Transform.translate(
                            offset: const Offset(6, 0),
                            child: _FeedMoreMenu(
                              item: item,
                              hepanUrl: config.hepanThreadUrl(item.threadId),
                              onNotInterested: onNotInterested,
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 3),

                      // Selectable Subject title (15.5px SemiBold) + Excerpt (2–3 lines)
                      SelectionArea(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              item.subject,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                height: 1.36,
                                color: palette.inkPrimary,
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (item.excerpt.trim().isNotEmpty) ...<Widget>[
                              const SizedBox(height: 4),
                              Text(
                                item.excerpt.trim(),
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.44,
                                  color: palette.inkSecondary,
                                ),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),

                      // Media Grid (1/2/3/4 rounded 16px)
                      if (mediaItems.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 10),
                        XMediaGrid(items: mediaItems),
                      ],

                      // Topic badge + Reading progress watermark pills (wrapped safely for narrow viewports)
                      if ((item.topicLabel != null &&
                              item.topicLabel!.isNotEmpty &&
                              item.topicLabel != item.forumName) ||
                          (item.readProgress != null &&
                              item.readProgress!.unreadReplies > 0)) ...<Widget>[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: <Widget>[
                            if (item.topicLabel != null &&
                                item.topicLabel!.isNotEmpty &&
                                item.topicLabel != item.forumName)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.surfaceElevated,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: palette.divider),
                                ),
                                child: Text(
                                  '# ${item.topicLabel!}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                              ),
                            if (item.readProgress != null &&
                                item.readProgress!.unreadReplies > 0)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '读到 #${item.readProgress!.lastFloor} · '
                                  '${item.readProgress!.unreadReplies} 条新回复',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: palette.accent,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],

                      const SizedBox(height: 4),

                      // Bottom 5-slot X action row: 回复 / 分享 / 赞(心形) / 踩 / 收藏
                      // Optical -7px left offset aligns the first icon glyph flush
                      // with author name & body text above it (per X spec).
                      Transform.translate(
                        offset: const Offset(-7, 0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            XActionIconButton(
                              icon: Icons.chat_bubble_outline_rounded,
                              activeColor: palette.actionReply,
                              count: item.replyCount,
                              tooltip: '回复',
                              semanticLabel: '回复 ${item.replyCount}',
                              onTap: onReplyTap ??
                                  onTap ??
                                  () =>
                                      context.push('/thread/${item.threadId}'),
                            ),
                            XActionIconButton(
                              icon: Icons.share_outlined,
                              activeColor: palette.actionShare,
                              tooltip: '复制河畔链接',
                              semanticLabel: '分享',
                              onTap: () async {
                                final url =
                                    config.hepanThreadUrl(item.threadId);
                                await Clipboard.setData(
                                  ClipboardData(text: url),
                                );
                                ref.read(xToastProvider.notifier).show(
                                      '已复制河畔原帖链接',
                                      kind: XToastKind.success,
                                    );
                              },
                            ),
                            XActionIconButton(
                              icon: Icons.favorite_border_rounded,
                              activeIcon: Icons.favorite_rounded,
                              activeColor: palette.actionLike,
                              count: item.supportCount,
                              active: item.userReaction == 'support',
                              tooltip: '赞',
                              semanticLabel: '赞 ${item.supportCount}',
                              onTap: onLikeTap,
                            ),
                            XActionIconButton(
                              icon: Icons.thumb_down_outlined,
                              activeIcon: Icons.thumb_down_rounded,
                              activeColor: palette.actionDislike,
                              count: item.opposeCount,
                              active: item.userReaction == 'against',
                              tooltip: '踩',
                              semanticLabel: '踩 ${item.opposeCount}',
                              onTap: onDislikeTap,
                            ),
                            XActionIconButton(
                              icon: Icons.bookmark_border_rounded,
                              activeIcon: Icons.bookmark_rounded,
                              activeColor: palette.actionBookmark,
                              active: item.bookmarked,
                              tooltip: item.bookmarked ? '取消收藏' : '收藏',
                              semanticLabel: item.bookmarked ? '已收藏' : '收藏',
                              onTap: onBookmarkTap,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FeedMoreMenu extends ConsumerWidget {
  const _FeedMoreMenu({
    required this.item,
    required this.hepanUrl,
    this.onNotInterested,
  });

  final FeedCardItem item;
  final String hepanUrl;
  final VoidCallback? onNotInterested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    return PopupMenuButton<String>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      icon: Icon(
        Icons.more_horiz_rounded,
        size: 18,
        color: palette.inkSecondary,
      ),
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.divider),
      ),
      onSelected: (value) async {
        switch (value) {
          case 'not_interested':
            onNotInterested?.call();
          case 'copy_link':
            await Clipboard.setData(ClipboardData(text: hepanUrl));
            ref.read(xToastProvider.notifier).show(
                  '已复制河畔原帖链接',
                  kind: XToastKind.success,
                );
          case 'open_hepan':
            final uri = Uri.tryParse(hepanUrl);
            if (uri != null) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          case 'view_author':
            if ((item.authorId ?? 0) > 0 && context.mounted) {
              await context.push('/author/${item.authorId}');
            }
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        if (onNotInterested != null)
          PopupMenuItem<String>(
            value: 'not_interested',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.sentiment_dissatisfied_outlined,
                  size: 18,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('不感兴趣'),
              ],
            ),
          ),
        PopupMenuItem<String>(
          value: 'copy_link',
          child: Row(
            children: <Widget>[
              Icon(Icons.link_rounded, size: 18, color: palette.inkPrimary),
              const SizedBox(width: 10),
              const Text('复制河畔链接'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'open_hepan',
          child: Row(
            children: <Widget>[
              Icon(
                Icons.open_in_new_rounded,
                size: 18,
                color: palette.inkPrimary,
              ),
              const SizedBox(width: 10),
              const Text('在清水河畔打开'),
            ],
          ),
        ),
        if ((item.authorId ?? 0) > 0)
          PopupMenuItem<String>(
            value: 'view_author',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.person_outline_rounded,
                  size: 18,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                Text('查看 @${item.author}'),
              ],
            ),
          ),
      ],
    );
  }
}
