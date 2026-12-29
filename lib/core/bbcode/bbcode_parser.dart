import 'package:meta/meta.dart';

/// Parsed BBCode + Markdown AST document ready for native Flutter `RichText`
/// rendering without WebView overhead.
@immutable
class BbDocument {
  const BbDocument({
    required this.blocks,
    required this.referencedAttachmentIds,
  });

  final List<BbBlockNode> blocks;
  final List<int> referencedAttachmentIds;

  bool get isEmpty => blocks.isEmpty;

  String toPlainText() {
    return blocks
        .map((b) => b.toPlainText())
        .where((s) => s.trim().isNotEmpty)
        .join('\n\n')
        .trim();
  }
}

/// Base class for block-level AST nodes.
@immutable
sealed class BbBlockNode {
  const BbBlockNode();
  String toPlainText();
}

/// Base class for inline AST nodes.
@immutable
sealed class BbInlineNode {
  const BbInlineNode();
  String toPlainText();
}

@immutable
class BbParagraphNode extends BbBlockNode {
  const BbParagraphNode(this.children);
  final List<BbInlineNode> children;

  @override
  String toPlainText() => children.map((c) => c.toPlainText()).join();
}

@immutable
class BbHeadingNode extends BbBlockNode {
  const BbHeadingNode({required this.level, required this.children});
  final int level;
  final List<BbInlineNode> children;

  @override
  String toPlainText() => children.map((c) => c.toPlainText()).join();
}

@immutable
class BbQuoteNode extends BbBlockNode {
  const BbQuoteNode({required this.children, this.header});
  final List<BbBlockNode> children;
  final String? header;

  @override
  String toPlainText() {
    final parts = <String>[
      if (header != null && header!.trim().isNotEmpty) header!.trim(),
      ...children.map((c) => c.toPlainText()).where((s) => s.trim().isNotEmpty),
    ];
    return parts.join('\n');
  }
}

@immutable
class BbCodeBlockNode extends BbBlockNode {
  const BbCodeBlockNode({required this.code, this.language});
  final String code;
  final String? language;

  @override
  String toPlainText() => code;
}

@immutable
class BbListNode extends BbBlockNode {
  const BbListNode({required this.items, this.ordered = false});
  final List<List<BbInlineNode>> items;
  final bool ordered;

  @override
  String toPlainText() {
    final out = <String>[];
    for (var i = 0; i < items.length; i++) {
      final prefix = ordered ? '${i + 1}. ' : '• ';
      out.add('$prefix${items[i].map((e) => e.toPlainText()).join()}');
    }
    return out.join('\n');
  }
}

@immutable
class BbDividerNode extends BbBlockNode {
  const BbDividerNode();

  @override
  String toPlainText() => '---';
}

@immutable
class BbEditNoteNode extends BbBlockNode {
  const BbEditNoteNode(this.text);
  final String text;

  @override
  String toPlainText() => text;
}

@immutable
class BbTextNode extends BbInlineNode {
  const BbTextNode(this.text);
  final String text;

  @override
  String toPlainText() => text;
}

@immutable
class BbStyledNode extends BbInlineNode {
  const BbStyledNode({
    required this.children,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.strikethrough = false,
    this.color,
    this.fontSize,
  });

  final List<BbInlineNode> children;
  final bool bold;
  final bool italic;
  final bool underline;
  final bool strikethrough;
  final String? color;
  final double? fontSize;

  @override
  String toPlainText() => children.map((c) => c.toPlainText()).join();
}

@immutable
class BbInlineCodeNode extends BbInlineNode {
  const BbInlineCodeNode(this.code);
  final String code;

  @override
  String toPlainText() => code;
}

@immutable
class BbLinkNode extends BbInlineNode {
  const BbLinkNode({required this.url, required this.children});
  final String url;
  final List<BbInlineNode> children;

  @override
  String toPlainText() {
    final label = children.map((c) => c.toPlainText()).join().trim();
    if (label.isEmpty || label == url) return url;
    return '$label ($url)';
  }
}

@immutable
class BbAttachmentNode extends BbInlineNode {
  const BbAttachmentNode({required this.attachmentId, this.alt});
  final int attachmentId;
  final String? alt;

  @override
  String toPlainText() => '[附件 #$attachmentId]';
}

@immutable
class BbEmojiNode extends BbInlineNode {
  const BbEmojiNode({
    required this.kind,
    required this.id,
    required this.raw,
  });

  /// `'a'` (alu / bbs classic) or `'s'` (smiley / newbbs).
  final String kind;
  final String id;
  final String raw;

