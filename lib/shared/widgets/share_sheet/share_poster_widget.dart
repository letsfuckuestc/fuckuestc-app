import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../utils/time_format.dart';
import '../x_avatar.dart';
import '../x_bbcode_view.dart';
import '../x_brand_icon.dart';
import 'share_qr_matrix.dart';
import 'share_theme_models.dart';

part 'share_poster_app_themes.dart';
part 'share_poster_web_themes.dart';

/// Native Flutter rich-media share card renderer supporting 8 unified themes
/// (4 App + 4 Web) in both narrow (mobile) and wide (desktop) proportions,
/// full BBCode + cached images + avatars + optional scannable QR code.
class XShareCardCanvas extends StatelessWidget {
  const XShareCardCanvas({
    super.key,
    required this.payload,
    required this.layout,
    required this.widthMode,
    required this.config,
    required this.hideMirror,
    required this.showQr,
  });

  final XSharePayload payload;
  final XShareLayout layout;
  final XShareWidthMode widthMode;
  final AppConfig config;
  final bool hideMirror;
  final bool showQr;

  bool get _isWide => widthMode == XShareWidthMode.wide;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final entries = payload.effectivePosts;
    final targetUrl = payload.shareTargetUrl(config, hideMirror: hideMirror);
    final footerDisplayUrl = hideMirror
        ? 'bbs.uestc.edu.cn/thread/${payload.threadId}'
        : 'bbs.fuckuestc.com/thread/${payload.threadId}';

