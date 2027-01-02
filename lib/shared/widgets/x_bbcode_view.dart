import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import 'x_avatar.dart';
import 'x_lightbox.dart';
import 'x_media_grid.dart';
import 'x_toast.dart';

/// Native Flutter [Text.rich] / [WidgetSpan] renderer for [BbDocument] AST:
/// - Block quotes with clickable cross-page jump targets
/// - Fenced / `[code]` blocks with language label + one-tap copy button
/// - BBCode & GFM Markdown tables (horizontally scrollable, crisp hairline borders)
/// - Collapsible `[spoiler]` / `[collapse]` / `[hide]` cards
/// - Interactive `[audio]` / `[video]` / `[media]` cards
/// - Inline `[a:N]` / `[s:N]` emojis via [XNetworkImage] (cached by MediaCacheManager)
/// - Inline `[attach]ID[/attach]` images tapping straight into [XLightbox]
/// - Clickable `@mention` & Hepan/archive internal link interception (never leaks
///   back to `bbs.uestc.edu.cn` in external browser)
/// - Optional [highlightQuery] for in-thread search result highlighting
/// - Fully compatible with enclosing [SelectionArea] for native text copy
class XBbCodeView extends ConsumerStatefulWidget {
  const XBbCodeView({
    super.key,
    required this.document,
    this.scopeTag = 'post',
    this.attachments = const <AttachmentItem>[],
    this.baseStyle,
    this.onMentionTap,
    this.onMentionNameTap,
    this.onQuoteJump,
    this.onMediaAttachmentTap,
    this.highlightQuery,
    this.isShareCard = false,
    this.extraGalleryItems = const <XMediaItem>[],
  });

  factory XBbCodeView.fromRaw(
    String rawContent, {
    Key? key,
    String scopeTag = 'post',
    List<AttachmentItem> attachments = const <AttachmentItem>[],
    TextStyle? baseStyle,
    void Function(int uid)? onMentionTap,
    void Function(String username)? onMentionNameTap,
    void Function({int? threadId, int? floor, String? pid})? onQuoteJump,
    void Function(String url)? onMediaAttachmentTap,
    String? highlightQuery,
    bool isShareCard = false,
    List<XMediaItem> extraGalleryItems = const <XMediaItem>[],
  }) {
    return XBbCodeView(
      key: key,
      document: BbCodeParser.parse(rawContent),
      scopeTag: scopeTag,
      attachments: attachments,
      baseStyle: baseStyle,
      onMentionTap: onMentionTap,
      onMentionNameTap: onMentionNameTap,
      onQuoteJump: onQuoteJump,
      onMediaAttachmentTap: onMediaAttachmentTap,
      highlightQuery: highlightQuery,
      isShareCard: isShareCard,
      extraGalleryItems: extraGalleryItems,
    );
  }

  final BbDocument document;
  final String scopeTag;
  final List<AttachmentItem> attachments;
  final TextStyle? baseStyle;
  final void Function(int uid)? onMentionTap;
  final void Function(String username)? onMentionNameTap;
  final void Function({int? threadId, int? floor, String? pid})? onQuoteJump;
  final void Function(String url)? onMediaAttachmentTap;
  final String? highlightQuery;

  /// When `true`, renders cleanly for static PNG share-card capture (no Hero
  /// tags, no copy buttons on code blocks, collapsed spoilers expand neatly).
  final bool isShareCard;

  /// Optional trailing attachment images appended to the post's unified
  /// [XLightbox] gallery so swiping crosses inline + attachment images cleanly.
  final List<XMediaItem> extraGalleryItems;