  @override
  String toPlainText() => raw;
}

@immutable
class BbMentionNode extends BbInlineNode {
  const BbMentionNode({required this.username, required this.uid});
  final String username;
  final int uid;

  @override
  String toPlainText() => '@$username';
}

@immutable
class BbExternalImageNode extends BbInlineNode {
  const BbExternalImageNode({required this.url, this.alt});
  final String url;
  final String? alt;

  @override
  String toPlainText() => '[图片: $url]';
}

/// Pure-Dart AST parser for Discuz BBCode, NewBBS Markdown/emojis/mentions,
/// and attachments. Ported from `cli/go/internal/bbcode/bbcode.go`.
abstract final class BbCodeParser {
  static final RegExp _postbgRe = RegExp(
    r'\[postbg\][\s\S]*?\[/postbg\]',
    caseSensitive: false,
  );
  static final RegExp _fencedCodeRe = RegExp(
    r'^```([^\n]*)\n([\s\S]*?)^```[ \t]*$',
    multiLine: true,
  );
  static final RegExp _bbCodeBlockRe = RegExp(
    r'\[code(?:=([^\]]*))?\]([\s\S]*?)\[/code\]',
    caseSensitive: false,
  );
  static final RegExp _editNoteRe = RegExp(
    r'\[i=s\]([\s\S]*?)\[/i\]',
    caseSensitive: false,
  );
  static final RegExp _hrTagRe = RegExp(r'\[hr\]', caseSensitive: false);
  static final RegExp _headingLineRe = RegExp(r'^(#{1,6})\s+(.+)$');
  static final RegExp _unorderedListLineRe = RegExp(r'^[-*+]\s+(.+)$');
  static final RegExp _orderedListLineRe = RegExp(r'^\d+\.\s+(.+)$');
  static final RegExp _mdQuoteLineRe = RegExp(r'^>\s?(.*)$');
  static final RegExp _mdDividerLineRe = RegExp(r'^(?:---+|\*\*\*+|___+)$');

  static final RegExp _attachBbRe = RegExp(
    r'^\[attach\]\s*(\d+)\s*\[/attach\]',
    caseSensitive: false,
  );
  static final RegExp _attachMdRe = RegExp(r'^!\[([^\]]*)\]\(i:(\d+)\)');
  static final RegExp _emojiShortRe = RegExp(
    r'^\[(a|s):([A-Za-z0-9_-]+)\]',
    caseSensitive: false,
  );
  static final RegExp _emojiMdRe = RegExp(
    r'^!\[([A-Za-z0-9_-]+)\]\((a|s)\)',
    caseSensitive: false,
  );
  static final RegExp _mentionMdRe = RegExp(r'^\[@([^\]]+)\]\(at:(\d+)\)');
  static final RegExp _mdImageRe = RegExp(
    r'^!\[([^\]]*)\]\((https?://[^)\s]+)\)',
    caseSensitive: false,
  );
  static final RegExp _mdLinkRe = RegExp(
    r'^\[([^\]]+)\]\((https?://[^)\s]+)\)',
    caseSensitive: false,
  );
  static final RegExp _mdBoldRe = RegExp(r'^\*\*([^*\n]+?)\*\*');
  static final RegExp _mdStrikeRe = RegExp(r'^~~([^~\n]+?)~~');
  static final RegExp _mdItalicRe = RegExp(r'^\*([^*\n]+?)\*');
  static final RegExp _mdInlineCodeRe = RegExp(r'^`([^`\n]+)`');
  static final RegExp _bbSimpleOpenRe = RegExp(
    r'^\[(b|i|u|s|strike|color|size|url|img)(?:=([^\]]*))?\]',
    caseSensitive: false,
  );
  static final RegExp _stripUnknownBbRe = RegExp(
    r'\[/?(?:align|p|indent|font|backcolor|free|hide|fly|page|float|tr|td|table|sup|sub|media|audio|flash|qq)(?:=[^\]]*)?\]',
    caseSensitive: false,
  );

  static BbDocument parse(String raw) {
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\x00', '')
        .replaceAll(_postbgRe, '');
    if (normalized.trim().isEmpty) {
      return const BbDocument(
        blocks: <BbBlockNode>[],
        referencedAttachmentIds: <int>[],
      );
    }

    final attachmentIds = <int>[];
    final seenAttachments = <int>{};
    void recordAttachment(int aid) {
      if (aid > 0 && seenAttachments.add(aid)) {
        attachmentIds.add(aid);
      }
    }

    final blocks = _parseBlocks(normalized, recordAttachment);
    return BbDocument(
      blocks: blocks,
      referencedAttachmentIds: List<int>.unmodifiable(attachmentIds),
    );
  }

