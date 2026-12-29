import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import 'x_avatar.dart';
import 'x_lightbox.dart';
import 'x_toast.dart';

/// Native Flutter [RichText] / [WidgetSpan] renderer for [BbDocument] AST:
/// - Block quotes rendered as X-style bordered quote cards
/// - Fenced / `[code]` blocks with language label + one-tap copy button
/// - Inline `[a:N]` / `[s:N]` emojis
/// - Inline `[attach]ID[/attach]` images tapping straight into [XLightbox]
/// - Clickable `@mention` navigating to `/author/<uid>`
/// - Safe `http/https` links with external launcher
class XBbCodeView extends ConsumerStatefulWidget {
  const XBbCodeView({
    super.key,
    required this.document,
    this.scopeTag = 'post',
    this.attachments = const <AttachmentItem>[],
    this.baseStyle,
    this.onMentionTap,
  });

  factory XBbCodeView.fromRaw(
    String rawContent, {
    Key? key,
    String scopeTag = 'post',
    List<AttachmentItem> attachments = const <AttachmentItem>[],
    TextStyle? baseStyle,
    void Function(int uid)? onMentionTap,
  }) {
    return XBbCodeView(
      key: key,
      document: BbCodeParser.parse(rawContent),
      scopeTag: scopeTag,
      attachments: attachments,
      baseStyle: baseStyle,
      onMentionTap: onMentionTap,
    );
  }

  final BbDocument document;
  final String scopeTag;
  final List<AttachmentItem> attachments;
  final TextStyle? baseStyle;
  final void Function(int uid)? onMentionTap;

  @override
  ConsumerState<XBbCodeView> createState() => _XBbCodeViewState();
}

class _XBbCodeViewState extends ConsumerState<XBbCodeView> {
  final List<GestureRecognizer> _recognizers = <GestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _registerTap(VoidCallback onTap) {
    final rec = TapGestureRecognizer()..onTap = onTap;
    _recognizers.add(rec);
    return rec;
  }

  void _handleMention(int uid) {
    if (widget.onMentionTap != null) {
      widget.onMentionTap!(uid);
      return;
    }
    if (uid > 0 && mounted) {
      context.push('/author/$uid');
    }
  }

  Future<void> _handleLink(String url) async {
    final jump = parseThreadJumpTarget(url);
    if (jump != null && mounted) {
      await context.push(jump.toAppRoute());
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    if (widget.document.blocks.isEmpty) {
      return const SizedBox.shrink();
    }
    final palette = context.xPalette;
    final defaultStyle = widget.baseStyle ??
        TextStyle(
          fontSize: 15,
          height: 1.52,
          color: palette.inkPrimary,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: _buildBlockList(
        context,
        widget.document.blocks,
        defaultStyle,
      ),
    );
  }

  List<Widget> _buildBlockList(
    BuildContext context,
    List<BbBlockNode> blocks,
    TextStyle defaultStyle,
  ) {
    final out = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      if (i > 0) out.add(const SizedBox(height: 10));
      out.add(_buildBlock(context, blocks[i], defaultStyle));
    }
    return out;
  }

  Widget _buildBlock(
    BuildContext context,
    BbBlockNode node,
    TextStyle defaultStyle,
  ) {
    final palette = context.xPalette;

    switch (node) {
      case BbParagraphNode():
        return RichText(
          text: TextSpan(
            style: defaultStyle,
            children: _buildInlines(context, node.children, defaultStyle),
          ),
        );

      case BbHeadingNode():
        final scale = switch (node.level) {
          1 => 1.32,
          2 => 1.22,
          3 => 1.12,
          _ => 1.05,
        };
        final style = defaultStyle.copyWith(
          fontSize: (defaultStyle.fontSize ?? 15) * scale,
          fontWeight: FontWeight.w700,
          height: 1.32,
        );
        return RichText(
          text: TextSpan(
            style: style,
            children: _buildInlines(context, node.children, style),
          ),
        );

      case BbQuoteNode():
        final quoteStyle = defaultStyle.copyWith(
          fontSize: (defaultStyle.fontSize ?? 15) - 1,
          color: palette.inkSecondary,
          height: 1.45,
        );
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              border: Border(
                left: BorderSide(color: palette.accent, width: 3),
                top: BorderSide(color: palette.divider),
                right: BorderSide(color: palette.divider),
                bottom: BorderSide(color: palette.divider),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (node.header != null &&
                    node.header!.trim().isNotEmpty) ...<Widget>[
                  Text(
                    node.header!,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                ..._buildBlockList(context, node.children, quoteStyle),
              ],
            ),
          ),
        );

      case BbCodeBlockNode():
        return _XCodeBlockCard(
          code: node.code,
          language: node.language,
        );

      case BbListNode():
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (var i = 0; i < node.items.length; i++)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 24,
                      child: Text(
                        node.ordered ? '${i + 1}.' : '•',
                        style: defaultStyle.copyWith(
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ),
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          style: defaultStyle,
                          children: _buildInlines(
                            context,
                            node.items[i],
                            defaultStyle,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );

      case BbDividerNode():
        return Divider(color: palette.divider, height: 1, thickness: 1);

      case BbEditNoteNode():
        return Text(
          node.text,
          style: TextStyle(
            fontSize: 12.5,
            fontStyle: FontStyle.italic,
            color: palette.inkTertiary,
          ),
        );
    }
  }

