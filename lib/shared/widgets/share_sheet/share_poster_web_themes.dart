part of 'share_poster_widget.dart';

extension _XShareCardWebThemes on XShareCardCanvas {
  /// Web Theme 1: 对话串 (Twitter/即刻 high-density connected card)
  Widget _buildWebThreadCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    final outer = _isWide ? 20.0 : 12.0;
    final padX = _isWide ? 22.0 : 16.0;
    final bgStart =
        palette.isDark ? const Color(0xFF0A0B0E) : const Color(0xFFF3F5F8);
    final bgEnd =
        palette.isDark ? const Color(0xFF08090C) : const Color(0xFFE8ECF2);
    final cardBg =
        palette.isDark ? const Color(0xFF121417) : const Color(0xFFFFFFFF);
    final topBarBg =
        palette.isDark ? const Color(0xFF181B20) : const Color(0xFFF7F9FA);

    return Container(
      key: const Key('x_share_card_webThread'),
      padding: EdgeInsets.all(outer),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[bgStart, bgEnd],
        ),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: palette.divider),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.45 : 0.08),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Top context bar
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: padX,
                vertical: _isWide ? 12 : 10,
              ),
              decoration: BoxDecoration(
                color: topBarBg,
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      entries.length == 1 && entries.first.sequenceNo == 1
                          ? (payload.forumName.isNotEmpty
                              ? payload.forumName
                              : '清水河畔')
                          : payload.subject,
                      style: TextStyle(
                        fontSize: _isWide ? 14 : 13,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (!hideMirror) ...<Widget>[
                    const XBrandIcon(size: 18),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    '#${payload.threadId}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.inkTertiary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: EdgeInsets.fromLTRB(padX, 16, padX, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (entries.length == 1 && entries.first.sequenceNo == 1) ...<Widget>[
                    Text(
                      payload.subject,
                      style: TextStyle(
                        fontSize: _isWide ? 20 : 17,
                        fontWeight: FontWeight.w800,
                        height: 1.36,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  for (var i = 0; i < entries.length; i++) ...<Widget>[
                    _buildConnectedFloorRow(
                      context,
                      palette,
                      entries[i],
                      showConnectorBelow: i < entries.length - 1,
                    ),
                    if (i < entries.length - 1) const SizedBox(height: 12),
                  ],
                  const SizedBox(height: 14),
                  _buildFooter(palette, targetUrl, footerDisplayUrl),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectedFloorRow(
    BuildContext context,
    XPalette palette,
    XSharePostEntry entry, {
    required bool showConnectorBelow,
  }) {
    final fullTime = formatFullTimestamp(entry.postedAt);
    return Stack(
      children: <Widget>[
        if (showConnectorBelow)
          Positioned(
            left: 17,
            top: 40,
            bottom: 0,
            width: 2,
            child: ColoredBox(color: palette.threadLine),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            XAvatar(
              name: entry.displayAuthor,
              authorId: entry.authorId,
              avatarUrl: entry.avatarUrl,
              isAnonymous: entry.isAnonymous,
              size: 36,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          entry.displayAuthor,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: palette.inkPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (entry.isOp) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accent,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            '楼主',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: palette.onAccent,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 6),
                      Text(
                        '#${entry.sequenceNo}${fullTime.isNotEmpty ? ' · $fullTime' : ''}',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _buildEntryBodyAndMedia(
                    context,
                    palette,
                    entry,
                    fontSize: _isWide ? 15.5 : 14.5,
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Web Theme 2: 画框卡片 (Shots/Poet matte studio framed card)
  Widget _buildWebFrameCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    final outer = _isWide ? 26.0 : 14.0;
    final padX = _isWide ? 26.0 : 18.0;
    final bgTop =
        palette.isDark ? const Color(0xFF14171D) : const Color(0xFFEEF1F6);
    final bgBot =
        palette.isDark ? const Color(0xFF090B0E) : const Color(0xFFE2E7F0);
    final frameCard =
        palette.isDark ? const Color(0xFF16181C) : const Color(0xFFFFFFFF);
    final frameBorder = palette.isDark
        ? const Color(0xFF2B2F37)
        : const Color(0xFFDCE2EC);
    final lead = entries.first;

    return Container(
      key: const Key('x_share_card_webFrame'),
      padding: EdgeInsets.all(outer),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[bgTop, bgBot],
        ),
      ),
      child: Container(
        padding: EdgeInsets.all(padX),
        decoration: BoxDecoration(
          color: frameCard,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: frameBorder),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: palette.isDark ? 0.5 : 0.10),
              blurRadius: 26,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Author-first studio header
            Row(
              children: <Widget>[
                XAvatar(
                  name: lead.displayAuthor,
                  authorId: lead.authorId,
                  avatarUrl: lead.avatarUrl,
                  isAnonymous: lead.isAnonymous,
                  size: 40,
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              lead.displayAuthor,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: palette.inkPrimary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (lead.isOp) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: palette.accent,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '楼主',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: palette.onAccent,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        <String>[
                          if (payload.forumName.isNotEmpty) payload.forumName,
                          '#${lead.sequenceNo}',
                          if (formatFullTimestamp(lead.postedAt).isNotEmpty)
                            formatFullTimestamp(lead.postedAt),
                        ].join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!hideMirror)
                  const XBrandIcon(size: 22)
                else
                  Text(
                    '#${payload.threadId}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: palette.inkTertiary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              payload.subject,
              style: TextStyle(
                fontSize: _isWide ? 18.5 : 16.5,
                fontWeight: FontWeight.w700,
                height: 1.38,
                color: palette.inkPrimary,
              ),
            ),
            const SizedBox(height: 12),
            if (entries.length == 1)
              _buildEntryBodyAndMedia(
                context,
                palette,
                lead,
                fontSize: _isWide ? 15.5 : 14.5,
              )
            else
              for (var i = 0; i < entries.length; i++) ...<Widget>[
                if (i > 0) ...<Widget>[
                  const SizedBox(height: 12),
                  Divider(color: palette.divider, height: 1),
                  const SizedBox(height: 12),
                ],
                _buildEntryBlock(context, palette, entries[i]),
              ],
            const SizedBox(height: 16),
            _buildFooter(palette, targetUrl, footerDisplayUrl),
          ],
        ),
      ),
    );
  }

  /// Web Theme 3: 书摘卡片 (WeRead / New Yorker warm archival serif paper)
  Widget _buildWebBookCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    final isDark = palette.isDark;
    final paperBg = isDark ? const Color(0xFF0E0E0D) : const Color(0xFFEFEBE3);
    final paperCard =
        isDark ? const Color(0xFF161514) : const Color(0xFFFCFBF8);
    final paperBorder =
        isDark ? const Color(0xFF2D2A26) : const Color(0xFFDDD5C7);
    final paperInk =
        isDark ? const Color(0xFFECE8E0) : const Color(0xFF1A1815);
    final paperInk2 =
        isDark ? const Color(0xFFC2BBB0) : const Color(0xFF4A453D);
    final paperInk3 =
        isDark ? const Color(0xFF8B8478) : const Color(0xFF7A746A);
    final vermilion =
        isDark ? const Color(0xFFDF6451) : const Color(0xFFBD3424);
    final outer = _isWide ? 24.0 : 12.0;
    final padX = _isWide ? 38.0 : 22.0;
    final lead = entries.first;

    return Container(
      key: const Key('x_share_card_webBook'),
      padding: EdgeInsets.all(outer),
      color: paperBg,
      child: Container(
        padding: EdgeInsets.fromLTRB(padX, _isWide ? 28 : 20, padX, 20),
        decoration: BoxDecoration(
          color: paperCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: paperBorder),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.07),
              blurRadius: 18,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Vermilion editorial rubric top bar
            Row(
              children: <Widget>[
                Container(width: 7, height: 7, color: vermilion),
                const SizedBox(width: 8),
                Text(
                  payload.forumName.isNotEmpty ? payload.forumName : '清水河畔',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: paperInk3,
                  ),
                ),
                const Spacer(),
                Text(
                  '#${payload.threadId}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: paperInk3,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Divider(color: paperBorder, height: 1),
            SizedBox(height: _isWide ? 22 : 16),

            for (var i = 0; i < entries.length; i++) ...<Widget>[
              if (i > 0) ...<Widget>[
                const SizedBox(height: 14),
                Divider(color: paperBorder, height: 1),
                const SizedBox(height: 14),
              ],
              _buildEntryBodyAndMedia(
                context,
                palette,
                entries[i],
                fontSize: entries.length == 1
                    ? (_isWide ? 18.0 : 16.0)
                    : (_isWide ? 15.5 : 14.5),
                textColor: paperInk,
                fontFamily: 'serif',
                lineHeight: 1.74,
              ),
              if (entries.length > 1) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  '—— ${entries[i].displayAuthor} (#${entries[i].sequenceNo}楼)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: paperInk2,
                  ),
                ),
              ],
            ],

            SizedBox(height: _isWide ? 24 : 18),
            // Editorial signature attribution
            Row(
              children: <Widget>[
                Container(width: 20, height: 2, color: vermilion),
                const SizedBox(width: 10),
                XAvatar(
                  name: lead.displayAuthor,
                  authorId: lead.authorId,
                  avatarUrl: lead.avatarUrl,
                  isAnonymous: lead.isAnonymous,
                  size: 30,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${lead.displayAuthor}${lead.isOp ? '（楼主）' : ''}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: paperInk,
                        ),
                      ),
                      Text(
                        '《${payload.subject}》· #${lead.sequenceNo}楼',
                        style: TextStyle(fontSize: 12, color: paperInk3),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 18),
            _buildFooter(
              palette,
              targetUrl,
              footerDisplayUrl,
              dividerColor: paperBorder,
              primaryColor: paperInk2,
              secondaryColor: paperInk3,
            ),
          ],
        ),
      ),
    );
  }

  /// Web Theme 4: 刊物特稿 (Monocle / Substack Swiss double-rule broadsheet)
  Widget _buildWebEditorialCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    final isDark = palette.isDark;
    final swissBg = isDark ? const Color(0xFF0E1013) : const Color(0xFFFFFFFF);
    final swissRuleStrong =
        isDark ? const Color(0xFFECEEF0) : const Color(0xFF111418);
    final swissAccent =
        isDark ? const Color(0xFF4CB5F9) : const Color(0xFF0D5AA7);
    final padX = _isWide ? 40.0 : 20.0;
    final padTop = _isWide ? 30.0 : 20.0;
    final lead = entries.first;
    final fullTime = formatFullTimestamp(lead.postedAt);

    return Container(
      key: const Key('x_share_card_webEditorial'),
      color: swissBg,
      padding: EdgeInsets.fromLTRB(padX, padTop, padX, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // Swiss Double-Rule Masthead
          Row(
            children: <Widget>[
              if (!hideMirror) ...<Widget>[
                const XBrandIcon(size: 22),
                const SizedBox(width: 8),
              ],
              Text(
                '清水河畔',
                style: TextStyle(
                  fontSize: _isWide ? 16.5 : 15,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '/',
                  style: TextStyle(fontSize: 14, color: palette.inkTertiary),
                ),
              ),
              Flexible(
                child: Text(
                  payload.forumName.isNotEmpty ? payload.forumName : '校园精选',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: swissAccent,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Spacer(),
              Text(
                'NO. ${payload.threadId}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.inkTertiary,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(height: 2.5, color: swissRuleStrong),
          const SizedBox(height: 3),
          Divider(color: palette.divider, height: 1),
          SizedBox(height: _isWide ? 20 : 16),

          // Bold Editorial Serif Headline
          Text(
            payload.subject,
            style: TextStyle(
              fontFamily: 'serif',
              fontSize: _isWide ? 24 : 20,
              fontWeight: FontWeight.w800,
              height: 1.35,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 14),

          // Structured Byline Bar
          Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: palette.divider),
                bottom: BorderSide(color: palette.divider),
              ),
            ),
            child: Row(
              children: <Widget>[
                XAvatar(
                  name: lead.displayAuthor,
                  authorId: lead.authorId,
                  avatarUrl: lead.avatarUrl,
                  isAnonymous: lead.isAnonymous,
                  size: 28,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '${lead.displayAuthor}${lead.isOp ? ' · 楼主' : ''} · #${lead.sequenceNo}楼',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: palette.inkPrimary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (fullTime.isNotEmpty)
                  Text(
                    fullTime,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: palette.inkTertiary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          if (entries.length == 1)
            _buildEntryBodyAndMedia(
              context,
              palette,
              lead,
              fontSize: _isWide ? 16.0 : 15.0,
              lineHeight: 1.7,
            )
          else
            for (var i = 0; i < entries.length; i++) ...<Widget>[
              if (i > 0) ...<Widget>[
                const SizedBox(height: 14),
                Divider(color: palette.divider, height: 1),
                const SizedBox(height: 14),
              ],
              _buildEntryBlock(context, palette, entries[i]),
            ],

          const SizedBox(height: 20),
          Container(height: 2, color: swissRuleStrong),
          const SizedBox(height: 12),
          _buildFooter(
            palette,
            targetUrl,
            footerDisplayUrl,
            showTopDivider: false,
            primaryColor: swissAccent,
          ),
        ],
      ),
    );
  }
}