  static List<BbBlockNode> _parseBlocks(
    String input,
    void Function(int aid) recordAttachment, {
    int depth = 0,
  }) {
    if (depth > 8 || input.trim().isEmpty) return const <BbBlockNode>[];

    // 1) Extract top-level fenced code blocks, [code], [quote], [list], [i=s], [hr]
    // into placeholder tokens so inner lines don't interfere with paragraph splitting.
    final placeholders = <String, BbBlockNode>{};
    var working = input;

    String putBlock(BbBlockNode node) {
      final token = '\uE000BLK${placeholders.length}\uE001';
      placeholders[token] = node;
      return '\n\n$token\n\n';
    }

    // Fenced ```lang\n...\n```
    working = working.replaceAllMapped(_fencedCodeRe, (m) {
      final lang = (m.group(1) ?? '').trim();
      final code = _trimOuterNewlines(m.group(2) ?? '');
      return putBlock(
        BbCodeBlockNode(
          code: code,
          language: lang.isEmpty ? null : lang,
        ),
      );
    });

    // [code(=lang)]...[/code]
    working = working.replaceAllMapped(_bbCodeBlockRe, (m) {
      final lang = (m.group(1) ?? '').trim();
      final code = _trimOuterNewlines(m.group(2) ?? '');
      return putBlock(
        BbCodeBlockNode(
          code: code,
          language: lang.isEmpty ? null : lang,
        ),
      );
    });

    // [i=s]本帖最后由 ... 编辑[/i]
    working = working.replaceAllMapped(_editNoteRe, (m) {
      final note = _unescapeHtml((m.group(1) ?? '').trim());
      if (note.isEmpty) return '';
      return putBlock(BbEditNoteNode(note));
    });

    // [quote]...[/quote] (balanced outermost extraction for proper nesting)
    working = _replaceBalancedTag(
      working,
      'quote',
      (attr, inner) {
        final children = _parseBlocks(
          inner.trim(),
          recordAttachment,
          depth: depth + 1,
        );
        if (children.isEmpty) return '';
        return putBlock(
          BbQuoteNode(
            children: children,
            header: attr.trim().isEmpty ? null : _unescapeHtml(attr.trim()),
          ),
        );
      },
    );

    // [list(=1)]...[/list]
    working = _replaceBalancedTag(
      working,
      'list',
      (attr, inner) {
        final style = attr.trim();
        final ordered =
            style == '1' || style == 'a' || style == 'A' || style == 'i' || style == 'I';
        final rawItems = <String>[];
        if (inner.contains('[*]')) {
          final parts = inner.split('[*]');
          for (var i = 1; i < parts.length; i++) {
            final item = parts[i].replaceAll('[/*]', '').trim();
            if (item.isNotEmpty) rawItems.add(item);
          }
        } else {
          for (final line in inner.split('\n')) {
            if (line.trim().isNotEmpty) rawItems.add(line.trim());
          }
        }
        if (rawItems.isEmpty) return '';
        final parsedItems = rawItems
            .map((item) => _parseInline(item, recordAttachment))
            .where((nodes) => nodes.isNotEmpty)
            .toList(growable: false);
        if (parsedItems.isEmpty) return '';
        return putBlock(BbListNode(items: parsedItems, ordered: ordered));
      },
    );

    // [hr]
    working = working.replaceAllMapped(_hrTagRe, (_) {
      return putBlock(const BbDividerNode());
    });

    // Strip layout-only container tags while preserving content.
    working = working.replaceAll(_stripUnknownBbRe, '');

    // 2) Line-oriented Markdown block parsing (headings, blockquotes, lists, dividers, paragraphs).
    final lines = working.split('\n');
    final blocks = <BbBlockNode>[];
    final paraBuffer = <String>[];

    void flushParagraph() {
      if (paraBuffer.isEmpty) return;
      final joined = paraBuffer.join('\n').trim();
      paraBuffer.clear();
      if (joined.isEmpty) return;
      final inlines = _parseInline(joined, recordAttachment);
      if (inlines.isNotEmpty) {
        blocks.add(BbParagraphNode(inlines));
      }
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      if (trimmed.isEmpty) {
        flushParagraph();
        i++;
        continue;
      }

      if (placeholders.containsKey(trimmed)) {
        flushParagraph();
        blocks.add(placeholders[trimmed]!);
        i++;
        continue;
      }

      if (_mdDividerLineRe.hasMatch(trimmed)) {
        flushParagraph();
        blocks.add(const BbDividerNode());
        i++;
        continue;
      }

      final heading = _headingLineRe.firstMatch(trimmed);
      if (heading != null) {
        flushParagraph();
        final level = heading.group(1)!.length;
        final content = heading.group(2)!.trim();
        blocks.add(
          BbHeadingNode(
            level: level,
            children: _parseInline(content, recordAttachment),
          ),
        );
        i++;
        continue;
      }

      // Consecutive Markdown `> ...` quote lines
      if (_mdQuoteLineRe.hasMatch(trimmed)) {
        flushParagraph();
        final quotedLines = <String>[];
        while (i < lines.length && _mdQuoteLineRe.hasMatch(lines[i].trim())) {
          final m = _mdQuoteLineRe.firstMatch(lines[i].trim())!;
          quotedLines.add(m.group(1) ?? '');
          i++;
        }
        final childBlocks = _parseBlocks(
          quotedLines.join('\n'),
          recordAttachment,
          depth: depth + 1,
        );
        if (childBlocks.isNotEmpty) {
          blocks.add(BbQuoteNode(children: childBlocks));
        }
        continue;
      }

      // Consecutive Markdown unordered list lines
      if (_unorderedListLineRe.hasMatch(trimmed)) {
        flushParagraph();
        final items = <List<BbInlineNode>>[];
        while (i < lines.length &&
            _unorderedListLineRe.hasMatch(lines[i].trim())) {
          final m = _unorderedListLineRe.firstMatch(lines[i].trim())!;
          items.add(_parseInline(m.group(1)!.trim(), recordAttachment));
          i++;
        }
        blocks.add(BbListNode(items: items));
        continue;
      }

      // Consecutive Markdown ordered list lines
      if (_orderedListLineRe.hasMatch(trimmed)) {
        flushParagraph();
        final items = <List<BbInlineNode>>[];
        while (i < lines.length &&
            _orderedListLineRe.hasMatch(lines[i].trim())) {
          final m = _orderedListLineRe.firstMatch(lines[i].trim())!;
          items.add(_parseInline(m.group(1)!.trim(), recordAttachment));
          i++;
        }
        blocks.add(BbListNode(items: items, ordered: true));
        continue;
      }

      paraBuffer.add(line);
      i++;
    }

    flushParagraph();
    return List<BbBlockNode>.unmodifiable(blocks);
  }

