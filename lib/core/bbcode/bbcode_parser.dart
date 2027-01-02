import 'package:meta/meta.dart';

import '../utils/thread_jump_parser.dart';

/// Parsed BBCode + Markdown AST document ready for native Flutter `Text.rich`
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

  static String _normalizeForQuoteCompare(String raw) {
    return raw
        .replaceAll(RegExp(r'[\s…]+'), '')
        .replaceAll('...', '')
        .trim()
        .toLowerCase();
  }

  /// Returns `true` when [blocks.first] is a [BbQuoteNode] quoting the same
  /// post already represented by structured `reply_to` metadata, preventing
  /// duplicate stacked quote boxes above a reply body.
  bool hasDuplicateLeadingQuote({
    String? pid,
    int? floor,
    String? author,
    String? snippet,
  }) {
    if (blocks.isEmpty) return false;
    final first = blocks.first;
    if (first is! BbQuoteNode) return false;

    final rPid = (pid ?? '').trim();
    final qPid = (first.targetPid ?? '').trim();
    if (rPid.isNotEmpty && qPid.isNotEmpty) {
      return rPid == qPid;
    }

    if (floor != null && floor > 0 && first.targetFloor != null && first.targetFloor! > 0) {
      return first.targetFloor == floor;
    }

    final normSnippet = _normalizeForQuoteCompare(snippet ?? '');
    final normQuote = _normalizeForQuoteCompare(first.toPlainText());
    if (normSnippet.length >= 6) {
      final probeLen = normSnippet.length < 16 ? normSnippet.length : 16;
      return normQuote.contains(normSnippet.substring(0, probeLen));
    }

    // Only fall back to author-only matching when no snippet is available to
    // corroborate content (prevents merging two distinct posts by the same author).
    if (normSnippet.isEmpty) {
      final rAuthor = (author ?? '').trim().toLowerCase();
      if (rAuthor.isNotEmpty) {
        final qAuthor = (first.author ?? '').trim().toLowerCase();
        if (qAuthor.isNotEmpty && qAuthor == rAuthor) {
          return true;
        }
        final qHeader = (first.header ?? '').trim().toLowerCase();
        if (qHeader.isNotEmpty && qHeader.contains(rAuthor)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Enriches a duplicate leading [BbQuoteNode] with any missing jump metadata
  /// (`targetPid`, `targetFloor`, `author`) from structured `reply_to` so
  /// `"查看原楼 ↗"` stays clickable after suppressing the redundant reply chip.
  BbDocument mergeLeadingQuoteMetadata({
    String? pid,
    int? floor,
    String? author,
  }) {
    if (blocks.isEmpty) return this;
    final first = blocks.first;
    if (first is! BbQuoteNode) return this;

    final nextPid = (first.targetPid != null && first.targetPid!.isNotEmpty)
        ? first.targetPid
        : ((pid != null && pid.trim().isNotEmpty) ? pid.trim() : null);
    final nextFloor = (first.targetFloor != null && first.targetFloor! > 0)
        ? first.targetFloor
        : ((floor != null && floor > 0) ? floor : null);
    final nextAuthor = (first.author != null && first.author!.isNotEmpty)
        ? first.author
        : ((author != null && author.trim().isNotEmpty) ? author.trim() : null);

    if (nextPid == first.targetPid &&
        nextFloor == first.targetFloor &&
        nextAuthor == first.author) {
      return this;
    }

    final updatedFirst = BbQuoteNode(
      children: first.children,
      header: first.header,
      author: nextAuthor,
      targetFloor: nextFloor,
      targetPid: nextPid,
      targetThreadId: first.targetThreadId,
    );
    return BbDocument(
      blocks: List<BbBlockNode>.unmodifiable(
        <BbBlockNode>[updatedFirst, ...blocks.skip(1)],
      ),
      referencedAttachmentIds: referencedAttachmentIds,
    );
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

/// Column text alignment for [BbTableNode].
enum BbTableAlign { left, center, right }

/// Media block category for [BbMediaNode].
enum BbMediaKind { audio, video, media }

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
  const BbQuoteNode({
    required this.children,
    this.header,
    this.author,
    this.targetFloor,
    this.targetPid,
    this.targetThreadId,
  });

  final List<BbBlockNode> children;
  final String? header;
  final String? author;
  final int? targetFloor;
  final String? targetPid;
  final int? targetThreadId;

  bool get hasJumpTarget =>
      (targetPid != null && targetPid!.isNotEmpty) ||
      (targetFloor != null && targetFloor! > 0) ||
      (targetThreadId != null && targetThreadId! > 0);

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

/// BBCode `[table][tr][td]` or GFM Markdown pipe table.
@immutable
class BbTableNode extends BbBlockNode {
  const BbTableNode({
    this.headers = const <List<BbInlineNode>>[],
    required this.rows,
    this.alignments = const <BbTableAlign>[],
  });

  final List<List<BbInlineNode>> headers;
  final List<List<List<BbInlineNode>>> rows;
  final List<BbTableAlign> alignments;

  int get columnCount {
    var maxCols = headers.length;
    for (final row in rows) {
      if (row.length > maxCols) maxCols = row.length;
    }
    return maxCols;
  }

  @override
  String toPlainText() {
    final lines = <String>[];
    if (headers.isNotEmpty) {
      lines.add(
        headers.map((c) => c.map((n) => n.toPlainText()).join().trim()).join(' | '),
      );
    }
    for (final row in rows) {
      lines.add(
        row.map((c) => c.map((n) => n.toPlainText()).join().trim()).join(' | '),
      );
    }
    return lines.join('\n');
  }
}

/// Collapsible `[spoiler]` / `[collapse]` / `[hide]` card.
@immutable
class BbSpoilerNode extends BbBlockNode {
  const BbSpoilerNode({
    required this.children,
    this.title,
    this.kind = 'spoiler',
  });

  final List<BbBlockNode> children;
  final String? title;
  final String kind;

  @override
  String toPlainText() {
    final heading = (title != null && title!.trim().isNotEmpty)
        ? title!.trim()
        : (kind == 'hide' ? '隐藏内容' : '折叠内容');
    final body = children
        .map((c) => c.toPlainText())
        .where((s) => s.trim().isNotEmpty)
        .join('\n');
    return body.isEmpty ? '[$heading]' : '[$heading]\n$body';
  }
}

/// Embedded `[audio]` / `[video]` / `[media]` card.
@immutable
class BbMediaNode extends BbBlockNode {
  const BbMediaNode({
    required this.kind,
    required this.url,
    this.title,
  });

  final BbMediaKind kind;
  final String url;
  final String? title;

  @override
  String toPlainText() {
    final prefix = switch (kind) {
      BbMediaKind.audio => '音频',
      BbMediaKind.video => '视频',
      BbMediaKind.media => '媒体',
    };
    if (title != null && title!.trim().isNotEmpty) {
      return '[$prefix: ${title!.trim()}] $url';
    }
    return '[$prefix] $url';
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

/// Resolved internal App route for a Qingshuihepan / FuckUESTC URL so internal
/// links NEVER escape back to `bbs.uestc.edu.cn` in an external browser.
@immutable
class InternalAppRouteMatch {
  const InternalAppRouteMatch({
    required this.route,
    this.threadJump,
    this.authorUid,
    this.authorName,
    this.forumId,
  });

  final String route;
  final ThreadJumpTarget? threadJump;
  final int? authorUid;
  final String? authorName;
  final int? forumId;
}

/// Intercepts Qingshuihepan (`bbs.uestc.edu.cn`) and archive
/// (`bbs.fuckuestc.com`) thread, author, and forum URLs into in-app routes.
InternalAppRouteMatch? parseInternalHepanRoute(String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;

  final threadJump = parseThreadJumpTarget(trimmed);
  if (threadJump != null) {
    return InternalAppRouteMatch(
      route: threadJump.toAppRoute(),
      threadJump: threadJump,
    );
  }

  final normalized =
      trimmed.startsWith('/') ? 'https://bbs.fuckuestc.com$trimmed' : trimmed;
  final uri = Uri.tryParse(normalized);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  final host = uri.host.toLowerCase();
  if (host != 'bbs.uestc.edu.cn' && host != 'bbs.fuckuestc.com') {
    return null;
  }

  final path = uri.path;
  final lowerPath = path.toLowerCase();
  final query = uri.queryParameters;

  // Author profile: /author/<uid>, /user/<uid>, /space-uid-<uid>.html,
  // /home.php?mod=space&uid=<uid>
  final authorPathMatch =
      RegExp(r'^/(?:new/)?(?:author|user)/([1-9]\d*)(?:/|$)', caseSensitive: false)
          .firstMatch(path);
  if (authorPathMatch != null) {
    final uid = int.tryParse(authorPathMatch.group(1) ?? '');
    if (uid != null && uid > 0) {
      return InternalAppRouteMatch(route: '/author/$uid', authorUid: uid);
    }
  }
  final spaceSeoMatch =
      RegExp(r'^/space-uid-([1-9]\d*)\.html$', caseSensitive: false)
          .firstMatch(path);
  if (spaceSeoMatch != null) {
    final uid = int.tryParse(spaceSeoMatch.group(1) ?? '');
    if (uid != null && uid > 0) {
      return InternalAppRouteMatch(route: '/author/$uid', authorUid: uid);
    }
  }
  if (lowerPath == '/home.php' || lowerPath.endsWith('/home.php')) {
    final uid = int.tryParse((query['uid'] ?? '').trim());
    if (uid != null && uid > 0) {
      return InternalAppRouteMatch(route: '/author/$uid', authorUid: uid);
    }
    final uname = (query['username'] ?? '').trim();
    if (uname.isNotEmpty) {
      final route = Uri(
        path: '/explore',
        queryParameters: <String, String>{'q': '@$uname'},
      ).toString();
      return InternalAppRouteMatch(route: route, authorName: uname);
    }
  }
  final authorNamePath =
      RegExp(r'^/author/([^/?#]+)$', caseSensitive: false).firstMatch(path);
  if (authorNamePath != null) {
    final uname = Uri.decodeComponent(authorNamePath.group(1) ?? '').trim();
    if (uname.isNotEmpty) {
      final route = Uri(
        path: '/explore',
        queryParameters: <String, String>{'q': '@$uname'},
      ).toString();
      return InternalAppRouteMatch(route: route, authorName: uname);
    }
  }

  // Forum: /forum/<fid>, /forum-<fid>-1.html, /forum.php?mod=forumdisplay&fid=<fid>
  final forumPathMatch =
      RegExp(r'^/(?:new/)?forum/([1-9]\d*)(?:/|$)', caseSensitive: false)
          .firstMatch(path);
  if (forumPathMatch != null) {
    final fid = int.tryParse(forumPathMatch.group(1) ?? '');
    if (fid != null && fid > 0) {
      return InternalAppRouteMatch(route: '/forums?fid=$fid', forumId: fid);
    }
  }
  final forumSeoMatch =
      RegExp(r'^/forum-([1-9]\d*)-\d+\.html$', caseSensitive: false)
          .firstMatch(path);
  if (forumSeoMatch != null) {
    final fid = int.tryParse(forumSeoMatch.group(1) ?? '');
    if (fid != null && fid > 0) {
      return InternalAppRouteMatch(route: '/forums?fid=$fid', forumId: fid);
    }
  }
  if (lowerPath == '/forum.php' || lowerPath.endsWith('/forum.php')) {
    final fid = int.tryParse((query['fid'] ?? '').trim());
    if (fid != null && fid > 0) {
      return InternalAppRouteMatch(route: '/forums?fid=$fid', forumId: fid);
    }
  }

  return null;
}

/// Pure-Dart AST parser for Discuz BBCode, NewBBS Markdown/emojis/mentions,
/// tables, spoilers, media tags, bare URLs, and attachments.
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
  static final RegExp _gfmTableSepRe = RegExp(
    r'^\|?\s*:?-{2,}:?\s*(?:\|\s*:?-{2,}:?\s*)+\|?$',
  );
  static final RegExp _bbTrRe = RegExp(
    r'\[tr(?:=[^\]]*)?\]([\s\S]*?)\[/tr\]',
    caseSensitive: false,
  );
  static final RegExp _bbCellRe = RegExp(
    r'\[(t[dh])(?:=[^\]]*)?\]([\s\S]*?)\[/\1\]',
    caseSensitive: false,
  );
  static final RegExp _quoteFindPostUrlRe = RegExp(
    r'\[url=([^\]]*(?:findpost|viewthread|/thread/|/?goto/)[^\]]*)\]([\s\S]*?)\[/url\]',
    caseSensitive: false,
  );
  static final RegExp _quoteFloorHintRe = RegExp(
    r'(?:#|第\s*)([1-9]\d*)\s*楼',
  );
  static final RegExp _quotePostedByRe = RegExp(
    r'^([^\s\n@]{1,40})\s+发表于\s+',
  );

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
    r'^\[([^\]]+)\]\(((?:https?://|/?goto/|/?thread/|/?forum\.php\?)[^)\s]+)\)',
    caseSensitive: false,
  );
  static final RegExp _bareUrlRe = RegExp(
    r'^https?://[^\s<>"\x27\[\u3000-\u303f\uff00-\uffef]+',
    caseSensitive: false,
  );
  static final RegExp _bareGotoRe = RegExp(
    r'^/?goto/([1-9]\d*)(?:/([1-9]\d{0,17}))?(?![A-Za-z0-9_/])',
    caseSensitive: false,
  );
  static final RegExp _bareMentionRe = RegExp(
    r'^@([A-Za-z0-9_\-\u4e00-\u9fff]{2,24})(?![A-Za-z0-9_.\-])',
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
    r'\[/?(?:align|p|indent|font|backcolor|free|fly|page|float|sup|sub|flash|qq)(?:=[^\]]*)?\]',
    caseSensitive: false,
  );

  static final RegExp _mdQuoteGotoHeaderRe = RegExp(
    r'^(.+?)\s*发表于\s*\[([^\]]+)\]\(/goto/(?:(\d+)/)?(\d+)\)\s*$',
  );
  static const int _maxParseCacheEntries = 256;
  static final Map<String, BbDocument> _parseCache = <String, BbDocument>{};

  static BbDocument parse(String raw) {
    final cached = _parseCache.remove(raw);
    if (cached != null) {
      _parseCache[raw] = cached;
      return cached;
    }
    final normalized = raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('\x00', '')
        .replaceAll(_postbgRe, '');
    if (normalized.trim().isEmpty) {
      const empty = BbDocument(
        blocks: <BbBlockNode>[],
        referencedAttachmentIds: <int>[],
      );
      _putParseCache(raw, empty);
      return empty;
    }

    final attachmentIds = <int>[];
    final seenAttachments = <int>{};
    void recordAttachment(int aid) {
      if (aid > 0 && seenAttachments.add(aid)) {
        attachmentIds.add(aid);
      }
    }

    final blocks = _parseBlocks(normalized, recordAttachment);
    final doc = BbDocument(
      blocks: blocks,
      referencedAttachmentIds: List<int>.unmodifiable(attachmentIds),
    );
    _putParseCache(raw, doc);
    return doc;
  }

  static void _putParseCache(String key, BbDocument doc) {
    if (key.length > 32768) return;
    _parseCache[key] = doc;
    while (_parseCache.length > _maxParseCacheEntries) {
      _parseCache.remove(_parseCache.keys.first);
    }
  }

  static List<BbBlockNode> _parseBlocks(
    String input,
    void Function(int aid) recordAttachment, {
    int depth = 0,
  }) {
    if (depth > 8 || input.trim().isEmpty) return const <BbBlockNode>[];

    final placeholders = <String, BbBlockNode>{};
    var working = input;

    String putBlock(BbBlockNode node) {
      final token = '\uE000BLK${placeholders.length}\uE001';
      placeholders[token] = node;
      return '\n\n$token\n\n';
    }

    // 1) Fenced ```lang\n...\n```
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

    // 2) [code(=lang)]...[/code]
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

    // 3) [i=s]本帖最后由 ... 编辑[/i]
    working = working.replaceAllMapped(_editNoteRe, (m) {
      final note = _unescapeHtml((m.group(1) ?? '').trim());
      if (note.isEmpty) return '';
      return putBlock(BbEditNoteNode(note));
    });

    // 4) [spoiler] / [collapse] / [hide] collapsible blocks
    for (final tag in const <String>['spoiler', 'collapse', 'hide']) {
      working = _replaceBalancedTag(
        working,
        tag,
        (attr, inner) {
          final children = _parseBlocks(
            inner.trim(),
            recordAttachment,
            depth: depth + 1,
          );
          if (children.isEmpty) return '';
          final cleanTitle = _unescapeHtml(attr.trim());
          return putBlock(
            BbSpoilerNode(
              children: children,
              title: cleanTitle.isEmpty ? null : cleanTitle,
              kind: tag,
            ),
          );
        },
      );
    }

    // 5) [audio] / [video] / [media] cards
    for (final pair in const <(String, BbMediaKind)>[
      ('audio', BbMediaKind.audio),
      ('video', BbMediaKind.video),
      ('media', BbMediaKind.media),
    ]) {
      final tag = pair.$1;
      final kind = pair.$2;
      working = _replaceBalancedTag(
        working,
        tag,
        (attr, inner) {
          final candidate = _safeMediaUrl(inner.trim());
          if (candidate == null) return inner;
          final rawAttr = _unescapeHtml(attr.trim());
          // Ignore Discuz dimension attributes like "x,500,375" as titles.
          final isDimensionAttr =
              RegExp(r'^[a-z0-9,.\s%]+$', caseSensitive: false)
                  .hasMatch(rawAttr) &&
              rawAttr.contains(',');
          return putBlock(
            BbMediaNode(
              kind: kind,
              url: candidate,
              title: (rawAttr.isEmpty || isDimensionAttr) ? null : rawAttr,
            ),
          );
        },
      );
    }

    // 6) [table][tr][td/th]...[/table]
    working = _replaceBalancedTag(
      working,
      'table',
      (attr, inner) {
        final table = _parseBbTable(inner, recordAttachment);
        if (table == null) return inner;
        return putBlock(table);
      },
    );

    // 7) [quote]...[/quote] with Discuz jump target extraction
    working = _replaceBalancedTag(
      working,
      'quote',
      (attr, inner) {
        final quoteNode = _buildQuoteNode(
          attr: attr,
          inner: inner,
          recordAttachment: recordAttachment,
          depth: depth,
        );
        if (quoteNode == null) return '';
        return putBlock(quoteNode);
      },
    );

    // 8) [list(=1)]...[/list]
    working = _replaceBalancedTag(
      working,
      'list',
      (attr, inner) {
        final style = attr.trim();
        final ordered = style == '1' ||
            style == 'a' ||
            style == 'A' ||
            style == 'i' ||
            style == 'I';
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

    // 9) [hr]
    working = working.replaceAllMapped(_hrTagRe, (_) {
      return putBlock(const BbDividerNode());
    });

    // Strip remaining layout-only container tags while preserving content.
    working = working.replaceAll(_stripUnknownBbRe, '');
    // Clean orphaned table/cell tags outside valid [table] blocks.
    working = working.replaceAll(
      RegExp(r'\[/?(?:table|tr|td|th)(?:=[^\]]*)?\]', caseSensitive: false),
      '',
    );

    // 10) Line-oriented Markdown block parsing (headings, GFM tables,
    // blockquotes, lists, dividers, paragraphs).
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

      // GFM Markdown pipe table: header row + separator row + 0..N body rows.
      if (trimmed.contains('|') &&
          i + 1 < lines.length &&
          _gfmTableSepRe.hasMatch(lines[i + 1].trim())) {
        final headerCells = _splitMarkdownTableRow(trimmed);
        final sepCells = _splitMarkdownTableRow(lines[i + 1].trim());
        if (headerCells.isNotEmpty && sepCells.isNotEmpty) {
          flushParagraph();
          final alignments = sepCells.map((cell) {
            final t = cell.trim();
            final left = t.startsWith(':');
            final right = t.endsWith(':');
            if (left && right) return BbTableAlign.center;
            if (right) return BbTableAlign.right;
            return BbTableAlign.left;
          }).toList(growable: false);
          final parsedHeaders = headerCells
              .map((c) => _parseInline(c, recordAttachment))
              .toList(growable: false);
          final bodyRows = <List<List<BbInlineNode>>>[];
          i += 2;
          while (i < lines.length) {
            final rowTrimmed = lines[i].trim();
            if (rowTrimmed.isEmpty ||
                !rowTrimmed.contains('|') ||
                placeholders.containsKey(rowTrimmed)) {
              break;
            }
            final cells = _splitMarkdownTableRow(rowTrimmed);
            if (cells.isEmpty) break;
            bodyRows.add(
              cells
                  .map((c) => _parseInline(c, recordAttachment))
                  .toList(growable: false),
            );
            i++;
          }
          blocks.add(
            BbTableNode(
              headers: parsedHeaders,
              rows: bodyRows,
              alignments: alignments,
            ),
          );
          continue;
        }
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
        String? mdQuoteHeader;
        String? mdQuoteAuthor;
        String? mdQuotePid;
        int? mdQuoteThreadId;
        if (quotedLines.isNotEmpty) {
          final hdrM = _mdQuoteGotoHeaderRe.firstMatch(quotedLines.first.trim());
          if (hdrM != null) {
            final rawAuthor = _unescapeHtml(hdrM.group(1)!.trim());
            final timeStr = hdrM.group(2)!.trim();
            mdQuoteAuthor = rawAuthor.isNotEmpty ? rawAuthor : null;
            mdQuoteHeader =
                rawAuthor.isNotEmpty ? '$rawAuthor 发表于 $timeStr' : timeStr;
            final rawTid = hdrM.group(3);
            if (rawTid != null && rawTid.isNotEmpty) {
              mdQuoteThreadId = int.tryParse(rawTid);
            }
            mdQuotePid = hdrM.group(4);
            quotedLines.removeAt(0);
          }
        }
        final childBlocks = _parseBlocks(
          quotedLines.join('\n'),
          recordAttachment,
          depth: depth + 1,
        );
        if (childBlocks.isNotEmpty || mdQuoteHeader != null) {
          blocks.add(
            BbQuoteNode(
              children: childBlocks,
              header: mdQuoteHeader,
              author: mdQuoteAuthor,
              targetPid: mdQuotePid,
              targetThreadId: mdQuoteThreadId,
            ),
          );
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

  static BbQuoteNode? _buildQuoteNode({
    required String attr,
    required String inner,
    required void Function(int aid) recordAttachment,
    required int depth,
  }) {
    var workingInner = inner.trim();
    String? header = attr.trim().isEmpty ? null : _unescapeHtml(attr.trim());
    String? author;
    String? targetPid;
    int? targetThreadId;
    int? targetFloor;

    // Parse `[quote=author,pid]` shorthand if present.
    if (header != null && header.contains(',')) {
      final parts = header.split(',');
      if (parts.length == 2 && RegExp(r'^\d+$').hasMatch(parts[1].trim())) {
        author = parts[0].trim();
        targetPid = parts[1].trim();
        header = author;
      }
    }

    // Detect Discuz quote link `[size=2][url=forum.php?mod=redirect&goto=findpost&pid=...&ptid=...]author 发表于 ...[/url][/size]`
    final urlMatch = _quoteFindPostUrlRe.firstMatch(workingInner);
    if (urlMatch != null) {
      final rawHref = _unescapeHtml(urlMatch.group(1) ?? '').trim();
      final syntheticHref = rawHref.startsWith('http://') ||
              rawHref.startsWith('https://')
          ? rawHref
          : 'https://bbs.uestc.edu.cn/${rawHref.replaceFirst(RegExp(r'^/+'), '')}';
      final jump = parseThreadJumpTarget(syntheticHref);
      if (jump != null) {
        targetThreadId ??= jump.threadId;
        targetPid ??= jump.pid;
        targetFloor ??= jump.floor;
      }
      final labelPlain = _unescapeHtml(
        (urlMatch.group(2) ?? '').replaceAll(RegExp(r'\[[^\]]+\]'), ''),
      ).trim();
      if (labelPlain.isNotEmpty) {
        header ??= labelPlain;
        final byM = _quotePostedByRe.firstMatch(labelPlain);
        if (byM != null) {
          author ??= byM.group(1)?.trim();
        }
      }
      // Strip the extracted header line cleanly if it sits at the start of the quote.
      final before = workingInner.substring(0, urlMatch.start);
      final after = workingInner.substring(urlMatch.end);
      final cleanedBefore = before.replaceAll(
        RegExp(r'\[(?:size|color|b|i)(?:=[^\]]*)?\]\s*$', caseSensitive: false),
        '',
      );
      final cleanedAfter = after.replaceFirst(
        RegExp(r'^\s*(?:\[/(?:size|color|b|i)\]\s*)+', caseSensitive: false),
        '',
      );
      if (cleanedBefore.trim().isEmpty) {
        workingInner = cleanedAfter.trim();
      }
    }

    if (targetFloor == null) {
      final floorMatch = _quoteFloorHintRe.firstMatch(header ?? '');
      if (floorMatch != null) {
        targetFloor = int.tryParse(floorMatch.group(1) ?? '');
      }
    }

    final children = _parseBlocks(
      workingInner,
      recordAttachment,
      depth: depth + 1,
    );
    if (children.isEmpty && (header == null || header.trim().isEmpty)) {
      return null;
    }
    return BbQuoteNode(
      children: children,
      header: header,
      author: author,
      targetFloor: targetFloor,
      targetPid: targetPid,
      targetThreadId: targetThreadId,
    );
  }

  static BbTableNode? _parseBbTable(
    String inner,
    void Function(int aid) recordAttachment,
  ) {
    final headers = <List<BbInlineNode>>[];
    final rows = <List<List<BbInlineNode>>>[];
    var isFirstRow = true;

    for (final trMatch in _bbTrRe.allMatches(inner)) {
      final trBody = trMatch.group(1) ?? '';
      final rowCells = <List<BbInlineNode>>[];
      var allTh = true;
      var hasCells = false;
      for (final cellMatch in _bbCellRe.allMatches(trBody)) {
        hasCells = true;
        final cellTag = (cellMatch.group(1) ?? 'td').toLowerCase();
        if (cellTag != 'th') allTh = false;
        final cellText = (cellMatch.group(2) ?? '').trim();
        rowCells.add(_parseInline(cellText, recordAttachment));
      }
      if (!hasCells) continue;
      if (isFirstRow && allTh) {
        headers.addAll(rowCells);
      } else {
        rows.add(rowCells);
      }
      isFirstRow = false;
    }

    if (headers.isEmpty && rows.isEmpty) return null;
    return BbTableNode(headers: headers, rows: rows);
  }

  static List<String> _splitMarkdownTableRow(String line) {
    var s = line.trim();
    if (s.startsWith('|')) s = s.substring(1);
    if (s.endsWith('|')) s = s.substring(0, s.length - 1);
    if (s.trim().isEmpty) return const <String>[];
    final out = <String>[];
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (s[i] == r'\' && i + 1 < s.length && s[i + 1] == '|') {
        buf.write('|');
        i++;
      } else if (s[i] == '|') {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(s[i]);
      }
    }
    out.add(buf.toString().trim());
    return out;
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
      final ch = text[i];

      if (ch == '[') {
        final slice = text.substring(i);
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

        // 4) Markdown link [label](https://... or /goto/... or goto/...)
        final mdLinkM = _mdLinkRe.firstMatch(slice);
        if (mdLinkM != null) {
          final href = _safeLinkUrl(mdLinkM.group(2) ?? '');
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
                  _safeLinkUrl(attr.isNotEmpty ? attr : inner.trim());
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
        final slice = text.substring(i);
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
      } else if ((ch == 'h' || ch == 'H') &&
          (i == 0 || !_isAsciiAlnum(text.codeUnitAt(i - 1))) &&
          i + 7 < len &&
          (text.startsWith('http://', i) ||
              text.startsWith('https://', i) ||
              text.substring(i, i + 7).toLowerCase() == 'http://' ||
              (i + 8 <= len &&
                  text.substring(i, i + 8).toLowerCase() == 'https://'))) {
        final slice = text.substring(i);
        // Bare https:// or http:// auto-linkification
        final bareM = _bareUrlRe.firstMatch(slice);
        if (bareM != null) {
          final trimmedUrl = _trimBalancedUrlPunctuation(bareM.group(0)!);
          final safeUrl = _safeHttpUrl(trimmedUrl);
          if (safeUrl != null) {
            flushText();
            nodes.add(
              BbLinkNode(
                url: safeUrl,
                children: <BbInlineNode>[BbTextNode(safeUrl)],
              ),
            );
            i += trimmedUrl.length;
            continue;
          }
        }
      } else if ((ch == '/' || ch == 'g' || ch == 'G') &&
          (i == 0 || !_isBareGotoPrevDisallowed(text.codeUnitAt(i - 1)))) {
        final slice = text.substring(i);
        final bareGotoM = _bareGotoRe.firstMatch(slice);
        if (bareGotoM != null) {
          final rawMatch = bareGotoM.group(0)!;
          final jump = parseThreadJumpTarget(rawMatch);
          if (jump != null) {
            final first = bareGotoM.group(1)!;
            final second = bareGotoM.group(2);
            final href = second != null ? '/goto/$first/$second' : '/goto/$first';
            flushText();
            nodes.add(
              BbLinkNode(
                url: href,
                children: <BbInlineNode>[BbTextNode(rawMatch)],
              ),
            );
            i += rawMatch.length;
            continue;
          }
        }
      } else if (ch == '@' &&
          (i == 0 || !_isAsciiAlnum(text.codeUnitAt(i - 1)))) {
        final slice = text.substring(i);
        final bareMentionM = _bareMentionRe.firstMatch(slice);
        if (bareMentionM != null) {
          final uname = bareMentionM.group(1)!.trim();
          if (uname.isNotEmpty) {
            flushText();
            nodes.add(BbMentionNode(username: uname, uid: 0));
            i += bareMentionM.end;
            continue;
          }
        }
      } else if (ch == '`') {
        final slice = text.substring(i);
        final codeM = _mdInlineCodeRe.firstMatch(slice);
        if (codeM != null) {
          flushText();
          nodes.add(BbInlineCodeNode(codeM.group(1)!));
          i += codeM.end;
          continue;
        }
      } else if (ch == '*') {
        final slice = text.substring(i);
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
        final slice = text.substring(i);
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

  static bool _isAsciiAlnum(int unit) {
    return (unit >= 48 && unit <= 57) ||
        (unit >= 65 && unit <= 90) ||
        (unit >= 97 && unit <= 122);
  }

  static bool _isBareGotoPrevDisallowed(int unit) {
    if (_isAsciiAlnum(unit)) return true;
    return unit == 47 || // /
        unit == 46 || // .
        unit == 58 || // :
        unit == 45 || // -
        unit == 95 || // _
        unit == 63 || // ?
        unit == 38 || // &
        unit == 61 || // =
        unit == 64 || // @
        unit == 92; // \
  }

  /// Trims trailing sentence punctuation from auto-linked URLs while preserving
  /// balanced parentheses like `https://en.wikipedia.org/wiki/Foo_(bar)`.
  static String _trimBalancedUrlPunctuation(String raw) {
    var end = raw.length;
    while (end > 0) {
      final last = raw[end - 1];
      if (last == '.' ||
          last == ',' ||
          last == ';' ||
          last == ':' ||
          last == '!' ||
          last == '?' ||
          last == '>' ||
          last == '}' ||
          last == ']') {
        end--;
        continue;
      }
      if (last == ')') {
        final slice = raw.substring(0, end);
        final opens = '('.allMatches(slice).length;
        final closes = ')'.allMatches(slice).length;
        if (closes > opens) {
          end--;
          continue;
        }
      }
      break;
    }
    return raw.substring(0, end);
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
    final clean =
        _unescapeHtml(raw).trim().replaceAll('"', '').replaceAll("'", '');
    final uri = Uri.tryParse(clean);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty) {
      return clean;
    }
    return null;
  }

  static String? _safeLinkUrl(String raw) {
    final httpUrl = _safeHttpUrl(raw);
    if (httpUrl != null) return httpUrl;
    final clean =
        _unescapeHtml(raw).trim().replaceAll('"', '').replaceAll("'", '');
    if (clean.isEmpty || clean.startsWith('//')) return null;
    final lower = clean.toLowerCase();
    if (lower.startsWith('javascript:') ||
        lower.startsWith('data:') ||
        lower.startsWith('vbscript:')) {
      return null;
    }
    if (parseInternalHepanRoute(clean) != null) {
      return clean.startsWith('/') ? clean : '/$clean';
    }
    return null;
  }

  static String? _safeMediaUrl(String raw) {
    final clean =
        _unescapeHtml(raw).trim().replaceAll('"', '').replaceAll("'", '');
    if (clean.startsWith('/attachment/') ||
        clean.startsWith('/attachment-preview/')) {
      return clean;
    }
    return _safeHttpUrl(clean);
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
