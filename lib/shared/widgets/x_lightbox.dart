import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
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

class _LightboxScrollBehavior extends MaterialScrollBehavior {
  const _LightboxScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

/// Full-screen X Lightbox implementing Emil Kowalski `/gestures`:
/// - **Zoom guard**: tracks each page's [TransformationController] and ONLY
///   enables vertical drag-to-dismiss and horizontal page swiping when
///   `scale <= 1.05`, preventing accidental dismissal while panning zoomed art.
/// - **Double-tap focal zoom**: toggles `1.0x <-> 2.5x` anchored on the tap
///   point (`200ms kEaseOut`, instant under `kReducedMotionGate`).
/// - **Zero-flicker Hero expand**: uses cached `previewUrl` as placeholder
///   while full-resolution `originalUrl` streams in.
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
    // Drop any lingering text focus before pushing the lightbox so popping back
    // to ThreadScreen NEVER resurrects an unwanted Android soft keyboard.
    FocusManager.instance.primaryFocus?.unfocus();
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
    with TickerProviderStateMixin {
  static const double _kZoomGuardThreshold = 1.05;
  static const double _kDoubleTapZoomScale = 2.5;

  late final PageController _pageController;
  late final AnimationController _springController;
  late final AnimationController _zoomAnimController;
  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0.0);
  final FocusNode _focusNode = FocusNode();

  final Map<int, TransformationController> _transformControllers =
      <int, TransformationController>{};
  Animation<Matrix4>? _zoomMatrixAnim;
  int? _zoomAnimatingPage;
  Offset _doubleTapLocalPosition = Offset.zero;

  late int _currentIndex;
  bool _isDismissing = false;
  bool _showChrome = true;
  bool _isZoomed = false;

