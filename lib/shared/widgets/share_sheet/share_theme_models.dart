import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../utils/time_format.dart';
import '../x_avatar.dart';

/// Eight unified cross-platform share card visual themes (4 App + 4 Web).
enum XShareLayout {
  thread('帖文长图', Icons.article_outlined),
  chat('对话气泡', Icons.forum_outlined),
  quote('金句卡片', Icons.format_quote_rounded),
  poster('精选海报', Icons.auto_awesome_outlined),
  webThread('对话串', Icons.account_tree_outlined),
  webFrame('画框卡片', Icons.crop_portrait_rounded),
  webBook('书摘卡片', Icons.menu_book_outlined),
  webEditorial('刊物特稿', Icons.newspaper_outlined);

  const XShareLayout(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Width preset shared across all 8 themes:
/// - [narrow]: phone App proportion (`380px` logical width)
/// - [wide]: desktop Web proportion (`700px` logical width)
enum XShareWidthMode {
  narrow('窄版', '手机比例', 380.0, 3.0),
  wide('宽版', '桌面比例', 700.0, 2.0);

  const XShareWidthMode(
    this.label,
    this.subtitle,
    this.logicalWidth,
    this.preferredPixelRatio,
  );

  final String label;
  final String subtitle;
  final double logicalWidth;
  final double preferredPixelRatio;
}

/// Single floor entry rendered inside a single-floor or multi-floor collage
/// share card.
@immutable
class XSharePostEntry {
  const XSharePostEntry({
    required this.author,
    this.authorId,
    this.avatarUrl,
    this.isAnonymous = false,
    this.isOp = false,
    required this.sequenceNo,
    this.postedAt,
    required this.rawContent,
    this.replyTo,
    this.supportCount = 0,
    this.sourcePostId,
    this.attachments = const <AttachmentItem>[],
  });

  factory XSharePostEntry.fromPostItem(PostItem post, {ThreadMeta? thread}) {
    final resolvedAuthor = post.author.trim().isNotEmpty
        ? post.author.trim()
        : (post.sequenceNo == 1 ? (thread?.author ?? '') : '');
    final resolvedAuthorId =
        post.authorId ?? (post.sequenceNo == 1 ? thread?.authorId : null);
    final resolvedAvatar =
        post.avatarUrl ?? (post.sequenceNo == 1 ? thread?.avatarUrl : null);
    return XSharePostEntry(
      author: resolvedAuthor,
      authorId: resolvedAuthorId,
      avatarUrl: resolvedAvatar,
      isAnonymous: post.isAnonymous ||
          isAnonymousAuthor(name: resolvedAuthor, authorId: resolvedAuthorId),
      isOp: post.isOp || post.sequenceNo == 1,
      sequenceNo: post.sequenceNo,
      postedAt: post.postedAt ?? (post.sequenceNo == 1 ? thread?.createdAt : null),
      rawContent: post.content,
      replyTo: post.replyTo,
      supportCount: post.supportCount,
      sourcePostId: post.sourcePostId,
      attachments: post.attachments,
    );
  }

  final String author;
  final int? authorId;
  final String? avatarUrl;
  final bool isAnonymous;
  final bool isOp;
  final int sequenceNo;
  final int? postedAt;
  final String rawContent;
  final ReplyToInfo? replyTo;
  final int supportCount;
  final String? sourcePostId;
  final List<AttachmentItem> attachments;

  String get displayAuthor =>
      isAnonymous || author.trim().isEmpty ? '匿名用户' : author.trim();

  String get plainText {
    final parsed = BbCodeParser.parse(rawContent);
    final extracted = parsed.toPlainText().trim();
    return extracted.isNotEmpty ? extracted : rawContent.trim();
  }
}

/// Structured payload for generating a high-DPI rich-media PNG share card
/// (single floor OR multi-floor collage) and exporting Markdown / plain text.
@immutable
class XSharePayload {
  const XSharePayload({
    required this.threadId,
    required this.subject,
    required this.forumName,
    required this.author,
    this.authorId,
    this.avatarUrl,
    this.isAnonymous = false,
    required this.sequenceNo,
    this.postedAt,
    required this.rawContent,
    this.replyTo,
    this.supportCount = 0,
    this.replyCount = 0,
    this.sourcePostId,
    this.attachments = const <AttachmentItem>[],
    this.posts,
    this.activeFilter,
  });

  /// Builds a multi-floor collage payload from selected [PostItem]s.
  factory XSharePayload.multi({
    required ThreadMeta thread,
    required List<PostItem> selectedPosts,
    ThreadFilterState? activeFilter,
  }) {
    final ordered = List<PostItem>.from(selectedPosts)
      ..sort((a, b) => a.sequenceNo.compareTo(b.sequenceNo));
    final first = ordered.first;
    final entries = ordered
        .map((post) => XSharePostEntry.fromPostItem(post, thread: thread))
        .toList(growable: false);
    return XSharePayload(
      threadId: thread.threadId,
      subject: thread.subject,
      forumName: thread.forumName,
      author: first.author.isNotEmpty ? first.author : thread.author,
      authorId: first.authorId ?? thread.authorId,
      avatarUrl: first.avatarUrl ?? thread.avatarUrl,
      isAnonymous: first.isAnonymous,
      sequenceNo: first.sequenceNo,
      postedAt: first.postedAt ?? thread.createdAt,
      rawContent: first.content,
      replyTo: first.replyTo,
      supportCount: first.supportCount,
      replyCount: thread.replyCount,
      sourcePostId: first.sourcePostId,
      attachments: first.attachments,
      posts: entries,
      activeFilter: activeFilter,
    );
  }

  final int threadId;
  final String subject;
  final String forumName;
  final String author;
  final int? authorId;
  final String? avatarUrl;
  final bool isAnonymous;
  final int sequenceNo;
  final int? postedAt;
  final String rawContent;
  final ReplyToInfo? replyTo;
  final int supportCount;
  final int replyCount;
  final String? sourcePostId;
  final List<AttachmentItem> attachments;
  final List<XSharePostEntry>? posts;
  final ThreadFilterState? activeFilter;

  /// Effective list of floor entries rendered in this share card.
  List<XSharePostEntry> get effectivePosts {
    if (posts != null && posts!.isNotEmpty) {
      return posts!;
    }
    return <XSharePostEntry>[
      XSharePostEntry(
        author: author,
        authorId: authorId,
        avatarUrl: avatarUrl,
        isAnonymous: isAnonymous,
        isOp: sequenceNo == 1,
        sequenceNo: sequenceNo,
        postedAt: postedAt,
        rawContent: rawContent,
        replyTo: replyTo,
        supportCount: supportCount,
        sourcePostId: sourcePostId,
        attachments: attachments,
      ),
    ];
  }

  bool get isMultiFloor => effectivePosts.length > 1;

  String get plainText {
    final entries = effectivePosts;
    if (entries.length == 1) return entries.first.plainText;
    return entries
        .map((e) => '#${e.sequenceNo}楼 ${e.displayAuthor}：\n${e.plainText}')
        .join('\n\n---\n\n');
  }

  String archiveUrl(AppConfig config) {
    final base = '${config.normalizedBbsOrigin}/thread/$threadId';
    if (!isMultiFloor && sequenceNo > 1 && (sourcePostId ?? '').isNotEmpty) {
      return '$base#post-$sourcePostId';
    }
    return base;
  }

  String hepanUrl(AppConfig config) => config.hepanThreadUrl(threadId);

  String shareTargetUrl(AppConfig config, {required bool hideMirror}) {
    return hideMirror ? hepanUrl(config) : archiveUrl(config);
  }

  String toMarkdown(AppConfig config, {bool hideMirror = false}) {
    final entries = effectivePosts;
    final buf = StringBuffer()
      ..writeln('# $subject')
      ..writeln();
    for (final entry in entries) {
      final timeStr = formatFullTimestamp(entry.postedAt);
      buf
        ..writeln(
          '> 作者：${entry.displayAuthor} · #${entry.sequenceNo}楼'
          '${forumName.isNotEmpty ? ' · $forumName' : ''}'
          '${timeStr.isNotEmpty ? ' · $timeStr' : ''}',
        )
        ..writeln();
      if (entry.replyTo != null) {
        final parsed = BbCodeParser.parse(entry.rawContent);
        final dupQuote = parsed.hasDuplicateLeadingQuote(
          pid: entry.replyTo!.pid,
          floor: entry.replyTo!.floor,
          author: entry.replyTo!.author,
          snippet: entry.replyTo!.snippet,
        );
        if (!dupQuote) {
          buf
            ..writeln(
              '> 回复 @${entry.replyTo!.author}'
              '${entry.replyTo!.floor != null ? ' (#${entry.replyTo!.floor}楼)' : ''}'
              '${entry.replyTo!.snippet.isNotEmpty ? '：${entry.replyTo!.snippet}' : ''}',
            )
            ..writeln();
        }
      }
      buf
        ..writeln(entry.plainText)
        ..writeln();
    }
    buf.writeln('---');
    if (!hideMirror) {
      buf.writeln('- 归档链接：${archiveUrl(config)}');
    }
    buf.writeln('- 河畔原帖：${hepanUrl(config)}');
    return buf.toString();
  }
}

/// Computes a safe, high-DPI capture `pixelRatio` for `RenderRepaintBoundary`:
/// stays within `[2.0, 3.0]` for normal cards while guaranteeing
/// `logicalHeight * pixelRatio <= 12000` so super-tall multi-floor collages
/// never trigger GPU texture OOM.
double computeShareCardPixelRatio(
  double logicalHeight, {
  double preferredPixelRatio = 3.0,
}) {
  final target = preferredPixelRatio.clamp(2.0, 3.0);
  if (logicalHeight <= 0 || !logicalHeight.isFinite) {
    return target;
  }
  const double maxPhysicalHeight = 12000.0;
  final double maxAllowed = maxPhysicalHeight / logicalHeight;
  if (maxAllowed >= 2.0) {
    return math.min(target, maxAllowed).clamp(2.0, 3.0);
  }
  return maxAllowed.clamp(1.0, 2.0);
}

/// Opaque outer backdrop color matching each theme so exported PNGs never have
/// transparent corners or alpha halo artifacts in dark/light photo viewers.
Color shareOuterBackdropColor(XPalette palette, XShareLayout layout) {
  return switch (layout) {
    XShareLayout.webThread =>
      palette.isDark ? const Color(0xFF0A0B0E) : const Color(0xFFEEF1F5),
    XShareLayout.webFrame =>
      palette.isDark ? const Color(0xFF0D0F14) : const Color(0xFFE8ECF3),
    XShareLayout.webBook =>
      palette.isDark ? const Color(0xFF0E0E0D) : const Color(0xFFEFEBE3),
    XShareLayout.webEditorial =>
      palette.isDark ? const Color(0xFF0E1013) : const Color(0xFFFFFFFF),
    XShareLayout.chat => palette.surfaceElevated,
    XShareLayout.thread ||
    XShareLayout.quote ||
    XShareLayout.poster =>
      palette.surface,
  };
}
