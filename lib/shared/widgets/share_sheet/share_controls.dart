import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/core.dart';
import '../../../core/network/thread_parity_api.dart';
import '../../state/app_state.dart';
import '../x_toast.dart';
import 'share_export_helper.dart';
import 'share_poster_widget.dart';
import 'share_theme_models.dart';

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


  String _buildFileName() => buildShareCardFileName(
        payload: widget.payload,
        layout: _layout,
        widthMode: _widthMode,
      );

  Future<Uint8List> _captureCardPng() => captureShareCardPng(
        boundaryKey: _cardBoundaryKey,
        widthMode: _widthMode,
        devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.5,
      );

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
                  ShareTogglePill(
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
                  ShareTogglePill(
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
                  ShareTogglePill(
                    key: const Key('x_share_hide_mirror_toggle'),
                    icon: _hideMirror
                        ? Icons.visibility_off_outlined
                        : Icons.public_rounded,
                    label: '隐藏镜像域名',
                    active: _hideMirror,
                    onTap: () => setState(() => _hideMirror = !_hideMirror),
                  ),
                  const SizedBox(width: 6),
                  ShareTogglePill(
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
                                    color: shareOuterBackdropColor(
                                      cardPalette,
                                      _layout,
                                    ),
                                    child: XShareCardCanvas(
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
                    child: SharePreviewArrowButton(
                      key: const Key('x_share_style_prev_btn'),
                      icon: Icons.chevron_left_rounded,
                      tooltip: '上一种样式',
                      onTap: () => _stepLayout(-1),
                    ),
                  ),
                  Positioned(
                    right: 6,
                    child: SharePreviewArrowButton(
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