  /// Extracts all inline image nodes from [document] in reading order so callers
  /// (like ThreadScreen) can merge inline + trailing attachment galleries.
  static List<XMediaItem> collectInlineMedia(
    BbDocument document, {
    required String scopeTag,
    required List<AttachmentItem> attachments,
    required AppConfig config,
  }) {
    final attById = <int, AttachmentItem>{
      for (final a in attachments) a.attachmentId: a,
    };
    final out = <XMediaItem>[];
    void walkInlines(List<BbInlineNode> nodes) {
      for (final node in nodes) {
        switch (node) {
          case BbAttachmentNode():
            final matched = attById[node.attachmentId];
            final previewUrl = matched?.previewUrl ??
                config.attachmentPreviewUrl(node.attachmentId);
            final originalUrl = matched?.originalUrl ??
                config.attachmentOriginalUrl(node.attachmentId);
            out.add(
              XMediaItem(
                heroTag: '$scopeTag:inline:${node.attachmentId}:${out.length}',
                previewUrl: previewUrl,
                originalUrl: originalUrl,
                caption: node.alt ?? matched?.filename,
                width: matched?.width,
                height: matched?.height,
              ),
            );
          case BbExternalImageNode():
            out.add(
              XMediaItem(
                heroTag: '$scopeTag:ext:${node.url.hashCode}:${out.length}',
                previewUrl: node.url,
                originalUrl: node.url,
                caption: node.alt,
              ),
            );
          case BbStyledNode():
            walkInlines(node.children);
          case BbLinkNode():
            walkInlines(node.children);
          default:
            break;
        }
      }
    }

    void walkBlocks(List<BbBlockNode> blocks) {
      for (final block in blocks) {
        switch (block) {
          case BbParagraphNode():
            walkInlines(block.children);
          case BbHeadingNode():
            walkInlines(block.children);
          case BbQuoteNode():
            walkBlocks(block.children);
          case BbSpoilerNode():
            walkBlocks(block.children);
          case BbListNode():
            for (final item in block.items) {
              walkInlines(item);
            }
          case BbTableNode():
            for (final cell in block.headers) {
              walkInlines(cell);
            }
            for (final row in block.rows) {
              for (final cell in row) {
                walkInlines(cell);
              }
            }
          default:
            break;
        }
      }
    }

    walkBlocks(document.blocks);
    return out;
  }

  @override
  ConsumerState<XBbCodeView> createState() => _XBbCodeViewState();
}

class _XBbCodeViewState extends ConsumerState<XBbCodeView> {
  final List<GestureRecognizer> _recognizers = <GestureRecognizer>[];
  List<XMediaItem> _galleryItems = const <XMediaItem>[];
  final Map<BbInlineNode, int> _mediaNodeIndex = Map<BbInlineNode, int>.identity();

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _rebuildGalleryIndex(AppConfig config) {
    _mediaNodeIndex.clear();
    final collected = <XMediaItem>[];
    void walkInlines(List<BbInlineNode> nodes) {
      for (final node in nodes) {
        switch (node) {
          case BbAttachmentNode():
            final matched = widget.attachments
                .where((a) => a.attachmentId == node.attachmentId)
                .firstOrNull;
            final previewUrl = matched?.previewUrl ??
                config.attachmentPreviewUrl(node.attachmentId);
            final originalUrl = matched?.originalUrl ??
                config.attachmentOriginalUrl(node.attachmentId);
            _mediaNodeIndex[node] = collected.length;
            collected.add(
              XMediaItem(
                heroTag:
                    '${widget.scopeTag}:inline:${node.attachmentId}:${collected.length}',
                previewUrl: previewUrl,
                originalUrl: originalUrl,
                caption: node.alt ?? matched?.filename,
                width: matched?.width,
                height: matched?.height,
              ),
            );
          case BbExternalImageNode():
            _mediaNodeIndex[node] = collected.length;
            collected.add(
              XMediaItem(
                heroTag:
                    '${widget.scopeTag}:ext:${node.url.hashCode}:${collected.length}',
                previewUrl: node.url,
                originalUrl: node.url,
                caption: node.alt,
              ),
            );
          case BbStyledNode():
            walkInlines(node.children);
          case BbLinkNode():
            walkInlines(node.children);
          default:
            break;
        }
      }
    }

    void walkBlocks(List<BbBlockNode> blocks) {
      for (final block in blocks) {
        switch (block) {
          case BbParagraphNode():
            walkInlines(block.children);
          case BbHeadingNode():
            walkInlines(block.children);
          case BbQuoteNode():
            walkBlocks(block.children);
          case BbSpoilerNode():
            walkBlocks(block.children);
          case BbListNode():
            for (final item in block.items) {
              walkInlines(item);
            }
          case BbTableNode():
            for (final cell in block.headers) {
              walkInlines(cell);
            }
            for (final row in block.rows) {
              for (final cell in row) {
                walkInlines(cell);
              }
            }
          default:
            break;
        }
      }
    }

    walkBlocks(widget.document.blocks);
    if (widget.extraGalleryItems.isNotEmpty) {
      collected.addAll(widget.extraGalleryItems);
    }
    _galleryItems = collected;
  }