  bool get _isTouchPlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(
      initialPage: widget.initialIndex,
      keepPage: false,
    );
    _springController = AnimationController.unbounded(vsync: this)
      ..addListener(_syncSpringToOffset);
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    )..addListener(_syncZoomAnimation);
  }

  @override
  void dispose() {
    _springController
      ..removeListener(_syncSpringToOffset)
      ..dispose();
    _zoomAnimController
      ..removeListener(_syncZoomAnimation)
      ..dispose();
    for (final ctrl in _transformControllers.values) {
      ctrl.dispose();
    }
    _transformControllers.clear();
    _dragOffsetY.dispose();
    _pageController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  TransformationController _controllerForPage(int index) {
    return _transformControllers.putIfAbsent(index, () {
      final ctrl = TransformationController();
      ctrl.addListener(() {
        if (!mounted || index != _currentIndex) return;
        final zoomed = ctrl.value.getMaxScaleOnAxis() > _kZoomGuardThreshold;
        if (zoomed != _isZoomed) {
          setState(() => _isZoomed = zoomed);
        }
      });
      return ctrl;
    });
  }

  void _syncSpringToOffset() {
    _dragOffsetY.value = _springController.value;
  }

  void _syncZoomAnimation() {
    final anim = _zoomMatrixAnim;
    final page = _zoomAnimatingPage;
    if (anim == null || page == null) return;
    _controllerForPage(page).value = anim.value;
  }

  void _handleDoubleTap(int index) {
    final ctrl = _controllerForPage(index);
    final currentScale = ctrl.value.getMaxScaleOnAxis();
    final Matrix4 target;
    if (currentScale > _kZoomGuardThreshold) {
      target = Matrix4.identity();
    } else {
      final pos = _doubleTapLocalPosition;
      target = Matrix4.identity()
        ..translate(
          -pos.dx * (_kDoubleTapZoomScale - 1.0),
          -pos.dy * (_kDoubleTapZoomScale - 1.0),
        )
        ..scale(_kDoubleTapZoomScale);
    }

    if (_isTouchPlatform) {
      unawaited(HapticFeedback.selectionClick());
    }

    final reduced = kReducedMotionGate(context);
    if (reduced) {
      _zoomAnimController.stop();
      ctrl.value = target;
      return;
    }

    _zoomAnimatingPage = index;
    _zoomMatrixAnim = Matrix4Tween(
      begin: ctrl.value.clone(),
      end: target,
    ).animate(
      CurvedAnimation(parent: _zoomAnimController, curve: kEaseOut),
    );
    _zoomAnimController.forward(from: 0.0);
  }

  double _dismissExtent(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    return (h * 0.45).clamp(180.0, 420.0);
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (_isZoomed) return;
    // Mid-flight interruption: catch the spring immediately and resume 1:1 tracking.
    if (_springController.isAnimating) {
      _springController.stop();
    }
    _isDismissing = false;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_isZoomed) return;
    // 1:1 direct finger tracking without setState rebuilds.
    _dragOffsetY.value += details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_isZoomed) return;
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

  void _stepPage(int delta) {
    final target = (_currentIndex + delta).clamp(0, widget.items.length - 1);
    if (target == _currentIndex) return;
    if (kReducedMotionGate(context)) {
      _pageController.jumpToPage(target);
    } else {
      unawaited(
        _pageController.animateToPage(
          target,
          duration: kStandardDuration,
          curve: kEaseOut,
        ),
      );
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
                      color:
                          Colors.black.withValues(alpha: backdropOpacity * 0.94),
                    ),
                  ),

                  // 1:1 finger-tracked media pager (vertical dismiss & page
                  // swipe strictly gated to scale <= 1.05).
                  GestureDetector(
                    onVerticalDragStart:
                        _isZoomed ? null : _onVerticalDragStart,
                    onVerticalDragUpdate:
                        _isZoomed ? null : _onVerticalDragUpdate,
                    onVerticalDragEnd: _isZoomed ? null : _onVerticalDragEnd,
                    child: Transform.translate(
                      offset: Offset(0, offsetY),
                      child: Transform.scale(
                        scale: dragScale,
                        child: ScrollConfiguration(
                          behavior: const _LightboxScrollBehavior(),
                          child: PageView.builder(
                            key: const Key('x_lightbox_pageview'),
                            controller: _pageController,
                            physics: _isZoomed
                                ? const NeverScrollableScrollPhysics()
                                : const BouncingScrollPhysics(
                                    parent: PageScrollPhysics(),
                                  ),
                            itemCount: widget.items.length,
                            onPageChanged: (idx) {
                              final prev = _transformControllers[_currentIndex];
                              if (prev != null &&
                                  prev.value.getMaxScaleOnAxis() >
                                      _kZoomGuardThreshold) {
                                prev.value = Matrix4.identity();
                              }
                              setState(() {
                                _currentIndex = idx;
                                _isZoomed = _controllerForPage(idx)
                                        .value
                                        .getMaxScaleOnAxis() >
                                    _kZoomGuardThreshold;
                              });
                            },
                            itemBuilder: (context, index) {
                              final item = widget.items[index];
                              final transformCtrl = _controllerForPage(index);
                              final hasPreviewPlaceholder =
                                  item.previewUrl.isNotEmpty &&
                                      item.originalUrl.isNotEmpty &&
                                      item.previewUrl != item.originalUrl;
                              final previewFallback = hasPreviewPlaceholder
                                  ? XNetworkImage(
                                      url: item.previewUrl,
                                      fit: BoxFit.contain,
                                      placeholder: const SizedBox.shrink(),
                                      errorWidget: const SizedBox.shrink(),
                                    )
                                  : null;

                              return GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onDoubleTapDown: (details) {
                                  _doubleTapLocalPosition =
                                      details.localPosition;
                                },
                                onDoubleTap: () => _handleDoubleTap(index),
                                child: Center(
                                  child: InteractiveViewer(
                                    transformationController: transformCtrl,
                                    minScale: 1.0,
                                    maxScale: 4.0,
                                    panEnabled: _isZoomed,
                                    child: Hero(
                                      tag: item.heroTag,
                                      child: XNetworkImage(
                                        url: item.originalUrl.isNotEmpty
                                            ? item.originalUrl
                                            : item.previewUrl,
                                        fallbackUrls: hasPreviewPlaceholder
                                            ? <String>[item.previewUrl]
                                            : const <String>[],
                                        fit: BoxFit.contain,
                                        useOldImageOnUrlChange: true,
                                        placeholder: previewFallback,
                                        errorWidget: Container(
                                          padding: const EdgeInsets.all(24),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF16181C),
                                            borderRadius:
                                                BorderRadius.circular(16),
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
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Desktop left/right arrows when viewing multi-image galleries
                  if (_showChrome &&
                      !_isTouchPlatform &&
                      widget.items.length > 1 &&
                      _currentIndex > 0)
                    Positioned(
                      left: 16,
                      top: 0,
                      bottom: 0,
                      child: Opacity(
                        opacity: (1.0 - progress * 2.0).clamp(0.0, 1.0),
                        child: Center(
                          child: _LightboxCircleButton(
                            icon: Icons.chevron_left_rounded,
                            tooltip: '上一张 (←)',
                            onTap: () => _stepPage(-1),
                          ),
                        ),
                      ),
                    ),
                  if (_showChrome &&
                      !_isTouchPlatform &&
                      widget.items.length > 1 &&
                      _currentIndex < widget.items.length - 1)
                    Positioned(
                      right: 16,
                      top: 0,
                      bottom: 0,
                      child: Opacity(
                        opacity: (1.0 - progress * 2.0).clamp(0.0, 1.0),
                        child: Center(
                          child: _LightboxCircleButton(
                            icon: Icons.chevron_right_rounded,
                            tooltip: '下一张 (→)',
                            onTap: () => _stepPage(1),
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
                                  onTap: () =>
                                      _openOriginalExternal(activeItem),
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
            width: 44,
            height: 44,
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}
