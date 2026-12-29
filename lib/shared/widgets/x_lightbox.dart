import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import 'x_avatar.dart';
import 'x_toast.dart';

/// Unified media descriptor shared between [XMediaGrid], [XBbCodeView], and
/// [XLightbox].
@immutable
class XMediaItem {
  const XMediaItem({
    required this.heroTag,
    required this.previewUrl,
    required this.originalUrl,
    this.caption,
    this.aspectMode = 'landscape',
    this.width,
    this.height,
  });

  final String heroTag;
  final String previewUrl;
  final String originalUrl;
  final String? caption;
  final String aspectMode;
  final int? width;
  final int? height;

  factory XMediaItem.fromFeedImage(
    FeedImageItem img, {
    required String scopeTag,
  }) {
    return XMediaItem(
      heroTag: '$scopeTag:att:${img.attachmentId}',
      previewUrl: img.previewUrl,
      originalUrl: img.originalUrl,
      aspectMode: img.aspectMode,
      width: img.width,
      height: img.height,
    );
  }

  factory XMediaItem.fromAttachment(
    AttachmentItem att, {
    required String scopeTag,
  }) {
    return XMediaItem(
      heroTag: '$scopeTag:att:${att.attachmentId}',
      previewUrl: att.previewUrl ?? '/attachment-preview/${att.attachmentId}',
      originalUrl: att.originalUrl ?? '/attachment/${att.attachmentId}',
      caption: att.filename.isNotEmpty ? att.filename : null,
      width: att.width,
      height: att.height,
    );
  }
}

/// Full-screen X Lightbox implementing Emil Kowalski `/gestures`:
/// - **Track phase**: 1:1 finger-tracking vertical drag via `ValueNotifier`
///   (zero easing, zero `setState` per move, backdrop opacity linearly derived
///   from drag distance as single source of truth).
/// - **Release phase**: velocity-driven [SpringSimulation] (`kReleaseSpring` or
///   `kCriticalSpring` under `kReducedMotionGate`), dismissing when dragged
///   >= 40% OR flung fast (`>= 700 px/s`), interruptible mid-flight!
/// - Keyboard `Esc` dismisses instantly with 0ms animation (`/animate` rule).
class XLightbox extends ConsumerStatefulWidget {
  const XLightbox({
    super.key,
    required this.items,
    this.initialIndex = 0,
  });

  final List<XMediaItem> items;
  final int initialIndex;

  static Future<void> show(
    BuildContext context, {
    required List<XMediaItem> items,
    int initialIndex = 0,
  }) {
    if (items.isEmpty) return Future<void>.value();
    final reduced = kReducedMotionGate(context);
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: reduced ? Duration.zero : kStandardDuration,
        reverseTransitionDuration: reduced ? Duration.zero : kFastDuration,
        pageBuilder: (ctx, animation, secondaryAnimation) {
          return FadeTransition(
            opacity: CurvedAnimation(parent: animation, curve: kEaseOut),
            child: XLightbox(
              items: items,
              initialIndex: initialIndex.clamp(0, items.length - 1),
            ),
          );
        },
      ),
    );
  }

  @override
  ConsumerState<XLightbox> createState() => _XLightboxState();
}

