part of 'thread_screen.dart';

/// OP Post block with flush-right `#1楼` + `···`, full `SelectionArea` copy,
/// authenticated attachment chips (BUG-5), and ONE clean 5-slot X action bar.
class _OpPostBlock extends ConsumerWidget {
  const _OpPostBlock({
    required this.thread,
    required this.post,
    required this.activeFilter,
    required this.hepanUrl,
    required this.highlightQuery,
    required this.highlighted,
    required this.multiSelectMode,
    required this.selectedForCollage,
    required this.onToggleSelect,
    required this.onReplyTap,
    required this.onLikeTap,
    required this.onDislikeTap,
    required this.onBookmarkTap,
    required this.onStartCollage,
    required this.onExportFullMarkdown,
    this.onOnlyThisAuthor,
    this.onMuteAuthor,
    required this.onShowRevisions,
    required this.onQuoteJump,
    required this.onMentionNameTap,
  });

  final ThreadMeta thread;
  final PostItem post;
  final ThreadFilterState activeFilter;
  final String hepanUrl;
  final String highlightQuery;
  final bool highlighted;
  final bool multiSelectMode;
  final bool selectedForCollage;
  final VoidCallback onToggleSelect;
  final VoidCallback onReplyTap;
  final VoidCallback onLikeTap;
  final VoidCallback onDislikeTap;
  final VoidCallback onBookmarkTap;
  final VoidCallback onStartCollage;
  final VoidCallback onExportFullMarkdown;
  final VoidCallback? onOnlyThisAuthor;
  final VoidCallback? onMuteAuthor;
  final VoidCallback onShowRevisions;
  final void Function({int? threadId, int? floor, String? pid}) onQuoteJump;
  final void Function(String username) onMentionNameTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final parsed = BbCodeParser.parse(post.content);
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final scopeTag = 'op:${post.sourcePostId}';
    final extraImages = post.attachments
        .where((a) => a.isImage && !inlineIds.contains(a.attachmentId))
        .map(
          (a) => XMediaItem.fromAttachment(
            a,
            scopeTag: scopeTag,
          ),
        )
        .toList(growable: false);
    final inlineMedia = XBbCodeView.collectInlineMedia(
      parsed,
      scopeTag: scopeTag,
      attachments: post.attachments,
      config: config,
    );
    final fullGallery = <XMediaItem>[...inlineMedia, ...extraImages];
    final nonImageFiles =
        post.attachments.where((a) => !a.isImage).toList(growable: false);
    final fullTime = formatFullTimestamp(post.postedAt ?? thread.createdAt);
    final opAuthor = post.author.isNotEmpty
        ? post.author
        : (thread.author.isNotEmpty ? thread.author : '匿名用户');
    final opAuthorId = post.authorId ?? thread.authorId;
    final opAvatarUrl = post.avatarUrl ?? thread.avatarUrl;
    final sharePayload = XSharePayload(
      threadId: thread.threadId,
      subject: thread.subject,
      forumName: thread.forumName,
      author: opAuthor,
      authorId: opAuthorId,
      avatarUrl: opAvatarUrl,
      isAnonymous: post.isAnonymous,
      sequenceNo: 1,
      postedAt: post.postedAt ?? thread.createdAt,
      rawContent: post.content,
      supportCount: post.supportCount,
      replyCount: thread.replyCount,
      sourcePostId: post.sourcePostId,
      attachments: post.attachments,
      activeFilter: activeFilter,
    );

