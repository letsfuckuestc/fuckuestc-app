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
    final showRecommendationReason = ref.watch(
      showRecommendationReasonProvider,
    );
    final isWide = MediaQuery.sizeOf(context).width >= 720.0;
    final (topPad, bottomPad) = switch (density) {
      CardDensity.compact => (isWide ? 9.0 : 7.0, isWide ? 4.0 : 2.0),
      CardDensity.standard => (isWide ? 12.0 : 10.0, isWide ? 6.0 : 4.0),
      CardDensity.comfortable => (isWide ? 14.0 : 13.0, isWide ? 8.0 : 7.0),
    };
    final sidePad = isWide ? 16.0 : 12.0;
    final avatarGutter = isWide ? 12.0 : 10.0;
    final isAnon = isAnonymousAuthor(name: item.author, authorId: item.authorId);
    final timeStr = formatRelativeTime(item.latestPostAt ?? item.createdAt);
    final cleanSubject = item.subject.trim();
    final cleanExcerpt = item.excerpt.trim();
    final showExcerpt = cleanExcerpt.isNotEmpty && cleanExcerpt != cleanSubject;
    final bodyInk = palette.isDark
        ? palette.inkPrimary.withValues(alpha: 0.88)
        : const Color(0xFF1F2933);

    final mediaItems = item.images
        .map(
          (img) => XMediaItem.fromFeedImage(
            img,
            scopeTag: 'feed:${item.threadId}',
          ),
        )
        .toList(growable: false);

    return RepaintBoundary(
      child: XHoverSurface(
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
            highlighted ? sidePad - 3 : sidePad,
            topPad,
            sidePad,
            bottomPad,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Optional recommendation source line (default OFF; aligned on
              // exact X avatar-column + text-column optical axes when enabled).
              if (showRecommendationReason &&
                  item.whyShown != null &&
                  item.whyShown!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 5),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 40,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Icon(
                            Icons.auto_awesome_rounded,
                            size: 13,
                            color: palette.inkSecondary,
                          ),
                        ),
                      ),
                      SizedBox(width: avatarGutter),
                      Expanded(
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

              // Authentic X 2-column geometry: 12px edge + 40px circular avatar
              // + 10px gutter, zero pill clutter so vertical weight matches X.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  XAvatar(
                    name: item.author,
                    authorId: item.authorId,
                    avatarUrl: item.avatarUrl,
                    size: 40,
                    isAnonymous: isAnon,
                    onTap: !isAnon && (item.authorId ?? 0) > 0
                        ? (onAuthorTap ??
                            () => context.push('/author/${item.authorId}'))
                        : null,
                  ),
                  SizedBox(width: avatarGutter),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        // Single-line compact X header: Bold Name + muted Forum · Time + flush-right ···
                        // Height strictly matches text line (~20dp) so author aligns flush-top with avatar!
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Row(
                                children: <Widget>[
                                  Flexible(
                                    flex: 3,
                                    child: MouseRegion(
                                      cursor: !isAnon && (item.authorId ?? 0) > 0
                                          ? SystemMouseCursors.click
                                          : MouseCursor.defer,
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
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            height: 1.2,
                                            color: palette.inkPrimary,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (item.forumName.isNotEmpty) ...<Widget>[
                                    Text(
                                      ' · ',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        height: 1.2,
                                        color: palette.inkSecondary,
                                      ),
                                    ),
                                    Flexible(
                                      flex: 2,
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.click,
                                        child: GestureDetector(
                                          onTap: onForumTap ??
                                              () => context.go(
                                                    '/forums?fid=${item.forumId}',
                                                  ),
                                          child: Text(
                                            item.forumName,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w400,
                                              height: 1.2,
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
                                    Flexible(
                                      flex: 2,
                                      child: Text(
                                        ' · $timeStr',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          height: 1.2,
                                          color: palette.inkSecondary,
                                          fontFeatures: XTheme.tabularFigures,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Transform.translate(
                              offset: const Offset(4, 0),
                              child: _FeedMoreMenu(
                                item: item,
                                hepanUrl:
                                    config.hepanThreadUrl(item.threadId),
                                onNotInterested: onNotInterested,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 2),

                        // Crisp title + high-contrast tight excerpt (deduped if identical to title)
                        Text(
                          item.subject,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            height: 1.3,
                            color: palette.inkPrimary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (showExcerpt) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            cleanExcerpt,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.36,
                              color: bodyInk,
                            ),
                            maxLines: mediaItems.isEmpty ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],

                        // Full-width wide single image OR horizontal swipeable carousel
                        if (mediaItems.isNotEmpty) ...<Widget>[
                          const SizedBox(height: 7),
                          XMediaGrid(items: mediaItems),
                        ],

                        // Unread progress indicator (minimal inline accent text)
                        if (item.readProgress != null &&
                            item.readProgress!.unreadReplies > 0) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            '读到 #${item.readProgress!.lastFloor} · '
                            '${item.readProgress!.unreadReplies} 条新回复',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ],

                        const SizedBox(height: 2),

                        // Bottom 5-slot X action row spanning 100% edge-to-edge (compact X height)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Transform.translate(
                              offset: const Offset(-5, 0),
                              child: XActionIconButton(
                                icon: Icons.chat_bubble_outline_rounded,
                                activeColor: palette.actionReply,
                                count: item.replyCount,
                                iconSize: 17.5,
                                compact: true,
                                tooltip: '回复',
                                semanticLabel: '回复 ${item.replyCount}',
                                onTap: onReplyTap ??
                                    onTap ??
                                    () => context
                                        .push('/thread/${item.threadId}'),
                              ),
                            ),
                            XActionIconButton(
                              icon: Icons.share_outlined,
                              activeColor: palette.actionShare,
                              iconSize: 17.5,
                              compact: true,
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
                              iconSize: 17.5,
                              compact: true,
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
                              iconSize: 17.5,
                              compact: true,
                              tooltip: '踩',
                              semanticLabel: '踩 ${item.opposeCount}',
                              onTap: onDislikeTap,
                            ),
                            Transform.translate(
                              offset: const Offset(5, 0),
                              child: XActionIconButton(
                                icon: Icons.bookmark_border_rounded,
                                activeIcon: Icons.bookmark_rounded,
                                activeColor: palette.actionBookmark,
                                active: item.bookmarked,
                                iconSize: 17.5,
                                compact: true,
                                alignEnd: true,
                                tooltip: item.bookmarked ? '取消收藏' : '收藏',
                                semanticLabel: item.bookmarked ? '已收藏' : '收藏',
                                onTap: onBookmarkTap,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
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
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.divider),
      ),
      child: SizedBox(
        width: 28,
        height: 20,
        child: Center(
          child: Icon(
            Icons.more_horiz_rounded,
            size: 17,
            color: palette.inkSecondary,
          ),
        ),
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