  static List<BbInlineNode> _parseInline(
    String text,
    void Function(int aid) recordAttachment, {
    int depth = 0,
  }) {
    if (text.isEmpty) return const <BbInlineNode>[];
    if (depth > 8) {
      return <BbInlineNode>[BbTextNode(_unescapeHtml(text))];
    }

    final nodes = <BbInlineNode>[];
    final textBuf = StringBuffer();

    void flushText() {
      if (textBuf.isEmpty) return;
      final str = _unescapeHtml(textBuf.toString());
      textBuf.clear();
      if (str.isNotEmpty) {
        nodes.add(BbTextNode(str));
      }
    }

    var i = 0;
    final len = text.length;
    while (i < len) {
      final slice = text.substring(i);
      final ch = text[i];

      if (ch == '[') {
        // 1) [attach]123[/attach]
        final attachM = _attachBbRe.firstMatch(slice);
        if (attachM != null) {
          final aid = int.tryParse(attachM.group(1) ?? '') ?? 0;
          if (aid > 0) {
            flushText();
            recordAttachment(aid);
            nodes.add(BbAttachmentNode(attachmentId: aid));
            i += attachM.end;
            continue;
          }
        }

        // 2) [a:N] / [s:N] emoji
        final emojiM = _emojiShortRe.firstMatch(slice);
        if (emojiM != null) {
          flushText();
          nodes.add(
            BbEmojiNode(
              kind: emojiM.group(1)!.toLowerCase(),
              id: emojiM.group(2)!,
              raw: emojiM.group(0)!,
            ),
          );
          i += emojiM.end;
          continue;
        }

        // 3) [@name](at:UID) mention
        final mentionM = _mentionMdRe.firstMatch(slice);
        if (mentionM != null) {
          final uid = int.tryParse(mentionM.group(2) ?? '') ?? 0;
          if (uid > 0) {
            flushText();
            nodes.add(
              BbMentionNode(
                username: _unescapeHtml(mentionM.group(1)!.trim()),
                uid: uid,
              ),
            );
            i += mentionM.end;
            continue;
          }
        }

        // 4) Markdown link [label](https://...)
        final mdLinkM = _mdLinkRe.firstMatch(slice);
        if (mdLinkM != null) {
          final href = _safeHttpUrl(mdLinkM.group(2) ?? '');
          if (href != null) {
            flushText();
            final labelChildren = _parseInline(
              mdLinkM.group(1)!,
              recordAttachment,
              depth: depth + 1,
            );
            nodes.add(BbLinkNode(url: href, children: labelChildren));
            i += mdLinkM.end;
            continue;
          }
        }

        // 5) BBCode paired inline tags: [b], [i], [u], [s], [strike], [color=...], [size=...], [url], [img]
        final bbOpenM = _bbSimpleOpenRe.firstMatch(slice);
        if (bbOpenM != null) {
          final tagName = bbOpenM.group(1)!.toLowerCase();
          final attr = (bbOpenM.group(2) ?? '').trim();
          final closeIdx = _findMatchingCloseTag(text, i + bbOpenM.end, tagName);
          if (closeIdx != null) {
            final inner = text.substring(i + bbOpenM.end, closeIdx.start);
            flushText();
            if (tagName == 'url') {
              final targetUrl =
                  _safeHttpUrl(attr.isNotEmpty ? attr : inner.trim());
              if (targetUrl != null) {
                final children = inner.trim().isEmpty
                    ? <BbInlineNode>[BbTextNode(targetUrl)]
                    : _parseInline(inner, recordAttachment, depth: depth + 1);
                nodes.add(BbLinkNode(url: targetUrl, children: children));
              } else if (inner.trim().isNotEmpty) {
                nodes.addAll(
                  _parseInline(inner, recordAttachment, depth: depth + 1),
                );
              }
            } else if (tagName == 'img') {
              final imgUrl = _safeHttpUrl(inner.trim());
              if (imgUrl != null) {
                nodes.add(BbExternalImageNode(url: imgUrl));
              }
            } else {
              final children =
                  _parseInline(inner, recordAttachment, depth: depth + 1);
              if (children.isNotEmpty) {
                nodes.add(
                  BbStyledNode(
                    children: children,
                    bold: tagName == 'b',
                    italic: tagName == 'i',
                    underline: tagName == 'u',
                    strikethrough: tagName == 's' || tagName == 'strike',
                    color: tagName == 'color' && attr.isNotEmpty ? attr : null,
                    fontSize: tagName == 'size' ? _parseFontSize(attr) : null,
                  ),
                );
              }
            }
            i = closeIdx.end;
            continue;
          }
        }
      } else if (ch == '!') {
        // 1) ![alt](i:123) attachment image
        final mdAttachM = _attachMdRe.firstMatch(slice);
        if (mdAttachM != null) {
          final aid = int.tryParse(mdAttachM.group(2) ?? '') ?? 0;
          if (aid > 0) {
            flushText();
            recordAttachment(aid);
            final alt = mdAttachM.group(1)?.trim();
            nodes.add(
              BbAttachmentNode(
                attachmentId: aid,
                alt: (alt != null && alt.isNotEmpty) ? alt : null,
              ),
            );
            i += mdAttachM.end;
            continue;
          }
        }

        // 2) ![N](s) / ![N](a) NewBBS emoji
        final mdEmojiM = _emojiMdRe.firstMatch(slice);
        if (mdEmojiM != null) {
          flushText();
          nodes.add(
            BbEmojiNode(
              kind: mdEmojiM.group(2)!.toLowerCase(),
              id: mdEmojiM.group(1)!,
              raw: mdEmojiM.group(0)!,
            ),
          );
          i += mdEmojiM.end;
          continue;
        }

        // 3) ![alt](https://...) external image
        final mdImgM = _mdImageRe.firstMatch(slice);
        if (mdImgM != null) {
          final imgUrl = _safeHttpUrl(mdImgM.group(2) ?? '');
          if (imgUrl != null) {
            flushText();
            final alt = mdImgM.group(1)?.trim();
            nodes.add(
              BbExternalImageNode(
                url: imgUrl,
                alt: (alt != null && alt.isNotEmpty) ? alt : null,
              ),
            );
            i += mdImgM.end;
            continue;
          }
        }
      } else if (ch == '`') {
        final codeM = _mdInlineCodeRe.firstMatch(slice);
        if (codeM != null) {
          flushText();
          nodes.add(BbInlineCodeNode(codeM.group(1)!));
          i += codeM.end;
          continue;
        }
      } else if (ch == '*') {
        final boldM = _mdBoldRe.firstMatch(slice);
        if (boldM != null) {
          flushText();
          nodes.add(
            BbStyledNode(
              bold: true,
              children: _parseInline(
                boldM.group(1)!,
                recordAttachment,
                depth: depth + 1,
              ),
            ),
          );
          i += boldM.end;
          continue;
        }
        final italicM = _mdItalicRe.firstMatch(slice);
        if (italicM != null) {
          flushText();
          nodes.add(
            BbStyledNode(
              italic: true,
              children: _parseInline(
                italicM.group(1)!,
                recordAttachment,
                depth: depth + 1,
              ),
            ),
          );
          i += italicM.end;
          continue;
        }
      } else if (ch == '~') {
        final strikeM = _mdStrikeRe.firstMatch(slice);
        if (strikeM != null) {
          flushText();
          nodes.add(
            BbStyledNode(
              strikethrough: true,
              children: _parseInline(
                strikeM.group(1)!,
                recordAttachment,
                depth: depth + 1,
              ),
            ),
          );
          i += strikeM.end;
          continue;
        }
      }

      textBuf.write(ch);
      i++;
    }

    flushText();
    return List<BbInlineNode>.unmodifiable(nodes);
  }