    switch (layout) {
      case XShareLayout.poster:
        return _buildPosterCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.quote:
        return _buildQuoteCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.chat:
        return _buildChatCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.thread:
        return _buildThreadCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.webThread:
        return _buildWebThreadCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.webFrame:
        return _buildWebFrameCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.webBook:
        return _buildWebBookCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
      case XShareLayout.webEditorial:
        return _buildWebEditorialCard(
          context,
          palette,
          entries,
          targetUrl,
          footerDisplayUrl,
        );
    }
  }

  Widget _buildBrandHeader(XPalette palette) {
    return Row(
      children: <Widget>[
        const XBrandIcon(size: 22),
        const SizedBox(width: 8),
        Text(
          '清水河畔',
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: palette.inkPrimary,
          ),
        ),
        if (payload.forumName.isNotEmpty)
          Flexible(
            child: Text(
              ' · ${payload.forumName}',
              style: TextStyle(
                fontSize: 12.5,
                color: palette.inkSecondary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        const Spacer(),
        Text(
          '#${payload.threadId}',
          style: TextStyle(
            fontSize: 12,
            color: palette.inkTertiary,
            fontFeatures: XTheme.tabularFigures,
          ),
        ),
      ],
    );
  }

  Widget _buildEntryBlock(
    BuildContext context,
    XPalette palette,
    XSharePostEntry entry,
  ) {
    final fullTime = formatFullTimestamp(entry.postedAt);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            XAvatar(
              name: entry.displayAuthor,
              authorId: entry.authorId,
              avatarUrl: entry.avatarUrl,
              isAnonymous: entry.isAnonymous,
              size: 36,
            ),
            const SizedBox(width: 10),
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
                    ],
                  ),
                  Text(
                    <String>[
                      '#${entry.sequenceNo}楼',
                      if (fullTime.isNotEmpty) fullTime,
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
            if (entry.supportCount > 0)
              Text(
                '♥ ${entry.supportCount}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.actionLike,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _buildEntryBodyAndMedia(context, palette, entry),
      ],
    );
  }

  Widget _buildEntryBodyAndMedia(
    BuildContext context,
    XPalette palette,
    XSharePostEntry entry, {
    double fontSize = 14.5,
    Color? textColor,
    String? fontFamily,
    double lineHeight = 1.56,
  }) {
    final parsed = BbCodeParser.parse(entry.rawContent);
    final showReplyChip = entry.replyTo != null &&
        !parsed.hasDuplicateLeadingQuote(
          pid: entry.replyTo!.pid,
          floor: entry.replyTo!.floor,
          author: entry.replyTo!.author,
          snippet: entry.replyTo!.snippet,
        );
    final inlineIds = parsed.referencedAttachmentIds.toSet();
    final extraImages = entry.attachments
        .where((a) => a.isImage && !inlineIds.contains(a.attachmentId))
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (showReplyChip) ...<Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
              border: Border(
                left: BorderSide(color: palette.accent, width: 2.5),
              ),
            ),
            child: Text(
              '回复 @${entry.replyTo!.author}'
              '${entry.replyTo!.floor != null ? ' #${entry.replyTo!.floor}楼' : ''}'
              '${entry.replyTo!.snippet.isNotEmpty ? '：${entry.replyTo!.snippet}' : ''}',
              style: TextStyle(
                fontSize: 12.5,
                color: palette.inkSecondary,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
        XBbCodeView(
          document: parsed,
          scopeTag: 'share:${entry.sourcePostId ?? entry.sequenceNo}',
          attachments: entry.attachments,
          isShareCard: true,
          baseStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            height: lineHeight,
            color: textColor ?? palette.inkPrimary,
          ),
        ),
        if (extraImages.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          _ShareImageStrip(attachments: extraImages, config: config),
        ],
      ],
    );
  }

  Widget _buildFooter(
    XPalette palette,
    String targetUrl,
    String footerDisplayUrl, {
    bool showTopDivider = true,
    Color? dividerColor,
    Color? primaryColor,
    Color? secondaryColor,
  }) {
    final totalLikes = payload.effectivePosts
        .fold<int>(0, (sum, e) => sum + e.supportCount);
    return Column(
      children: <Widget>[
        if (showTopDivider) ...<Widget>[
          Divider(color: dividerColor ?? palette.divider, height: 1),
          const SizedBox(height: 10),
        ],
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    footerDisplayUrl,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: primaryColor ?? palette.inkTertiary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    <String>[
                      if (payload.replyCount > 0) '${payload.replyCount} 回复',
                      if (totalLikes > 0) '♥ $totalLikes',
                      if (showQr) '扫码查看原帖',
                    ].join(' · '),
                    style: TextStyle(
                      fontSize: 11,
                      color: secondaryColor ?? palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ],
              ),
            ),
            if (showQr) ...<Widget>[
              const SizedBox(width: 12),
              Container(
                key: const Key('x_share_qr_widget'),
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: dividerColor ?? palette.divider),
                ),
                child: SizedBox(
                  width: 58,
                  height: 58,
                  child: CustomPaint(
                    painter: ShareQrCodePainter(QrMatrix.encode(targetUrl)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _ShareImageStrip extends StatelessWidget {
  const _ShareImageStrip({
    required this.attachments,
    required this.config,
  });

  final List<AttachmentItem> attachments;
  final AppConfig config;

  Widget _buildNaturalShareImage(XPalette palette, AttachmentItem att) {
    final url = att.previewUrl ?? config.attachmentPreviewUrl(att.attachmentId);
    final w = att.width;
    final h = att.height;
    final hasKnownRatio = w != null && h != null && w > 0 && h > 0;
    final img = XNetworkImage(
      url: url,
      width: double.infinity,
      fit: BoxFit.contain,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(maxHeight: 520),
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          border: Border.all(color: palette.divider),
          borderRadius: BorderRadius.circular(12),
        ),
        child: hasKnownRatio
            ? AspectRatio(
                aspectRatio: (w / h).clamp(0.42, 3.6),
                child: img,
              )
            : img,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final visible = attachments.take(6).toList(growable: false);
    if (visible.length == 1) {
      return _buildNaturalShareImage(palette, visible.first);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (var i = 0; i < visible.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          _buildNaturalShareImage(palette, visible[i]),
        ],
      ],
    );
  }
}