  /// Splits a [BbParagraphNode] into alternating non-empty text runs and
  /// consecutive image-node runs (ignoring whitespace-only text between images).
  List<Object> _splitParagraphSegments(BbParagraphNode para) {
    final segments = <Object>[];
    var textBuf = <BbInlineNode>[];
    var imgBuf = <BbInlineNode>[];
    final pendingWs = <BbTextNode>[];

    void flushText() {
      if (textBuf.isEmpty) return;
      // Trim boundary newlines directly adjacent to image blocks so there are
      // no double-blank gaps above/below XMediaGrid carousels.
      final trimmed = List<BbInlineNode>.from(textBuf);
      if (trimmed.first is BbTextNode) {
        final t = (trimmed.first as BbTextNode).text
            .replaceFirst(RegExp(r'^\s*\n+'), '');
        if (t.isEmpty) {
          trimmed.removeAt(0);
        } else {
          trimmed[0] = BbTextNode(t);
        }
      }
      if (trimmed.isNotEmpty && trimmed.last is BbTextNode) {
        final t = (trimmed.last as BbTextNode).text
            .replaceFirst(RegExp(r'\n+\s*$'), '');
        if (t.isEmpty) {
          trimmed.removeLast();
        } else {
          trimmed[trimmed.length - 1] = BbTextNode(t);
        }
      }
      final hasNonWs = trimmed.any(
        (n) => n is! BbTextNode || n.text.trim().isNotEmpty,
      );
      if (hasNonWs) {
        segments.add(BbParagraphNode(trimmed));
      }
      textBuf = <BbInlineNode>[];
    }

    void flushImages() {
      if (imgBuf.isEmpty) return;
      segments.add(List<BbInlineNode>.from(imgBuf));
      imgBuf = <BbInlineNode>[];
    }

    for (final child in para.children) {
      if (child is BbAttachmentNode || child is BbExternalImageNode) {
        flushText();
        pendingWs.clear();
        imgBuf.add(child);
      } else if (child is BbTextNode && child.text.trim().isEmpty) {
        if (imgBuf.isNotEmpty) {
          pendingWs.add(child);
        } else {
          textBuf.add(child);
        }
      } else {
        if (imgBuf.isNotEmpty) {
          flushImages();
          textBuf.addAll(pendingWs);
          pendingWs.clear();
        }
        textBuf.add(child);
      }
    }
    flushImages();
    pendingWs.clear();
    flushText();
    return segments;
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

  void _handleMention(BbMentionNode node) {
    if (widget.isShareCard) return;
    if (node.uid > 0) {
      if (widget.onMentionTap != null) {
        widget.onMentionTap!(node.uid);
        return;
      }
      if (mounted) {
        context.push('/author/${node.uid}');
      }
      return;
    }
    if (widget.onMentionNameTap != null) {
      widget.onMentionNameTap!(node.username);
      return;
    }
    if (mounted) {
      final route = Uri(
        path: '/explore',
        queryParameters: <String, String>{'q': '@${node.username}'},
      ).toString();
      context.push(route);
    }
  }

  Future<void> _handleLink(String url) async {
    if (widget.isShareCard) return;
    final internal = parseInternalHepanRoute(url);
    if (internal != null) {
      if (internal.threadJump != null) {
        final jump = internal.threadJump!;
        if (!jump.isPostOnly && widget.onQuoteJump != null) {
          widget.onQuoteJump!(
            threadId: jump.threadId,
            floor: jump.floor,
            pid: jump.pid,
          );
          return;
        }
        if (mounted) {
          await context.push(internal.route);
        }
        return;
      }
      if (internal.authorUid != null && widget.onMentionTap != null) {
        widget.onMentionTap!(internal.authorUid!);
        return;
      }
      if (internal.authorName != null && widget.onMentionNameTap != null) {
        widget.onMentionNameTap!(internal.authorName!);
        return;
      }
      if (mounted) {
        await context.push(internal.route);
      }
      return;
    }

    final uri = Uri.tryParse(url);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  void _handleQuoteJump(BbQuoteNode node) {
    if (widget.isShareCard || !node.hasJumpTarget) return;
    if (widget.onQuoteJump != null) {
      widget.onQuoteJump!(
        threadId: node.targetThreadId,
        floor: node.targetFloor,
        pid: node.targetPid,
      );
      return;
    }
    if (!mounted) return;
    if (node.targetThreadId != null && node.targetThreadId! > 0) {
      final target = ThreadJumpTarget(
        threadId: node.targetThreadId,
        floor: node.targetFloor,
        pid: node.targetPid,
      );
      context.push(target.toAppRoute());
    } else if (node.targetPid != null && node.targetPid!.isNotEmpty) {
      context.push('/goto/${node.targetPid}');
    }
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    if (widget.document.blocks.isEmpty) {
      return const SizedBox.shrink();
    }
    final palette = context.xPalette;
    final config = ref.read(appConfigProvider);
    _rebuildGalleryIndex(config);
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
    if (widget.isShareCard) {
      for (var i = 0; i < blocks.length; i++) {
        if (i > 0) out.add(const SizedBox(height: 10));
        out.add(_buildBlock(context, blocks[i], defaultStyle));
      }
      return out;
    }

    // Flatten paragraphs with inline images into alternating text & image runs,
    // merging consecutive image runs across adjacent paragraphs into one
    // unified XMediaGrid carousel!
    final merged = <Object>[];
    for (final block in blocks) {
      if (block is BbParagraphNode) {
        final hasInlineMedia = block.children.any(
          (c) => c is BbAttachmentNode || c is BbExternalImageNode,
        );
        if (hasInlineMedia) {
          for (final seg in _splitParagraphSegments(block)) {
            if (seg is List<BbInlineNode> &&
                merged.isNotEmpty &&
                merged.last is List<BbInlineNode>) {
              (merged.last as List<BbInlineNode>).addAll(seg);
            } else {
              merged.add(seg);
            }
          }
          continue;
        }
      }
      merged.add(block);
    }

    for (final item in merged) {
      if (out.isNotEmpty) out.add(const SizedBox(height: 8));
      if (item is List<BbInlineNode>) {
        final firstGalleryIdx = _mediaNodeIndex[item.first];
        final groupItems = <XMediaItem>[
          for (final n in item)
            if (_mediaNodeIndex[n] != null &&
                _mediaNodeIndex[n]! < _galleryItems.length)
              _galleryItems[_mediaNodeIndex[n]!],
        ];
        if (groupItems.isNotEmpty && firstGalleryIdx != null) {
          out.add(
            SelectionContainer.disabled(
              child: XMediaGrid(
                key: ValueKey<String>(
                  'bb_media_${widget.scopeTag}_$firstGalleryIdx',
                ),
                items: groupItems,
                minSingleAspect: 1.0,
                maxSingleHeight: 300.0,
                maxCarouselHeight: 250.0,
                lightboxItems: _galleryItems,
                lightboxIndexOffset: firstGalleryIdx,
              ),
            ),
          );
        }
      } else if (item is BbBlockNode) {
        out.add(_buildBlock(context, item, defaultStyle));
      }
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
        return Text.rich(
          TextSpan(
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
        return Text.rich(
          TextSpan(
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
                if ((node.header != null && node.header!.trim().isNotEmpty) ||
                    node.hasJumpTarget) ...<Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          node.header?.trim().isNotEmpty == true
                              ? node.header!.trim()
                              : (node.targetFloor != null
                                  ? '引用 #${node.targetFloor}楼'
                                  : '引用原楼层'),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: palette.inkPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (node.hasJumpTarget && !widget.isShareCard) ...<Widget>[
                        const SizedBox(width: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => _handleQuoteJump(node),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  node.targetFloor != null
                                      ? '跳至 #${node.targetFloor}楼'
                                      : '查看原楼',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: palette.accent,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.north_east_rounded,
                                  size: 12,
                                  color: palette.accent,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (node.children.isNotEmpty) const SizedBox(height: 6),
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
          showCopyButton: !widget.isShareCard,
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
                      child: Text.rich(
                        TextSpan(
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

      case BbTableNode():
        return _buildTableBlock(context, node, defaultStyle);

      case BbSpoilerNode():
        return _XSpoilerCard(
          title: node.title,
          kind: node.kind,
          initiallyExpanded: widget.isShareCard,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _buildBlockList(context, node.children, defaultStyle),
          ),
        );

      case BbMediaNode():
        return _XMediaCard(
          node: node,
          isShareCard: widget.isShareCard,
          onTap: () async {
            if (widget.isShareCard) return;
            if (node.url.startsWith('/') && widget.onMediaAttachmentTap != null) {
              widget.onMediaAttachmentTap!(node.url);
              return;
            }
            await _handleLink(node.url);
          },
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

  Widget _buildTableBlock(
    BuildContext context,
    BbTableNode node,
    TextStyle defaultStyle,
  ) {
    final palette = context.xPalette;
    final cols = node.columnCount;
    if (cols <= 0) return const SizedBox.shrink();

    final cellStyle = defaultStyle.copyWith(
      fontSize: ((defaultStyle.fontSize ?? 15) - 1.5).clamp(12.0, 15.0),
      height: 1.4,
    );
    final headerStyle = cellStyle.copyWith(fontWeight: FontWeight.w700);

    TextAlign alignFor(int colIdx) {
      if (colIdx >= node.alignments.length) return TextAlign.left;
      return switch (node.alignments[colIdx]) {
        BbTableAlign.left => TextAlign.left,
        BbTableAlign.center => TextAlign.center,
        BbTableAlign.right => TextAlign.right,
      };
    }

    TableRow buildRow(
      List<List<BbInlineNode>> cells, {
      required bool isHeader,
    }) {
      return TableRow(
        decoration: isHeader ? BoxDecoration(color: palette.surfaceElevated) : null,
        children: <Widget>[
          for (var c = 0; c < cols; c++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Text.rich(
                TextSpan(
                  style: isHeader ? headerStyle : cellStyle,
                  children: c < cells.length
                      ? _buildInlines(
                          context,
                          cells[c],
                          isHeader ? headerStyle : cellStyle,
                        )
                      : const <InlineSpan>[],
                ),
                textAlign: alignFor(c),
              ),
            ),
        ],
      );
    }

    final tableWidget = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: palette.divider),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.symmetric(
            inside: BorderSide(color: palette.divider, width: 0.8),
          ),
          children: <TableRow>[
            if (node.headers.isNotEmpty)
              buildRow(node.headers, isHeader: true),
            for (final row in node.rows) buildRow(row, isHeader: false),
          ],
        ),
      ),
    );

    if (widget.isShareCard) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: tableWidget,
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: tableWidget,
    );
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
          spans.addAll(
            _buildHighlightedTextSpans(
              node.text,
              parentStyle,
              palette,
            ),
          );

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
              recognizer: widget.isShareCard
                  ? null
                  : _registerTap(() => _handleLink(node.url)),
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
              recognizer: widget.isShareCard
                  ? null
                  : _registerTap(() => _handleMention(node)),
            ),
          );

        case BbEmojiNode():
          final bundledPath =
              BundledEmojiRegistry.instance.assetPathFor(node.kind, node.id);
          final emojiFallback = Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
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
          );
          final Widget emojiWidget;
          if (bundledPath != null) {
            emojiWidget = Image.asset(
              bundledPath,
              width: 24,
              height: 24,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => emojiFallback,
            );
          } else {
            final emojiUrl = config.emojiUrl(node.kind, node.id);
            emojiWidget = XNetworkImage(
              url: emojiUrl,
              width: 24,
              height: 24,
              fit: BoxFit.contain,
              errorWidget: emojiFallback,
            );
          }
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: emojiWidget,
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
          final galleryIdx = _mediaNodeIndex[node];
          final mediaItem = (galleryIdx != null &&
                  galleryIdx < _galleryItems.length)
              ? _galleryItems[galleryIdx]
              : XMediaItem(
                  heroTag: '${widget.scopeTag}:inline:${node.attachmentId}',
                  previewUrl: previewUrl,
                  originalUrl: originalUrl,
                  caption: node.alt ?? matched?.filename,
                  width: matched?.width,
                  height: matched?.height,
                );
          final hasKnownRatio = matched != null &&
              matched.width != null &&
              matched.height != null &&
              matched.width! > 0 &&
              matched.height! > 0;
          final rawImageChild = XNetworkImage(
            url: previewUrl,
            height: widget.isShareCard ? null : 210,
            width: double.infinity,
            fit: widget.isShareCard ? BoxFit.contain : BoxFit.cover,
            errorWidget: SizedBox(
              height: 96,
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
                      node.alt ?? matched?.filename ?? '附件图片 #${node.attachmentId}',
                      style: TextStyle(
                        fontSize: 13,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          final imageChild = (widget.isShareCard && hasKnownRatio)
              ? AspectRatio(
                  aspectRatio: (matched.width! / matched.height!).clamp(0.42, 3.6),
                  child: rawImageChild,
                )
              : rawImageChild;
          final framed = ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              constraints: BoxConstraints(
                maxHeight: widget.isShareCard ? 520 : 300,
              ),
              decoration: BoxDecoration(
                color: palette.surfaceElevated,
                borderRadius: BorderRadius.circular(14),
              ),
              foregroundDecoration: BoxDecoration(
                border: Border.all(color: palette.divider),
                borderRadius: BorderRadius.circular(14),
              ),
              child: widget.isShareCard
                  ? imageChild
                  : Hero(tag: mediaItem.heroTag, child: imageChild),
            ),
          );
          spans.add(
            WidgetSpan(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: widget.isShareCard
                    ? framed
                    : MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () => XLightbox.show(
                            context,
                            items: _galleryItems.isNotEmpty
                                ? _galleryItems
                                : <XMediaItem>[mediaItem],
                            initialIndex: galleryIdx ?? 0,
                          ),
                          child: framed,
                        ),
                      ),
              ),
            ),
          );

        case BbExternalImageNode():
          final galleryIdx = _mediaNodeIndex[node];
          final mediaItem = (galleryIdx != null &&
                  galleryIdx < _galleryItems.length)
              ? _galleryItems[galleryIdx]
              : XMediaItem(
                  heroTag: '${widget.scopeTag}:ext:${node.url.hashCode}',
                  previewUrl: node.url,
                  originalUrl: node.url,
                  caption: node.alt,
                );
          final extImg = ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: widget.isShareCard ? 520 : 300,
              ),
              child: XNetworkImage(
                url: node.url,
                height: widget.isShareCard ? null : 210,
                width: double.infinity,
                fit: widget.isShareCard ? BoxFit.contain : BoxFit.cover,
              ),
            ),
          );
          spans.add(
            WidgetSpan(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: widget.isShareCard
                    ? extImg
                    : MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          onTap: () => XLightbox.show(
                            context,
                            items: _galleryItems.isNotEmpty
                                ? _galleryItems
                                : <XMediaItem>[mediaItem],
                            initialIndex: galleryIdx ?? 0,
                          ),
                          child: extImg,
                        ),
                      ),
              ),
            ),
          );
      }
    }
    return spans;
  }

  List<InlineSpan> _buildHighlightedTextSpans(
    String text,
    TextStyle baseStyle,
    XPalette palette,
  ) {
    final query = (widget.highlightQuery ?? '').trim();
    if (query.isEmpty || text.isEmpty) {
      return <InlineSpan>[TextSpan(text: text, style: baseStyle)];
    }
    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final spans = <InlineSpan>[];
    var start = 0;
    while (start < text.length) {
      final idx = lowerText.indexOf(lowerQuery, start);
      if (idx < 0) {
        spans.add(TextSpan(text: text.substring(start), style: baseStyle));
        break;
      }
      if (idx > start) {
        spans.add(TextSpan(text: text.substring(start, idx), style: baseStyle));
      }
      spans.add(
        TextSpan(
          text: text.substring(idx, idx + query.length),
          style: baseStyle.copyWith(
            backgroundColor: palette.accent.withValues(alpha: 0.28),
            fontWeight: FontWeight.w700,
          ),
        ),
      );
      start = idx + query.length;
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

class _XSpoilerCard extends StatefulWidget {
  const _XSpoilerCard({
    required this.kind,
    required this.child,
    this.title,
    this.initiallyExpanded = false,
  });

  final String kind;
  final String? title;
  final Widget child;
  final bool initiallyExpanded;

  @override
  State<_XSpoilerCard> createState() => _XSpoilerCardState();
}

class _XSpoilerCardState extends State<_XSpoilerCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final defaultTitle = switch (widget.kind) {
      'hide' => '隐藏内容',
      'collapse' => '折叠内容',
      _ => '剧透内容',
    };
    final label = (widget.title != null && widget.title!.trim().isNotEmpty)
        ? widget.title!.trim()
        : defaultTitle;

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
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: <Widget>[
                  Icon(
                    _expanded
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 16,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$label${_expanded ? '' : ' · 点击展开'}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 18,
                    color: palette.inkSecondary,
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: xMotionDuration(context, kFastDuration),
            curve: kEaseOut,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Container(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: palette.divider)),
                    ),
                    child: widget.child,
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _XMediaCard extends StatelessWidget {
  const _XMediaCard({
    required this.node,
    required this.isShareCard,
    required this.onTap,
  });

  final BbMediaNode node;
  final bool isShareCard;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final (IconData icon, String kindLabel) = switch (node.kind) {
      BbMediaKind.audio => (Icons.audiotrack_rounded, '音频媒体'),
      BbMediaKind.video => (Icons.play_circle_outline_rounded, '视频媒体'),
      BbMediaKind.media => (Icons.perm_media_outlined, '多媒体'),
    };
    final uri = Uri.tryParse(node.url);
    final subtitle = (uri != null && uri.host.isNotEmpty) ? uri.host : node.url;
    final title = (node.title != null && node.title!.trim().isNotEmpty)
        ? node.title!.trim()
        : kindLabel;

    final card = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Icon(icon, size: 20, color: palette.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: palette.inkSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (!isShareCard) ...<Widget>[
            const SizedBox(width: 8),
            Icon(
              Icons.open_in_new_rounded,
              size: 16,
              color: palette.inkSecondary,
            ),
          ],
        ],
      ),
    );

    if (isShareCard) return card;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: card,
    );
  }
}

class _XCodeBlockCard extends ConsumerWidget {
  const _XCodeBlockCard({
    required this.code,
    this.language,
    this.showCopyButton = true,
  });

  final String code;
  final String? language;
  final bool showCopyButton;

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
                if (showCopyButton)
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
            child: Text(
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