  List<InlineSpan> _buildInlines(
    BuildContext context,
    List<BbInlineNode> nodes,
    TextStyle parentStyle,
  ) {
    final palette = context.xPalette;
    final config = ref.read(appConfigProvider);
    final spans = <InlineSpan>[];

    for (final node in nodes) {
      switch (node) {
        case BbTextNode():
          spans.add(TextSpan(text: node.text, style: parentStyle));

        case BbStyledNode():
          final decorations = <TextDecoration>[
            if (node.underline) TextDecoration.underline,
            if (node.strikethrough) TextDecoration.lineThrough,
          ];
          final styled = parentStyle.copyWith(
            fontWeight: node.bold ? FontWeight.w700 : parentStyle.fontWeight,
            fontStyle: node.italic ? FontStyle.italic : parentStyle.fontStyle,
            decoration: decorations.isEmpty
                ? parentStyle.decoration
                : TextDecoration.combine(decorations),
            color: _parseColor(node.color) ?? parentStyle.color,
            fontSize: node.fontSize ?? parentStyle.fontSize,
          );
          spans.add(
            TextSpan(
              style: styled,
              children: _buildInlines(context, node.children, styled),
            ),
          );

        case BbInlineCodeNode():
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: palette.surfaceElevated,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: palette.divider),
                ),
                child: Text(
                  node.code,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: (parentStyle.fontSize ?? 15) - 1.5,
                    color: palette.inkPrimary,
                  ),
                ),
              ),
            ),
          );

        case BbLinkNode():
          final linkStyle = parentStyle.copyWith(
            color: palette.accent,
            decoration: TextDecoration.underline,
            decorationColor: palette.accent.withValues(alpha: 0.5),
          );
          final label = node.children.map((c) => c.toPlainText()).join();
          spans.add(
            TextSpan(
              text: label.isEmpty ? node.url : label,
              style: linkStyle,
              recognizer: _registerTap(() => _handleLink(node.url)),
            ),
          );

        case BbMentionNode():
          spans.add(
            TextSpan(
              text: '@${node.username}',
              style: parentStyle.copyWith(
                color: palette.accent,
                fontWeight: FontWeight.w600,
              ),
              recognizer: _registerTap(() => _handleMention(node.uid)),
            ),
          );

        case BbEmojiNode():
          final emojiUrl = config.emojiUrl(node.kind, node.id);
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: XNetworkImage(
                  url: emojiUrl,
                  width: 24,
                  height: 24,
                  fit: BoxFit.contain,
                  errorWidget: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      node.raw,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

        case BbAttachmentNode():
          final matched = widget.attachments
              .where((a) => a.attachmentId == node.attachmentId)
              .firstOrNull;
          final previewUrl = matched?.previewUrl ??
              config.attachmentPreviewUrl(node.attachmentId);
          final originalUrl = matched?.originalUrl ??
              config.attachmentOriginalUrl(node.attachmentId);
          final mediaItem = XMediaItem(
            heroTag: '${widget.scopeTag}:inline:${node.attachmentId}',
            previewUrl: previewUrl,
            originalUrl: originalUrl,
            caption: node.alt ?? matched?.filename,
          );
          spans.add(
            WidgetSpan(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => XLightbox.show(
                      context,
                      items: <XMediaItem>[mediaItem],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        constraints: const BoxConstraints(
                          maxHeight: 320,
                          maxWidth: 520,
                        ),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          border: Border.all(color: palette.divider),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Hero(
                          tag: mediaItem.heroTag,
                          child: XNetworkImage(
                            url: previewUrl,
                            height: 200,
                            width: double.infinity,
                            errorWidget: SizedBox(
                              height: 110,
                              child: Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(
                                      Icons.image_outlined,
                                      size: 18,
                                      color: palette.inkSecondary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '附件图片 #${node.attachmentId}',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: palette.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

        case BbExternalImageNode():
          final mediaItem = XMediaItem(
            heroTag: '${widget.scopeTag}:ext:${node.url.hashCode}',
            previewUrl: node.url,
            originalUrl: node.url,
            caption: node.alt,
          );
          spans.add(
            WidgetSpan(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => XLightbox.show(
                      context,
                      items: <XMediaItem>[mediaItem],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: XNetworkImage(
                        url: node.url,
                        height: 200,
                        width: double.infinity,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
      }
    }
    return spans;
  }

  static Color? _parseColor(String? raw) {
    if (raw == null) return null;
    final clean = raw.trim().toLowerCase();
    if (clean.startsWith('#')) {
      final hex = clean.substring(1);
      if (hex.length == 6) {
        final val = int.tryParse('FF$hex', radix: 16);
        if (val != null) return Color(val);
      }
    }
    switch (clean) {
      case 'red':
        return const Color(0xFFF4212E);
      case 'blue':
        return const Color(0xFF1D9BF0);
      case 'green':
        return const Color(0xFF00BA7C);
      case 'orange':
        return const Color(0xFFFF7A00);
      case 'purple':
        return const Color(0xFF7856FF);
      case 'gray':
      case 'grey':
        return const Color(0xFF71767B);
      default:
        return null;
    }
  }
}

class _XCodeBlockCard extends ConsumerWidget {
  const _XCodeBlockCard({
    required this.code,
    this.language,
  });

  final String code;
  final String? language;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  (language == null || language!.trim().isEmpty)
                      ? 'CODE'
                      : language!.toUpperCase(),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkSecondary,
                    letterSpacing: 0.4,
                  ),
                ),
                const Spacer(),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    ref.read(xToastProvider.notifier).show(
                          '代码已复制',
                          kind: XToastKind.success,
                        );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.copy_rounded,
                          size: 14,
                          color: palette.inkSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '复制',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: palette.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.48,
                color: palette.inkPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
