part of 'share_poster_widget.dart';

extension _XShareCardAppThemes on XShareCardCanvas {
  Widget _buildThreadCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    final pad = _isWide ? 28.0 : 20.0;
    return Container(
      key: const Key('x_share_card_thread'),
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildBrandHeader(palette),
          SizedBox(height: _isWide ? 16 : 14),
          Text(
            payload.subject,
            style: TextStyle(
              fontSize: _isWide ? 20 : 17,
              fontWeight: FontWeight.w800,
              height: 1.34,
              color: palette.inkPrimary,
            ),
          ),
          SizedBox(height: _isWide ? 16 : 14),
          for (var i = 0; i < entries.length; i++) ...<Widget>[
            if (i > 0) ...<Widget>[
              const SizedBox(height: 14),
              Divider(color: palette.divider, height: 1),
              const SizedBox(height: 14),
            ],
            _buildEntryBlock(context, palette, entries[i]),
          ],
          const SizedBox(height: 16),
          _buildFooter(palette, targetUrl, footerDisplayUrl),
        ],
      ),
    );
  }

  Widget _buildChatCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    return Container(
      key: const Key('x_share_card_chat'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildBrandHeader(palette),
          const SizedBox(height: 10),
          Text(
            payload.subject,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: palette.inkPrimary,
              height: 1.32,
            ),
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < entries.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 12),
            _buildChatBubble(context, palette, entries[i]),
          ],
          const SizedBox(height: 16),
          _buildFooter(palette, targetUrl, footerDisplayUrl),
        ],
      ),
    );
  }

  Widget _buildChatBubble(
    BuildContext context,
    XPalette palette,
    XSharePostEntry entry,
  ) {
    final isRight = entry.isOp && payload.isMultiFloor;
    final bubbleBg = isRight ? palette.accentSoft : palette.surface;
    final avatar = XAvatar(
      name: entry.displayAuthor,
      authorId: entry.authorId,
      avatarUrl: entry.avatarUrl,
      isAnonymous: entry.isAnonymous,
      size: 32,
    );
    final bubble = Expanded(
      child: Column(
        crossAxisAlignment:
            isRight ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${entry.displayAuthor} · #${entry.sequenceNo}楼',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: palette.inkSecondary,
              fontFeatures: XTheme.tabularFigures,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: bubbleBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isRight
                    ? palette.accent.withValues(alpha: 0.3)
                    : palette.divider,
              ),
            ),
            child: _buildEntryBodyAndMedia(context, palette, entry),
          ),
        ],
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: isRight
          ? <Widget>[bubble, const SizedBox(width: 8), avatar]
          : <Widget>[avatar, const SizedBox(width: 8), bubble],
    );
  }

  Widget _buildQuoteCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    final lead = entries.first;
    final fullTime = formatFullTimestamp(lead.postedAt);
    return Container(
      key: const Key('x_share_card_quote'),
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '“',
                style: TextStyle(
                  fontSize: 44,
                  height: 0.85,
                  fontWeight: FontWeight.w900,
                  color: palette.accent,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: palette.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  payload.forumName.isNotEmpty ? payload.forumName : '清水河畔',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: palette.accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < entries.length; i++) ...<Widget>[
            if (i > 0) ...<Widget>[
              const SizedBox(height: 12),
              Divider(color: palette.divider, height: 1),
              const SizedBox(height: 12),
            ],
            _buildEntryBodyAndMedia(
              context,
              palette,
              entries[i],
              fontSize: entries.length == 1 ? 16.0 : 14.5,
            ),
            if (entries.length > 1) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                '—— ${entries[i].displayAuthor} (#${entries[i].sequenceNo}楼)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.inkSecondary,
                ),
              ),
            ],
          ],
          const SizedBox(height: 18),
          Container(
            height: 2,
            width: 44,
            decoration: BoxDecoration(
              color: palette.accent,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              XAvatar(
                name: lead.displayAuthor,
                authorId: lead.authorId,
                avatarUrl: lead.avatarUrl,
                isAnonymous: lead.isAnonymous,
                size: 34,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${lead.displayAuthor} · #${lead.sequenceNo}楼',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                    Text(
                      '《${payload.subject}》${fullTime.isNotEmpty ? ' · $fullTime' : ''}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: palette.inkSecondary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _buildFooter(palette, targetUrl, footerDisplayUrl),
        ],
      ),
    );
  }

  Widget _buildPosterCard(
    BuildContext context,
    XPalette palette,
    List<XSharePostEntry> entries,
    String targetUrl,
    String footerDisplayUrl,
  ) {
    // Pre-blend the poster gradient onto the opaque card surface so exported
    // PNGs have 100% opaque pixels (alpha=255) matching the live preview across
    // dark/light photo galleries and chat apps.
    final posterTopColor = Color.alphaBlend(
      palette.accent.withValues(alpha: palette.isDark ? 0.34 : 0.16),
      palette.surface,
    );
    final posterBorderColor = Color.alphaBlend(
      palette.accent.withValues(alpha: 0.35),
      palette.surface,
    );
    return Container(
      key: const Key('x_share_card_poster'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            posterTopColor,
            palette.surfaceElevated,
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: posterBorderColor),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _buildBrandHeader(palette),
                const SizedBox(height: 10),
                Text(
                  payload.subject,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    height: 1.32,
                    color: palette.inkPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (var i = 0; i < entries.length; i++) ...<Widget>[
                  if (i > 0) ...<Widget>[
                    const SizedBox(height: 14),
                    Divider(color: palette.divider, height: 1),
                    const SizedBox(height: 14),
                  ],
                  _buildEntryBlock(context, palette, entries[i]),
                ],
                const SizedBox(height: 16),
                _buildFooter(palette, targetUrl, footerDisplayUrl),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