class _XLightboxState extends ConsumerState<XLightbox>
    with SingleTickerProviderStateMixin {
  late final PageController _pageController;
  late final AnimationController _springController;
  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0.0);
  final FocusNode _focusNode = FocusNode();

  late int _currentIndex;
  bool _isDismissing = false;
  bool _showChrome = true;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    _springController = AnimationController.unbounded(vsync: this)
      ..addListener(_syncSpringToOffset);
  }

  @override
  void dispose() {
    _springController
      ..removeListener(_syncSpringToOffset)
      ..dispose();
    _dragOffsetY.dispose();
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _syncSpringToOffset() {
    _dragOffsetY.value = _springController.value;
  }

  double _dismissExtent(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return (h * 0.45).clamp(180.0, 420.0);
  }

  void _onVerticalDragStart(DragStartDetails details) {
    // Mid-flight interruption: catch the spring immediately and resume 1:1 tracking.
    if (_springController.isAnimating) {
      _springController.stop();
    }
    _isDismissing = false;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    // 1:1 direct finger tracking without setState rebuilds.
    _dragOffsetY.value += details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final currentY = _dragOffsetY.value;
    final velocityY = details.velocity.pixelsPerSecond.dy;
    final extent = _dismissExtent(context);
    final progress = (currentY.abs() / extent).clamp(0.0, 1.0);
    final reduced = kReducedMotionGate(context);

    final shouldDismiss = shouldDismissGesture(
      progress: progress,
      velocityPxPerSec: velocityY.abs(),
    );

    if (shouldDismiss) {
      _isDismissing = true;
      if (reduced) {
        Navigator.of(context).pop();
        return;
      }
      final direction =
          currentY == 0 ? (velocityY >= 0 ? 1.0 : -1.0) : currentY.sign;
      final target = direction * MediaQuery.sizeOf(context).height * 0.65;
      final sim = SpringSimulation(
        kCriticalSpring,
        currentY,
        target,
        velocityY,
      );
      _springController.animateWith(sim).whenComplete(() {
        if (mounted && _isDismissing) {
          Navigator.of(context).pop();
        }
      });
    } else {
      final spring = reduced ? kCriticalSpring : kReleaseSpring;
      final sim = SpringSimulation(spring, currentY, 0.0, velocityY);
      _springController.animateWith(sim);
    }
  }

  void _dismissViaButton() {
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _copyOriginalLink(XMediaItem item) async {
    final resolved = ref.read(appConfigProvider).resolveBbsUrl(item.originalUrl);
    await Clipboard.setData(ClipboardData(text: resolved));
    if (mounted) {
      ref.read(xToastProvider.notifier).show(
            '已复制原图链接',
            kind: XToastKind.success,
          );
    }
  }

  Future<void> _openOriginalExternal(XMediaItem item) async {
    final resolved = ref.read(appConfigProvider).resolveBbsUrl(item.originalUrl);
    final uri = Uri.tryParse(resolved);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = kReducedMotionGate(context);
    final extent = _dismissExtent(context);
    final activeItem = widget.items[_currentIndex];

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        // Keyboard Esc = 0ms instant dismissal per /animate frequency gate.
        const SingleActivator(LogicalKeyboardKey.escape): _dismissViaButton,
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          if (_currentIndex > 0) {
            _pageController.jumpToPage(_currentIndex - 1);
          }
        },
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          if (_currentIndex < widget.items.length - 1) {
            _pageController.jumpToPage(_currentIndex + 1);
          }
        },
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: ValueListenableBuilder<double>(
            valueListenable: _dragOffsetY,
            builder: (context, offsetY, _) {
              final progress = (offsetY.abs() / extent).clamp(0.0, 1.0);
              final backdropOpacity = (1.0 - progress * 0.85).clamp(0.0, 1.0);
              final dragScale =
                  reduced ? 1.0 : (1.0 - progress * 0.10).clamp(0.88, 1.0);

              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  // Single-source-of-truth backdrop derived directly from offsetY.
                  GestureDetector(
                    onTap: () => setState(() => _showChrome = !_showChrome),
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: backdropOpacity * 0.94),
                    ),
                  ),

                  // 1:1 finger-tracked media pager.
                  GestureDetector(
                    onVerticalDragStart: _onVerticalDragStart,
                    onVerticalDragUpdate: _onVerticalDragUpdate,
                    onVerticalDragEnd: _onVerticalDragEnd,
                    child: Transform.translate(
                      offset: Offset(0, offsetY),
                      child: Transform.scale(
                        scale: dragScale,
                        child: PageView.builder(
                          controller: _pageController,
                          itemCount: widget.items.length,
                          onPageChanged: (idx) {
                            setState(() => _currentIndex = idx);
                          },
                          itemBuilder: (context, index) {
                            final item = widget.items[index];
                            return Center(
                              child: InteractiveViewer(
                                minScale: 1.0,
                                maxScale: 4.0,
                                child: Hero(
                                  tag: item.heroTag,
                                  child: XNetworkImage(
                                    url: item.originalUrl.isNotEmpty
                                        ? item.originalUrl
                                        : item.previewUrl,
                                    fit: BoxFit.contain,
                                    errorWidget: Container(
                                      padding: const EdgeInsets.all(24),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF16181C),
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: const Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          Icon(
                                            Icons.broken_image_outlined,
                                            color: Colors.white70,
                                            size: 40,
                                          ),
                                          SizedBox(height: 8),
                                          Text(
                                            '图片暂无法加载',
                                            style: TextStyle(
                                              color: Colors.white70,
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                  // Top & bottom translucent chrome (fades out cleanly during drag).
                  if (_showChrome)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Opacity(
                        opacity: (1.0 - progress * 2.0).clamp(0.0, 1.0),
                        child: SafeArea(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: <Widget>[
                                _LightboxCircleButton(
                                  icon: Icons.close_rounded,
                                  tooltip: '关闭 (Esc)',
                                  onTap: _dismissViaButton,
                                ),
                                const Spacer(),
                                if (widget.items.length > 1)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.black54,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      '${_currentIndex + 1} / ${widget.items.length}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                  ),
                                const Spacer(),
                                _LightboxCircleButton(
                                  icon: Icons.link_rounded,
                                  tooltip: '复制原图链接',
                                  onTap: () => _copyOriginalLink(activeItem),
                                ),
                                const SizedBox(width: 8),
                                _LightboxCircleButton(
                                  icon: Icons.open_in_new_rounded,
                                  tooltip: '查看原图',
                                  onTap: () => _openOriginalExternal(activeItem),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  if (_showChrome &&
                      activeItem.caption != null &&
                      activeItem.caption!.trim().isNotEmpty)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 24,
                      child: Opacity(
                        opacity: (1.0 - progress * 2.0).clamp(0.0, 1.0),
                        child: SafeArea(
                          top: false,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                activeItem.caption!,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _LightboxCircleButton extends StatelessWidget {
  const _LightboxCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black54,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}
