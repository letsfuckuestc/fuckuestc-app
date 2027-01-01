import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../core/network/thread_parity_api.dart';
import '../state/app_state.dart';
import '../utils/time_format.dart';
import 'x_avatar.dart';
import 'x_bbcode_view.dart';
import 'x_brand_icon.dart';
import 'x_toast.dart';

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

/// Computes a safe, high-DPI capture `pixelRatio` for [RenderRepaintBoundary]:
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

/// Opens the rich-media Share Card & Multi-Floor Collage Sheet.
Future<void> showXShareSheet(
  BuildContext context, {
  required XSharePayload payload,
  XShareLayout initialLayout = XShareLayout.thread,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.xPalette.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => _XShareSheetBody(
      payload: payload,
      initialLayout: initialLayout,
    ),
  );
}

class _XShareSheetBody extends ConsumerStatefulWidget {
  const _XShareSheetBody({
    required this.payload,
    required this.initialLayout,
  });

  final XSharePayload payload;
  final XShareLayout initialLayout;

  @override
  ConsumerState<_XShareSheetBody> createState() => _XShareSheetBodyState();
}

class _XShareSheetBodyState extends ConsumerState<_XShareSheetBody> {
  final GlobalKey _cardBoundaryKey = GlobalKey();
  late XShareLayout _layout;
  late XThemeMode _cardTheme;
  XShareWidthMode _widthMode = XShareWidthMode.narrow;
  bool _widthModeInitialized = false;
  bool _hideMirror = false;
  bool _showQr = true;
  bool _busy = false;
  bool _exportingMarkdown = false;
  String? _savedPath;
  bool _savedToGallery = false;