    final opCard = AnimatedContainer(
      duration: xMotionDuration(context, const Duration(milliseconds: 350)),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      decoration: BoxDecoration(
        color: highlighted
            ? palette.accentSoft.withValues(alpha: 0.38)
            : (selectedForCollage
                ? palette.accentSoft.withValues(alpha: 0.16)
                : palette.surface),
        border: Border(
          left: selectedForCollage
              ? BorderSide(color: palette.accent, width: 3)
              : BorderSide.none,
          bottom: BorderSide(color: palette.divider),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Author header + strictly flush-right #1楼 & more menu
          Row(
            children: <Widget>[
              if (multiSelectMode) ...<Widget>[
                Checkbox(
                  key: Key('x_collage_check_${post.sourcePostId}'),
                  value: selectedForCollage,
                  onChanged: (_) => onToggleSelect(),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 2),
              ],
              XAvatar(
                name: opAuthor,
                authorId: opAuthorId,
                avatarUrl: opAvatarUrl,
                size: 42,
                isAnonymous: post.isAnonymous ||
                    isAnonymousAuthor(name: opAuthor, authorId: opAuthorId),
                onTap: !post.isAnonymous && (opAuthorId ?? 0) > 0
                    ? () => context.push('/author/$opAuthorId')
                    : null,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: MouseRegion(
                            cursor: !post.isAnonymous && (opAuthorId ?? 0) > 0
                                ? SystemMouseCursors.click
                                : MouseCursor.defer,
                            child: GestureDetector(
                              key: const Key('x_op_author_name_tap'),
                              onTap: !post.isAnonymous && (opAuthorId ?? 0) > 0
                                  ? () => context.push('/author/$opAuthorId')
                                  : null,
                              child: Text(
                                opAuthor,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: palette.inkPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '楼主',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      thread.forumName,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '#1楼',
                style: TextStyle(
                  fontSize: 12,
                  color: palette.inkTertiary,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
              _PostMoreMenu(
                payload: sharePayload,
                hepanUrl: hepanUrl,
                isOp: true,
                revisionCount: post.revisionCount,
                onStartCollage: onStartCollage,
                onExportFullMarkdown: onExportFullMarkdown,
                onOnlyThisAuthor: onOnlyThisAuthor,
                onMuteAuthor: onMuteAuthor,
                onShowRevisions: onShowRevisions,
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Full Subject Title + Body inside SelectionArea for native copy
          SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  thread.subject,
                  style: TextStyle(
                    fontSize: 18.5,
                    fontWeight: FontWeight.w700,
                    height: 1.38,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                XBbCodeView(
                  document: parsed,
                  scopeTag: scopeTag,
                  attachments: post.attachments,
                  extraGalleryItems: extraImages,
                  highlightQuery: highlightQuery,
                  onQuoteJump: onQuoteJump,
                  onMentionNameTap: onMentionNameTap,
                  baseStyle: TextStyle(
                    fontSize: 15.5,
                    height: 1.62,
                    color: palette.inkPrimary,
                  ),
                ),
              ],
            ),
          ),

          if (extraImages.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            XMediaGrid(
              key: ValueKey<String>('op_media_${post.sourcePostId}'),
              items: extraImages,
              minSingleAspect: 1.0,
              maxSingleHeight: 300.0,
              maxCarouselHeight: 250.0,
              lightboxItems: fullGallery,
              lightboxIndexOffset: inlineMedia.length,
            ),
          ],

          if (nonImageFiles.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            ThreadAttachmentChips(attachments: nonImageFiles),
          ],

          if (thread.poll != null &&
              thread.poll!.options.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _PollCard(poll: thread.poll!),
          ],

          // Timestamp directly below body
          const SizedBox(height: 14),
          Text(
            <String>[
              if (fullTime.isNotEmpty) fullTime,
              if (thread.forumName.isNotEmpty) thread.forumName,
              '#${thread.threadId}',
            ].join(' · '),
            style: TextStyle(
              fontSize: 13,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),

          const SizedBox(height: 10),
          Divider(color: palette.divider, height: 1, thickness: 1),

          // Minimalist X 5-slot OP action bar spanning 100% edge-to-edge
          SizedBox(
            height: 44,
            child: Row(
              key: const Key('x_thread_op_unified_action_bar'),
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Transform.translate(
                  offset: const Offset(-7, 0),
                  child: XActionIconButton(
                    icon: Icons.chat_bubble_outline_rounded,
                    activeColor: palette.actionReply,
                    count: thread.replyCount,
                    tooltip: '回复',
                    semanticLabel: '回复 ${thread.replyCount}',
                    onTap: onReplyTap,
                  ),
                ),
                XActionIconButton(
                  icon: Icons.favorite_border_rounded,
                  activeIcon: Icons.favorite_rounded,
                  activeColor: palette.actionLike,
                  count: post.supportCount,
                  active: post.userReaction == 'support',
                  tooltip: '赞',
                  semanticLabel: '赞 ${post.supportCount}',
                  onTap: onLikeTap,
                ),
                XActionIconButton(
                  icon: Icons.thumb_down_outlined,
                  activeIcon: Icons.thumb_down_rounded,
                  activeColor: palette.actionDislike,
                  count: post.opposeCount,
                  active: post.userReaction == 'against',
                  tooltip: '踩',
                  semanticLabel: '踩 ${post.opposeCount}',
                  onTap: onDislikeTap,
                ),
                XActionIconButton(
                  icon: Icons.bookmark_border_rounded,
                  activeIcon: Icons.bookmark_rounded,
                  activeColor: palette.actionBookmark,
                  active: thread.bookmarked,
                  tooltip: thread.bookmarked ? '取消收藏' : '收藏',
                  semanticLabel: thread.bookmarked ? '已收藏' : '收藏',
                  onTap: onBookmarkTap,
                ),
                Transform.translate(
                  offset: const Offset(7, 0),
                  child: XActionIconButton(
                    icon: Icons.ios_share_rounded,
                    activeColor: palette.actionShare,
                    alignEnd: true,
                    tooltip: '图片分享 / 导出',
                    semanticLabel: '图片分享与导出',
                    onTap: () => showXShareSheet(
                      context,
                      payload: sharePayload,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!multiSelectMode) return opCard;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: Key('x_collage_card_${post.sourcePostId}'),
        behavior: HitTestBehavior.opaque,
        onTap: onToggleSelect,
        child: IgnorePointer(child: opCard),
      ),
    );
  }
}

class _PollCard extends StatelessWidget {
  const _PollCard({required this.poll});

  final PollInfo poll;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final total = poll.options.fold<int>(0, (sum, o) => sum + o.votes);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final opt in poll.options) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          opt.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      if (poll.hasVotes && opt.hasVotes) ...<Widget>[
                        const SizedBox(width: 8),
                        Text(
                          '${opt.votes} 票',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (poll.hasVotes && opt.hasVotes) ...<Widget>[
                    const SizedBox(height: 4),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: total > 0 ? (opt.votes / total).clamp(0.0, 1.0) : 0,
                        minHeight: 6,
                        backgroundColor: palette.divider,
                        valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          Text(
            '共 ${poll.totalVoters} 人参与 · ${poll.multiple ? '多选（最多 ${poll.maxChoices} 项）' : '单选'}${poll.expired ? ' · 已结束' : ''}',
            style: TextStyle(
              fontSize: 12,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }
}

class _PostMoreMenu extends ConsumerWidget {
  const _PostMoreMenu({
    required this.payload,
    required this.hepanUrl,
    this.isOp = false,
    this.revisionCount = 0,
    required this.onStartCollage,
    required this.onExportFullMarkdown,
    this.onOnlyThisAuthor,
    this.onMuteAuthor,
    required this.onShowRevisions,
  });

  final XSharePayload payload;
  final String hepanUrl;
  final bool isOp;
  final int revisionCount;
  final VoidCallback onStartCollage;
  final VoidCallback onExportFullMarkdown;
  final VoidCallback? onOnlyThisAuthor;
  final VoidCallback? onMuteAuthor;
  final VoidCallback onShowRevisions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);

    return PopupMenuButton<String>(
      tooltip: '更多操作',
      padding: EdgeInsets.zero,
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.divider),
      ),
      child: SizedBox(
        width: 26,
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
            case 'share_image':
              await showXShareSheet(context, payload: payload);
            case 'collage':
              onStartCollage();
            case 'only_author':
              onOnlyThisAuthor?.call();
            case 'revisions':
              onShowRevisions();
            case 'copy_text':
              await Clipboard.setData(ClipboardData(text: payload.plainText));
              ref.read(xToastProvider.notifier).show(
                    '已复制楼层正文',
                    kind: XToastKind.success,
                  );
            case 'export_full_md':
              onExportFullMarkdown();
            case 'copy_link':
              await Clipboard.setData(
                ClipboardData(text: payload.archiveUrl(config)),
              );
              ref.read(xToastProvider.notifier).show(
                    '已复制归档链接',
                    kind: XToastKind.success,
                  );
            case 'open_hepan':
              final uri = Uri.tryParse(hepanUrl);
              if (uri != null) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            case 'mute_author':
              onMuteAuthor?.call();
          }
        },
        itemBuilder: (context) => <PopupMenuEntry<String>>[
          PopupMenuItem<String>(
            value: 'share_image',
            child: Row(
              children: <Widget>[
                Icon(Icons.image_outlined, size: 17, color: palette.inkPrimary),
                const SizedBox(width: 10),
                const Text('图片分享'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'collage',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.collections_outlined,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('多选楼层拼图'),
              ],
            ),
          ),
          if (onOnlyThisAuthor != null)
            PopupMenuItem<String>(
              value: 'only_author',
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.person_search_outlined,
                    size: 17,
                    color: palette.inkPrimary,
                  ),
                  const SizedBox(width: 10),
                  const Text('只看 TA'),
                ],
              ),
            ),
          PopupMenuItem<String>(
            value: 'revisions',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.history_rounded,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                Text(
                  revisionCount > 0 ? '查看编辑历史 ($revisionCount)' : '查看编辑历史',
                ),
              ],
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: 'copy_text',
            child: Row(
              children: <Widget>[
                Icon(Icons.copy_rounded, size: 17, color: palette.inkPrimary),
                const SizedBox(width: 10),
                const Text('复制文字'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'export_full_md',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.description_outlined,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('导出完整 Markdown'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'copy_link',
            child: Row(
              children: <Widget>[
                Icon(Icons.link_rounded, size: 17, color: palette.inkPrimary),
                const SizedBox(width: 10),
                const Text('复制链接'),
              ],
            ),
          ),
          PopupMenuItem<String>(
            value: 'open_hepan',
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.open_in_new_rounded,
                  size: 17,
                  color: palette.inkPrimary,
                ),
                const SizedBox(width: 10),
                const Text('原站查看'),
              ],
            ),
          ),
          if (onMuteAuthor != null) ...<PopupMenuEntry<String>>[
            const PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'mute_author',
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.block_rounded,
                    size: 17,
                    color: palette.statusError,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    isOp ? '屏蔽楼主' : '屏蔽此作者',
                    style: TextStyle(color: palette.statusError),
                  ),
                ],
              ),
            ),
          ],
        ],
    );
  }
}