  static String _replaceBalancedTag(
    String input,
    String tagName,
    String Function(String attr, String inner) replacer,
  ) {
    final openRe = RegExp(
      r'\[' + tagName + r'(?:=([^\]]*))?\]',
      caseSensitive: false,
    );
    final closeTag = '[/$tagName]';
    final lower = input.toLowerCase();
    if (!lower.contains('[$tagName')) return input;

    final out = StringBuffer();
    var cursor = 0;
    while (cursor < input.length) {
      final match = openRe.firstMatch(input.substring(cursor));
      if (match == null) {
        out.write(input.substring(cursor));
        break;
      }
      final absStart = cursor + match.start;
      final bodyStart = cursor + match.end;
      final closeSpan = _findMatchingCloseTag(input, bodyStart, tagName);
      if (closeSpan == null) {
        out.write(input.substring(cursor, bodyStart));
        cursor = bodyStart;
        continue;
      }
      out.write(input.substring(cursor, absStart));
      final attr = match.group(1) ?? '';
      final inner = input.substring(bodyStart, closeSpan.start);
      out.write(replacer(attr, inner));
      cursor = closeSpan.end;
    }
    assert(closeTag.isNotEmpty);
    return out.toString();
  }

  static ({int start, int end})? _findMatchingCloseTag(
    String text,
    int fromIndex,
    String tagName,
  ) {
    final tokenRe = RegExp(
      r'\[(/?)' + tagName + r'(?:=[^\]]*)?\]',
      caseSensitive: false,
    );
    var depth = 1;
    for (final m in tokenRe.allMatches(text, fromIndex)) {
      final isClose = m.group(1) == '/';
      if (isClose) {
        depth--;
        if (depth == 0) {
          return (start: m.start, end: m.end);
        }
      } else {
        depth++;
      }
    }
    return null;
  }