  @override
  void initState() {
    super.initState();
    _layout = widget.initialLayout;
    final configured = ref.read(xThemeModeProvider);
    final brightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    _cardTheme = configured.resolveForBrightness(brightness);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_widthModeInitialized) {
      _widthModeInitialized = true;
      final viewportW = MediaQuery.sizeOf(context).width;
      _widthMode =
          viewportW >= 720 ? XShareWidthMode.wide : XShareWidthMode.narrow;
    }
  }

  void _stepLayout(int delta) {
    const values = XShareLayout.values;
    final idx = values.indexOf(_layout);
    final nextIdx = (idx + delta) % values.length;
    setState(() {
      _layout = values[nextIdx < 0 ? nextIdx + values.length : nextIdx];
    });
  }

  String _buildFileName() {
    final ts = DateTime.now().millisecondsSinceEpoch;
    final suffix = widget.payload.isMultiFloor
        ? 'm${widget.payload.effectivePosts.length}'
        : 'f${widget.payload.sequenceNo}';
    return 'qingshuihepan_t${widget.payload.threadId}_${suffix}_${_layout.name}_${_widthMode.name}_$ts.png';
  }

  Future<Uint8List> _captureCardPng() async {
    final boundary = _cardBoundaryKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) {
      throw StateError('分享图画布尚未渲染完成');
    }
    final size = boundary.size;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.5;
    final targetDpr = math.min(
      _widthMode.preferredPixelRatio,
      dpr.clamp(2.0, 3.0),
    );
    final pixelRatio = computeShareCardPixelRatio(
      size.height,
      preferredPixelRatio: targetDpr,
    );
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('PNG 编码失败');
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  Future<void> _saveToGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _captureCardPng();
      final fileName = _buildFileName();
      final shareService = ref.read(nativeShareServiceProvider);
      final result = await shareService.saveImageToGallery(
        pngBytes: bytes,
        fileName: fileName,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _savedPath = result.savedPath;
        _savedToGallery = result.savedToGallery;
      });
      ref.read(xToastProvider.notifier).show(
            result.savedToGallery
                ? '已保存到相册：${p.basename(result.savedPath)}'
                : '分享图已保存：${p.basename(result.savedPath)}',
            kind: XToastKind.success,
            actionLabel: result.savedPath.isNotEmpty ? '查看' : null,
            onAction: result.savedPath.isNotEmpty
                ? () => shareService.revealSavedFile(result.savedPath)
                : null,
          );
    } catch (err) {
      if (!mounted) return;
      setState(() => _busy = false);
      ref.read(xToastProvider.notifier).show(
            '保存分享图失败：$err',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _systemShareImage() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _captureCardPng();
      final fileName = _buildFileName();
      final config = ref.read(appConfigProvider);
      final shareService = ref.read(nativeShareServiceProvider);
      final ok = await shareService.shareImage(
        pngBytes: bytes,
        fileName: fileName,
        subject: widget.payload.subject,
        text: widget.payload.shareTargetUrl(config, hideMirror: _hideMirror),
      );
      if (!mounted) return;
      setState(() => _busy = false);
      if (!ok) {
        ref.read(xToastProvider.notifier).show(
              '当前平台暂不支持系统分享面板，请改用保存图片或复制图片',
              kind: XToastKind.warning,
            );
      }
    } catch (err) {
      if (!mounted) return;
      setState(() => _busy = false);
      ref.read(xToastProvider.notifier).show(
            '系统分享失败：$err',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _copyImageToClipboard() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await _captureCardPng();
      final fileName = _buildFileName();
      final shareService = ref.read(nativeShareServiceProvider);
      final ok = await shareService.copyImageToClipboard(
        pngBytes: bytes,
        fileName: fileName,
      );
      if (!mounted) return;
      setState(() => _busy = false);
      ref.read(xToastProvider.notifier).show(
            ok ? '高清分享图已复制到剪贴板' : '复制图片失败，请尝试保存 PNG',
            kind: ok ? XToastKind.success : XToastKind.warning,
          );
    } catch (err) {
      if (!mounted) return;
      setState(() => _busy = false);
      ref.read(xToastProvider.notifier).show(
            '复制图片失败：$err',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _exportFullThreadMarkdown() async {
    if (_exportingMarkdown) return;
    setState(() => _exportingMarkdown = true);
    final config = ref.read(appConfigProvider);
    final session = ref.read(authSessionProvider);
    try {
      String markdown;
      if (session.isDemoMode || !session.isAuthenticated) {
        markdown = widget.payload.toMarkdown(config, hideMirror: _hideMirror);
      } else {
        markdown = await ref.read(fuckUestcClientProvider).exportThreadMarkdown(
              widget.payload.threadId,
              filter: widget.payload.activeFilter ?? const ThreadFilterState(),
            );
      }
      await Clipboard.setData(ClipboardData(text: markdown));
      if (!mounted) return;
      setState(() => _exportingMarkdown = false);
      ref.read(xToastProvider.notifier).show(
            '整帖完整 Markdown 已复制到剪贴板（${markdown.length} 字）',
            kind: XToastKind.success,
          );
    } catch (err) {
      if (!mounted) return;
      setState(() => _exportingMarkdown = false);
      // Graceful fallback to local Markdown so user always gets usable output.
      final fallbackMd =
          widget.payload.toMarkdown(config, hideMirror: _hideMirror);
      await Clipboard.setData(ClipboardData(text: fallbackMd));
      ref.read(xToastProvider.notifier).show(
            '服务端导出失败，已复制当前楼层 Markdown',
            kind: XToastKind.warning,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final shareService = ref.watch(nativeShareServiceProvider);
    final payload = widget.payload;
    final accent = ref.watch(xAccentColorProvider);
    final cardThemeData = XTheme.build(_cardTheme, accent: accent);
    final cardPalette = XPalette.of(_cardTheme, accent);
    final titleText = payload.isMultiFloor
        ? '多楼拼图分享（${payload.effectivePosts.length} 楼）'
        : (payload.sequenceNo == 1
            ? '富媒体图片分享'
            : '分享 #${payload.sequenceNo}楼');

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.92,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: palette.divider,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Row(
              children: <Widget>[
                Text(
                  titleText,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: palette.inkPrimary,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),

            // Style & Option Toolbar
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final style in XShareLayout.values) ...<Widget>[
                    ChoiceChip(
                      key: Key('x_share_layout_${style.name}'),
                      avatar: Icon(
                        style.icon,
                        size: 15,
                        color: _layout == style
                            ? palette.accent
                            : palette.inkSecondary,
                      ),
                      label: Text(style.label),
                      selected: _layout == style,
                      visualDensity: VisualDensity.compact,
                      selectedColor: palette.accentSoft,
                      side: BorderSide(
                        color: _layout == style
                            ? palette.accent.withValues(alpha: 0.45)
                            : palette.divider,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12.5,
                        fontWeight: _layout == style
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _layout == style
                            ? palette.accent
                            : palette.inkPrimary,
                      ),
                      onSelected: (_) => setState(() => _layout = style),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  _TogglePill(
                    key: const Key('x_share_width_toggle'),
                    icon: _widthMode == XShareWidthMode.wide
                        ? Icons.crop_landscape_rounded
                        : Icons.crop_portrait_rounded,
                    label: _widthMode == XShareWidthMode.wide
                        ? '宽版 · 桌面'
                        : '窄版 · 手机',
                    active: true,
                    onTap: () {
                      setState(() {
                        _widthMode = _widthMode == XShareWidthMode.wide
                            ? XShareWidthMode.narrow
                            : XShareWidthMode.wide;
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  _TogglePill(
                    key: const Key('x_share_theme_toggle'),
                    icon: _cardTheme == XThemeMode.light
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                    label: switch (_cardTheme) {
                      XThemeMode.system || XThemeMode.light => '浅色卡片',
                      XThemeMode.dim => '暗蓝卡片',
                      XThemeMode.lightsOut => '纯黑卡片',
                    },
                    active: true,
                    onTap: () {
                      setState(() {
                        _cardTheme = switch (_cardTheme) {
                          XThemeMode.system || XThemeMode.light => XThemeMode.dim,
                          XThemeMode.dim => XThemeMode.lightsOut,
                          XThemeMode.lightsOut => XThemeMode.light,
                        };
                      });
                    },
                  ),
                  const SizedBox(width: 6),
                  _TogglePill(
                    key: const Key('x_share_hide_mirror_toggle'),
                    icon: _hideMirror
                        ? Icons.visibility_off_outlined
                        : Icons.public_rounded,
                    label: '隐藏镜像域名',
                    active: _hideMirror,
                    onTap: () => setState(() => _hideMirror = !_hideMirror),
                  ),
                  const SizedBox(width: 6),
                  _TogglePill(
                    key: const Key('x_share_qr_toggle'),
                    icon: Icons.qr_code_2_rounded,
                    label: '二维码',
                    active: _showQr,
                    onTap: () => setState(() => _showQr = !_showQr),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),

            // Live High-DPI Rich-Media Preview with floating left/right style arrows
            Flexible(
              child: Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Theme(
                          data: cardThemeData,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final logicalW = _widthMode.logicalWidth;
                              final preview = SizedBox(
                                width: logicalW,
                                child: RepaintBoundary(
                                  key: _cardBoundaryKey,
                                  child: ColoredBox(
                                    color: _outerBackdropColor(
                                      cardPalette,
                                      _layout,
                                    ),
                                    child: _XShareCardCanvas(
                                      payload: payload,
                                      layout: _layout,
                                      widthMode: _widthMode,
                                      config: config,
                                      hideMirror: _hideMirror,
                                      showQr: _showQr,
                                    ),
                                  ),
                                ),
                              );
                              return Center(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: constraints.maxWidth,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.topCenter,
                                    child: preview,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        if (_savedPath != null) ...<Widget>[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: palette.statusConnected
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: SelectionArea(
                                    child: Text(
                                      '${_savedToGallery ? '已存相册' : '已保存 PNG'}：$_savedPath',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.statusConnected,
                                      ),
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      shareService.revealSavedFile(_savedPath!),
                                  child: const Text('定位文件'),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: 6,
                    child: _PreviewStyleArrowButton(
                      key: const Key('x_share_style_prev_btn'),
                      icon: Icons.chevron_left_rounded,
                      tooltip: '上一种样式',
                      onTap: () => _stepLayout(-1),
                    ),
                  ),
                  Positioned(
                    right: 6,
                    child: _PreviewStyleArrowButton(
                      key: const Key('x_share_style_next_btn'),
                      icon: Icons.chevron_right_rounded,
                      tooltip: '下一种样式',
                      onTap: () => _stepLayout(1),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            // Primary Native Image Export Row (Save / System Share / Copy Image)
            Row(
              children: <Widget>[
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 44,
                    child: FilledButton.icon(
                      key: const Key('x_share_save_png_btn'),
                      onPressed: _busy ? null : _saveToGallery,
                      icon: _busy
                          ? SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onAccent,
                              ),
                            )
                          : const Icon(Icons.save_alt_rounded, size: 18),
                      label: Text(_busy ? '渲染中…' : '保存图片'),
                    ),
                  ),
                ),
                if (shareService.supportsSystemShareSheet) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton.icon(
                        key: const Key('x_share_system_btn'),
                        onPressed: _busy ? null : _systemShareImage,
                        icon: const Icon(Icons.ios_share_rounded, size: 17),
                        label: const Text('分享'),
                      ),
                    ),
                  ),
                ],
                if (shareService.supportsImageClipboard) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton.icon(
                        key: const Key('x_share_copy_img_btn'),
                        onPressed: _busy ? null : _copyImageToClipboard,
                        icon: const Icon(Icons.copy_all_rounded, size: 17),
                        label: const Text('复制图'),
                      ),
                    ),
                  ),
                ],
              ],
            ),

            const SizedBox(height: 10),

            // Secondary Text / Markdown / Link Export Actions
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  ActionChip(
                    avatar: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('复制正文'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: payload.plainText),
                      );
                      if (context.mounted) {
                        ref.read(xToastProvider.notifier).show(
                              '已复制正文内容',
                              kind: XToastKind.success,
                            );
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    key: const Key('x_share_export_md_btn'),
                    avatar: _exportingMarkdown
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.description_outlined, size: 15),
                    label: const Text('整帖 Markdown'),
                    onPressed:
                        _exportingMarkdown ? null : _exportFullThreadMarkdown,
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.code_rounded, size: 15),
                    label: const Text('本卡 Markdown'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(
                          text: payload.toMarkdown(
                            config,
                            hideMirror: _hideMirror,
                          ),
                        ),
                      );
                      if (context.mounted) {
                        ref.read(xToastProvider.notifier).show(
                              '已复制 Markdown',
                              kind: XToastKind.success,
                            );
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.link_rounded, size: 15),
                    label: const Text('复制链接'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(
                          text: payload.shareTargetUrl(
                            config,
                            hideMirror: _hideMirror,
                          ),
                        ),
                      );
                      if (context.mounted) {
                        ref.read(xToastProvider.notifier).show(
                              '已复制分享链接',
                              kind: XToastKind.success,
                            );
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                  ActionChip(
                    avatar: const Icon(Icons.open_in_new_rounded, size: 15),
                    label: const Text('原站打开'),
                    onPressed: () async {
                      final uri = Uri.tryParse(payload.hepanUrl(config));
                      if (uri != null) {
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PreviewStyleArrowButton extends StatelessWidget {
  const _PreviewStyleArrowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: palette.surface.withValues(alpha: 0.88),
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.22),
        shape: CircleBorder(
          side: BorderSide(color: palette.divider),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              icon,
              size: 22,
              color: palette.inkPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _TogglePill extends StatelessWidget {
  const _TogglePill({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? palette.accentSoft : palette.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active
                ? palette.accent.withValues(alpha: 0.35)
                : palette.divider,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: 14,
              color: active ? palette.accent : palette.inkSecondary,
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: active ? palette.accent : palette.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opaque outer backdrop color matching each theme so exported PNGs never have
/// transparent corners or alpha halo artifacts in dark/light photo viewers.
Color _outerBackdropColor(XPalette palette, XShareLayout layout) {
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

/// Native Flutter rich-media share card renderer supporting 8 unified themes
/// (4 App + 4 Web) in both narrow (mobile) and wide (desktop) proportions,
/// full BBCode + cached images + avatars + optional scannable QR code.
class _XShareCardCanvas extends StatelessWidget {
  const _XShareCardCanvas({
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
                    painter: _QrCodePainter(QrMatrix.encode(targetUrl)),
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

/// Pure-Dart ISO/IEC 18004 Byte-Mode QR Code Matrix encoder (Versions 1..10,
/// Error Correction Level M), ported from `bbs_archive_pkg/wave_assets/js_share.py`
/// so share cards render genuinely scannable QR codes with zero extra packages.
@immutable
class QrMatrix {
  const QrMatrix({
    required this.size,
    required this.version,
    required this.modules,
  });

  final int size;
  final int version;
  final List<List<bool>> modules;

  static final List<int> _gfExp = _initGfExp();
  static final List<int> _gfLog = _initGfLog(_gfExp);

  static List<int> _initGfExp() {
    final exp = List<int>.filled(512, 0);
    var x = 1;
    for (var i = 0; i < 255; i++) {
      exp[i] = x;
      x <<= 1;
      if ((x & 0x100) != 0) x ^= 0x11d;
    }
    for (var j = 255; j < 512; j++) {
      exp[j] = exp[j - 255];
    }
    return exp;
  }

  static List<int> _initGfLog(List<int> exp) {
    final log = List<int>.filled(256, 0);
    for (var i = 0; i < 255; i++) {
      log[exp[i]] = i;
    }
    return log;
  }

  static int _gfMul(int a, int b) =>
      (a == 0 || b == 0) ? 0 : _gfExp[_gfLog[a] + _gfLog[b]];

  static List<int> _rsCompute(List<int> data, int ecCount) {
    var gen = <int>[1];
    for (var i = 0; i < ecCount; i++) {
      final next = List<int>.filled(gen.length + 1, 0);
      final factor = _gfExp[i];
      for (var j = 0; j < gen.length; j++) {
        next[j] ^= gen[j];
        next[j + 1] ^= _gfMul(gen[j], factor);
      }
      gen = next;
    }
    final rem = List<int>.filled(ecCount, 0);
    for (final d in data) {
      final factor = d ^ rem[0];
      for (var j = 0; j < ecCount - 1; j++) {
        rem[j] = rem[j + 1] ^ _gfMul(gen[j + 1], factor);
      }
      rem[ecCount - 1] = _gfMul(gen[ecCount], factor);
    }
    return rem;
  }

  static const List<List<Object>> _mSpecs = <List<Object>>[
    <Object>[1, 16, 10, 1, 16, 0, 0, <int>[]],
    <Object>[2, 28, 16, 1, 28, 0, 0, <int>[6, 18]],
    <Object>[3, 44, 26, 1, 44, 0, 0, <int>[6, 22]],
    <Object>[4, 64, 18, 2, 32, 0, 0, <int>[6, 26]],
    <Object>[5, 86, 24, 2, 43, 0, 0, <int>[6, 30]],
    <Object>[6, 108, 16, 4, 27, 0, 0, <int>[6, 34]],
    <Object>[7, 124, 18, 4, 31, 0, 0, <int>[6, 22, 38]],
    <Object>[8, 154, 22, 2, 38, 2, 39, <int>[6, 24, 42]],
    <Object>[9, 182, 22, 3, 36, 2, 37, <int>[6, 26, 46]],
    <Object>[10, 216, 26, 4, 43, 1, 44, <int>[6, 28, 50]],
  ];

  static int _bchFormat(int maskId) {
    final data = maskId & 7; // EC Level M = 0b00
    var rem = data << 10;
    for (var i = 4; i >= 0; i--) {
      if ((rem & (1 << (i + 10))) != 0) rem ^= 0x537 << i;
    }
    return ((data << 10) | rem) ^ 0x5412;
  }

  static int _bchVersion(int version) {
    var rem = version << 12;
    for (var i = 5; i >= 0; i--) {
      if ((rem & (1 << (i + 12))) != 0) rem ^= 0x1f25 << i;
    }
    return (version << 12) | rem;
  }

  static bool _maskBit(int maskId, int r, int c) {
    return switch (maskId) {
      0 => ((r + c) & 1) == 0,
      1 => (r & 1) == 0,
      2 => c % 3 == 0,
      3 => (r + c) % 3 == 0,
      4 => (((r ~/ 2) + (c ~/ 3)) & 1) == 0,
      5 => (((r * c) & 1) + ((r * c) % 3)) == 0,
      6 => ((((r * c) & 1) + ((r * c) % 3)) & 1) == 0,
      _ => ((((r + c) & 1) + ((r * c) % 3)) & 1) == 0,
    };
  }

  static int _penalty(List<List<bool>> mat, int size) {
    var pen = 0;
    var dark = 0;
    for (var r = 0; r < size; r++) {
      var run = 1;
      for (var c = 0; c < size; c++) {
        if (mat[r][c]) dark++;
        if (c > 0) {
          if (mat[r][c] == mat[r][c - 1]) {
            run++;
          } else {
            if (run >= 5) pen += 3 + (run - 5);
            run = 1;
          }
        }
      }
      if (run >= 5) pen += 3 + (run - 5);
    }
    for (var c = 0; c < size; c++) {
      var run = 1;
      for (var r = 1; r < size; r++) {
        if (mat[r][c] == mat[r - 1][c]) {
          run++;
        } else {
          if (run >= 5) pen += 3 + (run - 5);
          run = 1;
        }
      }
      if (run >= 5) pen += 3 + (run - 5);
    }
    for (var r = 0; r < size - 1; r++) {
      for (var c = 0; c < size - 1; c++) {
        final v = mat[r][c];
        if (v == mat[r][c + 1] && v == mat[r + 1][c] && v == mat[r + 1][c + 1]) {
          pen += 3;
        }
      }
    }
    final ratio = ((dark * 100) / (size * size) - 50).abs();
    pen += (ratio ~/ 5) * 10;
    return pen;
  }

  static QrMatrix encode(String text) {
    var bytes = utf8.encode(text);
    List<Object>? spec;
    for (final cand in _mSpecs) {
      final ver = cand[0] as int;
      final totalData = cand[1] as int;
      final countBits = ver >= 10 ? 16 : 8;
      final capBytes = (totalData * 8 - 4 - countBits) ~/ 8;
      if (bytes.length <= capBytes) {
        spec = cand;
        break;
      }
    }
    if (spec == null) {
      spec = _mSpecs.last;
      bytes = bytes.sublist(0, math.min(bytes.length, 213));
    }

    final version = spec[0] as int;
    final totalDataCw = spec[1] as int;
    final ecPerBlock = spec[2] as int;
    final g1Blocks = spec[3] as int;
    final g1Data = spec[4] as int;
    final g2Blocks = spec[5] as int;
    final g2Data = spec[6] as int;
    final alignCenters = spec[7] as List<int>;

    final bits = <int>[];
    void pushBits(int val, int len) {
      for (var i = len - 1; i >= 0; i--) {
        bits.add((val >> i) & 1);
      }
    }

    pushBits(0x4, 4);
    pushBits(bytes.length, version >= 10 ? 16 : 8);
    for (final b in bytes) {
      pushBits(b, 8);
    }
    final maxBits = totalDataCw * 8;
    final termLen = math.min(4, maxBits - bits.length);
    for (var t = 0; t < termLen; t++) {
      bits.add(0);
    }
    while (bits.length % 8 != 0) {
      bits.add(0);
    }
    final dataCw = <int>[];
    for (var idx = 0; idx < bits.length; idx += 8) {
      var bval = 0;
      for (var k = 0; k < 8; k++) {
        bval = (bval << 1) | bits[idx + k];
      }
      dataCw.add(bval);
    }
    var padIdx = 0;
    while (dataCw.length < totalDataCw) {
      dataCw.add(padIdx.isEven ? 0xec : 0x11);
      padIdx++;
    }

    final dataBlocks = <List<int>>[];
    final ecBlocks = <List<int>>[];
    var offset = 0;
    for (var i = 0; i < g1Blocks; i++) {
      final blk = dataCw.sublist(offset, offset + g1Data);
      offset += g1Data;
      dataBlocks.add(blk);
      ecBlocks.add(_rsCompute(blk, ecPerBlock));
    }
    for (var i = 0; i < g2Blocks; i++) {
      final blk = dataCw.sublist(offset, offset + g2Data);
      offset += g2Data;
      dataBlocks.add(blk);
      ecBlocks.add(_rsCompute(blk, ecPerBlock));
    }

    final finalCw = <int>[];
    final maxBlockData = math.max(g1Data, g2Data);
    for (var dIdx = 0; dIdx < maxBlockData; dIdx++) {
      for (final db in dataBlocks) {
        if (dIdx < db.length) finalCw.add(db[dIdx]);
      }
    }
    for (var eIdx = 0; eIdx < ecPerBlock; eIdx++) {
      for (final eb in ecBlocks) {
        finalCw.add(eb[eIdx]);
      }
    }

    final finalBits = <int>[];
    for (final cw in finalCw) {
      for (var bit = 7; bit >= 0; bit--) {
        finalBits.add((cw >> bit) & 1);
      }
    }

    final size = 17 + version * 4;
    final base = List<List<bool>>.generate(
      size,
      (_) => List<bool>.filled(size, false),
    );
    final isFunc = List<List<bool>>.generate(
      size,
      (_) => List<bool>.filled(size, false),
    );

    void setFunc(int row, int col, bool val) {
      if (row < 0 || row >= size || col < 0 || col >= size) return;
      base[row][col] = val;
      isFunc[row][col] = true;
    }

    void drawFinder(int top, int left) {
      for (var dr = -1; dr <= 7; dr++) {
        for (var dc = -1; dc <= 7; dc++) {
          final rr = top + dr;
          final cc = left + dc;
          if (rr < 0 || rr >= size || cc < 0 || cc >= size) continue;
          final dark = (dr >= 0 && dr <= 6 && (dc == 0 || dc == 6)) ||
              (dc >= 0 && dc <= 6 && (dr == 0 || dr == 6)) ||
              (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4);
          setFunc(rr, cc, dark);
        }
      }
    }

    drawFinder(0, 0);
    drawFinder(0, size - 7);
    drawFinder(size - 7, 0);

    for (final ar in alignCenters) {
      for (final ac in alignCenters) {
        if ((ar <= 8 && ac <= 8) ||
            (ar <= 8 && ac >= size - 9) ||
            (ar >= size - 9 && ac <= 8)) {
          continue;
        }
        for (var dr = -2; dr <= 2; dr++) {
          for (var dc = -2; dc <= 2; dc++) {
            setFunc(ar + dr, ac + dc, math.max(dr.abs(), dc.abs()) != 1);
          }
        }
      }
    }

    for (var ti = 8; ti < size - 8; ti++) {
      if (!isFunc[6][ti]) setFunc(6, ti, ti.isEven);
      if (!isFunc[ti][6]) setFunc(ti, 6, ti.isEven);
    }

    for (var fi = 0; fi <= 8; fi++) {
      if (!isFunc[8][fi]) setFunc(8, fi, false);
      if (!isFunc[fi][8]) setFunc(fi, 8, false);
    }
    for (var fj = 0; fj < 8; fj++) {
      setFunc(8, size - 1 - fj, false);
      setFunc(size - 1 - fj, 8, false);
    }
    setFunc(4 * version + 9, 8, true);

    if (version >= 7) {
      final vbits = _bchVersion(version);
      for (var vi = 0; vi < 18; vi++) {
        final vbit = ((vbits >> vi) & 1) == 1;
        final vr = vi ~/ 3;
        final vc = size - 11 + (vi % 3);
        setFunc(vr, vc, vbit);
        setFunc(vc, vr, vbit);
      }
    }

    var bitPos = 0;
    var upward = true;
    for (var col = size - 1; col >= 1; col -= 2) {
      if (col == 6) col = 5;
      for (var step = 0; step < size; step++) {
        final row = upward ? (size - 1 - step) : step;
        for (var dx = 0; dx < 2; dx++) {
          final cc = col - dx;
          if (!isFunc[row][cc]) {
            base[row][cc] = bitPos < finalBits.length && finalBits[bitPos] == 1;
            bitPos++;
          }
        }
      }
      upward = !upward;
    }

    void applyFormat(List<List<bool>> mat, int maskId) {
      final fbits = _bchFormat(maskId);
      for (var i = 0; i < 6; i++) {
        final bTop = ((fbits >> (14 - i)) & 1) == 1;
        mat[8][i] = bTop;
        mat[size - 1 - i][8] = bTop;
      }
      mat[8][7] = ((fbits >> 8) & 1) == 1;
      mat[size - 7][8] = ((fbits >> 8) & 1) == 1;
      mat[8][8] = ((fbits >> 7) & 1) == 1;
      mat[8][size - 8] = ((fbits >> 7) & 1) == 1;
      mat[7][8] = ((fbits >> 6) & 1) == 1;
      mat[8][size - 7] = ((fbits >> 6) & 1) == 1;
      for (var j = 5; j >= 0; j--) {
        final bLow = ((fbits >> j) & 1) == 1;
        mat[j][8] = bLow;
        mat[8][size - 1 - j] = bLow;
      }
      mat[4 * version + 9][8] = true;
    }

    List<List<bool>>? bestMat;
    var bestPen = 1 << 30;
    for (var mask = 0; mask < 8; mask++) {
      final cand = List<List<bool>>.generate(size, (r) {
        return List<bool>.generate(size, (c) {
          final v = base[r][c];
          return (!isFunc[r][c] && _maskBit(mask, r, c)) ? !v : v;
        });
      });
      applyFormat(cand, mask);
      final pen = _penalty(cand, size);
      if (pen < bestPen) {
        bestPen = pen;
        bestMat = cand;
      }
    }

    return QrMatrix(
      size: size,
      version: version,
      modules: bestMat!,
    );
  }
}

class _QrCodePainter extends CustomPainter {
  const _QrCodePainter(this.matrix);

  final QrMatrix matrix;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF0F1419)
      ..style = PaintingStyle.fill;
    final cell = size.width / matrix.size;
    for (var r = 0; r < matrix.size; r++) {
      for (var c = 0; c < matrix.size; c++) {
        if (matrix.modules[r][c]) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell + 0.25, cell + 0.25),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrCodePainter oldDelegate) =>
      oldDelegate.matrix != matrix;
}
