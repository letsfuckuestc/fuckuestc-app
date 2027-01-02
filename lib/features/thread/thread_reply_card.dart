part of 'thread_screen.dart';

/// Reply floor tile featuring:
/// - `2px` vertical X conversation connector line (`palette.threadLine`)
/// - Strictly flush-right `#N楼` + `···` menu (solving misalignment!)
/// - Full `SelectionArea` native text selection & copy
/// - Non-image attachment cards with authenticated download (BUG-5!)
/// - Balanced X 5-slot action bar including rich-media Image Share
class _ReplyPostTile extends ConsumerWidget {
  const _ReplyPostTile({
    required this.thread,
    required this.post,
    required this.activeFilter,
    required this.highlightQuery,
    required this.highlighted,
    required this.hasTopConnector,
    required this.hasBottomConnector,
    required this.multiSelectMode,
    required this.selectedForCollage,
    required this.onToggleSelect,
    this.onQuoteExpand,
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
  final String highlightQuery;
  final bool highlighted;
  final bool hasTopConnector;
  final bool hasBottomConnector;
  final bool multiSelectMode;
  final bool selectedForCollage;
  final VoidCallback onToggleSelect;
  final VoidCallback? onQuoteExpand;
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
    final parsedRaw = BbCodeParser.parse(post.content);
    final hasDupQuote = post.replyTo != null &&
        parsedRaw.hasDuplicateLeadingQuote(
          pid: post.replyTo!.pid,
          floor: post.replyTo!.floor,
          author: post.replyTo!.author,
          snippet: post.replyTo!.snippet,
        );
    final parsed = hasDupQuote
        ? parsedRaw.mergeLeadingQuoteMetadata(
            pid: post.replyTo!.pid,
            floor: post.replyTo!.floor,
            author: post.replyTo!.author,
          )
        : parsedRaw;
    final showReplyToChip = post.replyTo != null && !hasDupQuote;
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final scopeTag = 'reply:${post.sourcePostId}';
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
    final timeStr = formatRelativeTime(post.postedAt);
    final isAnon = post.isAnonymous ||
        isAnonymousAuthor(name: post.author, authorId: post.authorId);
    final sharePayload = XSharePayload(
      threadId: thread.threadId,
      subject: thread.subject,
      forumName: thread.forumName,
      author: post.author,
      authorId: post.authorId,
      avatarUrl: post.avatarUrl,
      isAnonymous: isAnon,
      sequenceNo: post.sequenceNo,
      postedAt: post.postedAt,
      rawContent: post.content,
      replyTo: post.replyTo,
      supportCount: post.supportCount,
      sourcePostId: post.sourcePostId,
      attachments: post.attachments,
      activeFilter: activeFilter,
    );

    final replyCard = AnimatedContainer(
      duration: xMotionDuration(context, const Duration(milliseconds: 350)),
      decoration: BoxDecoration(
        color: highlighted
            ? palette.accentSoft.withValues(alpha: 0.40)
            : (selectedForCollage
                ? palette.accentSoft.withValues(alpha: 0.16)
                : null),
        border: Border(
          left: selectedForCollage
              ? BorderSide(color: palette.accent, width: 3)
              : BorderSide.none,
          bottom: BorderSide(color: palette.divider),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(15, 13, 15, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (multiSelectMode)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Checkbox(
                key: Key('x_collage_check_${post.sourcePostId}'),
                value: selectedForCollage,
                onChanged: (_) => onToggleSelect(),
                visualDensity: VisualDensity.compact,
              ),
            ),

          // P1-16: Avoid IntrinsicHeight double layout on every reply floor;
          // position the vertical thread connector inside a single-pass Stack.
          Expanded(
            child: Stack(
              children: <Widget>[
                if (hasBottomConnector)
                  Positioned(
                    left: 19,
                    top: hasTopConnector ? 52 : 44,
                    bottom: 0,
                    width: 2,
                    child: Container(
                      key: Key('x_thread_connector_${post.sourcePostId}'),
                      decoration: BoxDecoration(
                        color: palette.threadLine,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 40,
                      child: Column(
                        children: <Widget>[
                          if (hasTopConnector)
                            Container(
                              key: Key(
                                'x_thread_connector_top_${post.sourcePostId}',
                              ),
                              width: 2,
                              height: 8,
                              color: palette.threadLine,
                            ),
                          XAvatar(
                            name: post.author.isEmpty ? '匿名' : post.author,
                            authorId: post.authorId,
                            avatarUrl: post.avatarUrl,
                            isAnonymous: isAnon,
                            onTap: !isAnon && (post.authorId ?? 0) > 0
                                ? () => context.push('/author/${post.authorId}')
                                : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),

                    // Right body column
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                  // Author + badges + relative time + strictly flush-right #N楼 & ···
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Row(
                          children: <Widget>[
                            Flexible(
                              child: MouseRegion(
                                cursor: !isAnon && (post.authorId ?? 0) > 0
                                    ? SystemMouseCursors.click
                                    : MouseCursor.defer,
                                child: GestureDetector(
                                  onTap: !isAnon && (post.authorId ?? 0) > 0
                                      ? () => context
                                          .push('/author/${post.authorId}')
                                      : null,
                                  child: Text(
                                    post.author.isEmpty ? '匿名用户' : post.author,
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
                            ),
                            if (post.isOp) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '楼主',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ],
                            if (post.isLiveRealtime) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.statusConnected.withValues(
                                    alpha: 0.14,
                                  ),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '实时',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.statusConnected,
                                  ),
                                ),
                              ),
                            ],
                            if (post.essenceReason != null) ...<Widget>[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.statusWarning
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  post.essenceReason!,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.statusWarning,
                                  ),
                                ),
                              ),
                            ],
                            if (timeStr.isNotEmpty)
                              Text(
                                ' · $timeStr',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: palette.inkSecondary,
                                  fontFeatures: XTheme.tabularFigures,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '#${post.sequenceNo}楼',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                      _PostMoreMenu(
                        payload: sharePayload,
                        hepanUrl: config.hepanThreadUrl(thread.threadId),
                        revisionCount: post.revisionCount,
                        onStartCollage: onStartCollage,
                        onExportFullMarkdown: onExportFullMarkdown,
                        onOnlyThisAuthor: onOnlyThisAuthor,
                        onMuteAuthor: onMuteAuthor,
                        onShowRevisions: onShowRevisions,
                      ),
                    ],
                  ),

                  // Threaded replyTo chip (suppressed when the post's BBCode body
                  // already starts with a duplicate BbQuoteNode for the same floor)
                  if (showReplyToChip) ...<Widget>[
                    const SizedBox(height: 5),
                    GestureDetector(
                      onTap: onQuoteExpand,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surfaceElevated,
                            border: Border(
                              left: BorderSide(
                                color: palette.threadLine,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Text(
                            '回复 @${post.replyTo!.author}'
                            '${post.replyTo!.floor != null ? ' · #${post.replyTo!.floor}楼' : ''}'
                            '${post.replyTo!.snippet.isNotEmpty ? '：${post.replyTo!.snippet}' : ''}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: palette.inkSecondary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 5),

                  // Floor body (fully selectable & copyable via SelectionArea!)
                  SelectionArea(
                    child: XBbCodeView(
                      document: parsed,
                      scopeTag: scopeTag,
                      attachments: post.attachments,
                      extraGalleryItems: extraImages,
                      highlightQuery: highlightQuery,
                      onQuoteJump: onQuoteJump,
                      onMentionNameTap: onMentionNameTap,
                      baseStyle: TextStyle(
                        fontSize: 15,
                        height: 1.58,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),

                  if (extraImages.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 9),
                    XMediaGrid(
                      key: ValueKey<String>('reply_media_${post.sourcePostId}'),
                      items: extraImages,
                      minSingleAspect: 1.0,
                      maxSingleHeight: 280.0,
                      lightboxItems: fullGallery,
                      lightboxIndexOffset: inlineMedia.length,
                    ),
                  ],

                  // BUG-5 fix: render non-image attachment cards on reply floors too!
                  if (nonImageFiles.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    ThreadAttachmentChips(attachments: nonImageFiles),
                  ],

                  const SizedBox(height: 5),

                  // Full-width edge-to-edge X 5-slot reply action bar
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Transform.translate(
                        offset: const Offset(-5, 0),
                        child: XActionIconButton(
                          icon: Icons.chat_bubble_outline_rounded,
                          activeColor: palette.actionReply,
                          count: post.crossReplyCount > 0
                              ? post.crossReplyCount
                              : null,
                          iconSize: 17,
                          compact: true,
                          tooltip: '回复此楼层',
                          semanticLabel: '回复 #${post.sequenceNo}楼',
                          onTap: onReplyTap,
                        ),
                      ),
                      XActionIconButton(
                        icon: Icons.favorite_border_rounded,
                        activeIcon: Icons.favorite_rounded,
                        activeColor: palette.actionLike,
                        count: post.supportCount,
                        active: post.userReaction == 'support',
                        iconSize: 17,
                        compact: true,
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
                        iconSize: 17,
                        compact: true,
                        tooltip: '踩',
                        semanticLabel: '踩 ${post.opposeCount}',
                        onTap: onDislikeTap,
                      ),
                      XActionIconButton(
                        icon: Icons.bookmark_border_rounded,
                        activeIcon: Icons.bookmark_rounded,
                        activeColor: palette.actionBookmark,
                        active: post.bookmarked,
                        iconSize: 17,
                        compact: true,
                        tooltip: post.bookmarked ? '取消收藏楼层' : '收藏楼层',
                        semanticLabel: '收藏楼层',
                        onTap: onBookmarkTap,
                      ),
                      Transform.translate(
                        offset: const Offset(5, 0),
                        child: XActionIconButton(
                          icon: Icons.ios_share_rounded,
                          activeColor: palette.actionShare,
                          iconSize: 16.5,
                          compact: true,
                          alignEnd: true,
                          tooltip: '图片分享 / 导出',
                          semanticLabel: '分享 #${post.sequenceNo}楼',
                          onTap: () => showXShareSheet(
                            context,
                            payload: sharePayload,
                          ),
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
        ],
      ),
    );
    if (!multiSelectMode) return replyCard;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: Key('x_collage_card_${post.sourcePostId}'),
        behavior: HitTestBehavior.opaque,
        onTap: onToggleSelect,
        child: IgnorePointer(child: replyCard),
      ),
    );
  }
}