  static String? _safeHttpUrl(String raw) {
    final clean = _unescapeHtml(raw).trim().replaceAll('"', '').replaceAll("'", '');
    final uri = Uri.tryParse(clean);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty) {
      return clean;
    }
    return null;
  }

  static double? _parseFontSize(String raw) {
    final clean = raw.trim().toLowerCase().replaceAll('px', '');
    final numVal = double.tryParse(clean);
    if (numVal == null) return null;
    // Discuz sizes 1..7 map cleanly to logical font sizes; larger values treated as px.
    if (numVal >= 1 && numVal <= 7) {
      return switch (numVal.round()) {
        1 => 11.0,
        2 => 13.0,
        3 => 15.0,
        4 => 17.0,
        5 => 20.0,
        6 => 24.0,
        _ => 28.0,
      };
    }
    return numVal.clamp(11.0, 32.0);
  }

  static String _trimOuterNewlines(String value) {
    var start = 0;
    var end = value.length;
    while (start < end && value[start] == '\n') {
      start++;
    }
    while (end > start && value[end - 1] == '\n') {
      end--;
    }
    return value.substring(start, end);
  }

  static String _unescapeHtml(String input) {
    if (!input.contains('&')) return input.replaceAll('\u00A0', ' ');
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .replaceAll('\u00A0', ' ');
  }
}
