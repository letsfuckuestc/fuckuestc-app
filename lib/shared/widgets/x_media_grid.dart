import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/theme/x_theme.dart';
import 'x_avatar.dart';
import 'x_lightbox.dart';

/// Custom scroll behavior enabling smooth horizontal dragging with touch,
/// mouse, trackpad, and stylus on desktop & mobile.
class _MediaCarouselScrollBehavior extends MaterialScrollBehavior {
  const _MediaCarouselScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

/// X-style full-width media display, 2-up portrait split, & horizontal
/// swipeable multi-image carousel:
/// - **Single image (`count == 1`)**: always spans 100% of the content column
///   width (never shrinks horizontally narrower than text), clamps aspect ratio
///   to `[minSingleAspect, 2.05]` (default `1.05..2.05`) and caps height cleanly
///   (`maxSingleHeight`, default `275px` mobile / `350px` desktop) with strict
///   top alignment (`Alignment.topCenter`) and a subtle `长图` badge for tall
///   screenshots so headers/tables stay legible.
/// - **2-up portrait split (`count == 2`, both portrait)**: renders X-style
///   side-by-side 50/50 cards (`4px` gap, top-aligned) so paired mobile
///   screenshots are readable immediately without swiping.
/// - **Multi-image carousel (`count >= 3` or landscape/mixed pair)**: horizontal
///   swipeable carousel (`PageView.builder` with `padEnds: false`, right-edge
///   peek of the next photo, 1:1 finger drag + velocity snap, left-anchored
///   `1 / N` badge on the active card, and desktop hover prev/next arrows).
/// - Tapping any image launches [XLightbox] at that exact index with zero-flicker
///   Hero transition and swipe across all images in the group.
class XMediaGrid extends StatefulWidget {
  const XMediaGrid({
    super.key,
    required this.items,
    this.borderRadius = 14.0,
    this.maxSingleHeight = 275.0,
    this.minSingleAspect = 1.05,
    this.maxCarouselHeight = 240.0,
    this.lightboxItems,
    this.lightboxIndexOffset = 0,
  });

  final List<XMediaItem> items;
  final double borderRadius;
  final double maxSingleHeight;

  /// Lower bound for single-image aspect ratio (`width / height`).
  /// Defaults to `1.05` so vertical screenshots display generously from the top
  /// without turning into tall narrow pillars.
  final double minSingleAspect;

  /// Upper height cap for multi-image carousel cards.
  final double maxCarouselHeight;

  /// Optional full list of images in the parent post/floor so tapping any tile
  /// in a sub-group still allows swiping across every image in the post.
  final List<XMediaItem>? lightboxItems;
  final int lightboxIndexOffset;

  @override
  State<XMediaGrid> createState() => _XMediaGridState();
}

class _XMediaGridState extends State<XMediaGrid> {
  static const double _carouselGap = 6.0;
  static const double _carouselViewportFraction = 0.85;

  PageController? _pageController;
  int _currentIndex = 0;
  bool _hovered = false;

  bool get _isDesktopPointer =>
      kIsWeb || !(Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _syncPageController();
  }

  @override
  void didUpdateWidget(covariant XMediaGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sequenceChanged =
        _itemsSequenceChanged(oldWidget.items, widget.items);
    if (sequenceChanged) {
      _currentIndex = 0;
    }
    _syncPageController(resetIfExists: sequenceChanged);
    if (_currentIndex >= widget.items.length && widget.items.isNotEmpty) {
      _currentIndex = widget.items.length - 1;
    }
  }

  bool _itemsSequenceChanged(
    List<XMediaItem> oldItems,
    List<XMediaItem> newItems,
  ) {
    if (oldItems.length != newItems.length) return true;
    for (var i = 0; i < oldItems.length; i++) {
      if (oldItems[i].heroTag != newItems[i].heroTag ||
          oldItems[i].originalUrl != newItems[i].originalUrl) {
        return true;
      }
    }
    return false;
  }

  bool get _useTwoUpPortraitSplit =>
      widget.items.length == 2 &&
      _isPortraitLike(widget.items[0]) &&
      _isPortraitLike(widget.items[1]);

  void _syncPageController({bool resetIfExists = false}) {
    if (widget.items.length >= 2 && !_useTwoUpPortraitSplit) {
      final existing = _pageController;
      if (existing == null) {
        _pageController = PageController(
          viewportFraction: _carouselViewportFraction,
          keepPage: false,
        );
      } else if (resetIfExists) {
        if (existing.hasClients &&
            existing.positions.every((p) => p.hasViewportDimension)) {
          existing.jumpToPage(0);
        } else {
          existing.dispose();
          _pageController = PageController(
            viewportFraction: _carouselViewportFraction,
            keepPage: false,
          );
        }
      }
    } else {
      _pageController?.dispose();
      _pageController = null;
      _currentIndex = 0;
    }
  }

  @override
  void dispose() {
    _pageController?.dispose();
    super.dispose();
  }

  void _openLightbox(BuildContext context, int index) {
    final fullList = widget.lightboxItems ?? widget.items;
    final targetIdx = (widget.lightboxIndexOffset + index).clamp(
      0,
      fullList.length - 1,
    );
    XLightbox.show(context, items: fullList, initialIndex: targetIdx);
  }

  void _stepCarousel(int delta) {
    final ctrl = _pageController;
    if (ctrl == null || !ctrl.hasClients) return;
    final target =
        (_currentIndex + delta).clamp(0, widget.items.length - 1);
    if (target == _currentIndex) return;
    final reduced = kReducedMotionGate(context);
    if (reduced) {
      ctrl.jumpToPage(target);
      return;
    }
    unawaited(
      ctrl.animateToPage(
        target,
        duration: kStandardDuration,
        curve: kEaseOut,
      ),
    );
  }

  double _resolveNaturalAspect(XMediaItem item) {
    if (item.width != null &&
        item.height != null &&
        item.width! > 0 &&
        item.height! > 0) {
      return item.width! / item.height!;
    }
    if (item.aspectMode == 'portrait') {
      return 3 / 4;
    }
    if (item.aspectMode == 'square') {
      return 1.0;
    }
    return 16 / 10;
  }

  bool _isPortraitLike(XMediaItem item) {
    if (item.width != null &&
        item.height != null &&
        item.width! > 0 &&
        item.height! > 0) {
      return item.width! < item.height! * 0.92;
    }
    // Note: backend legacy default `'portra'` means cover-fit photo, NOT
    // portrait orientation; require exact `'portrait'` when dims are absent.
    return item.aspectMode == 'portrait';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    if (widget.items.length == 1) {
      return _buildSingleImage(context, widget.items.first);
    }
    if (_useTwoUpPortraitSplit) {
      return _buildTwoUpPortraitSplit(context);
    }
    return _buildMultiImageCarousel(context);
  }

  double _estimateColumnWidth(BuildContext context) {
    final screenW = MediaQuery.sizeOf(context).width;
    // Center column caps at 600px on tablet/desktop; subtract card horizontal
    // padding + avatar + gutter so heights match real column proportions
    // while keeping O(1) intrinsic sizing (safe inside IntrinsicHeight!).
    final colW = (screenW >= 720.0 ? 600.0 : screenW) - 78.0;
    return colW.clamp(220.0, 522.0);
  }

  Widget _buildSingleImage(BuildContext context, XMediaItem item) {
    final palette = context.xPalette;
    final naturalAspect = _resolveNaturalAspect(item);
    final clampedAspect = naturalAspect.clamp(widget.minSingleAspect, 2.05);
    final isPortrait = _isPortraitLike(item);
    final isTallScreenshot = isPortrait && naturalAspect < 0.65;
    final cropAlignment = (isPortrait || item.aspectMode == 'contain-plate')
        ? Alignment.topCenter
        : Alignment.center;
    final estW = _estimateColumnWidth(context);
    final responsiveMaxH = estW >= 440.0
        ? (widget.maxSingleHeight < 350.0 ? 350.0 : widget.maxSingleHeight)
        : widget.maxSingleHeight;
    final targetHeight = (estW / clampedAspect).clamp(140.0, responsiveMaxH);

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: Container(
        key: const Key('x_media_single_container'),
        width: double.infinity,
        height: targetHeight,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.borderRadius),
          color: palette.surfaceElevated,
        ),
        foregroundDecoration: BoxDecoration(
          border: Border.all(color: palette.divider),
          borderRadius: BorderRadius.circular(widget.borderRadius),
        ),
        child: _buildTile(
          context,
          index: 0,
          tileWidth: estW,
          alignment: cropAlignment,
          borderRadius: widget.borderRadius,
          drawBorder: false,
          showLongBadge: isTallScreenshot,
        ),
      ),
    );
  }

  Widget _buildTwoUpPortraitSplit(BuildContext context) {
    const gap = 4.0;
    final estW = _estimateColumnWidth(context);
    final tileW = (estW - gap) / 2.0;
    final height = estW >= 440.0 ? 330.0 : (estW * 0.92).clamp(240.0, 295.0);

    return SizedBox(
      key: const Key('x_media_two_up_portrait'),
      width: double.infinity,
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Expanded(
            child: _buildTile(
              context,
              index: 0,
              tileWidth: tileW,
              alignment: Alignment.topCenter,
              borderRadius: 12.0,
              drawBorder: true,
              showLongBadge: _resolveNaturalAspect(widget.items[0]) < 0.55,
            ),
          ),
          const SizedBox(width: gap),
          Expanded(
            child: _buildTile(
              context,
              index: 1,
              tileWidth: tileW,
              alignment: Alignment.topCenter,
              borderRadius: 12.0,
              drawBorder: true,
              showLongBadge: _resolveNaturalAspect(widget.items[1]) < 0.55,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMultiImageCarousel(BuildContext context) {
    final count = widget.items.length;
    final ctrl = _pageController!;
    final estW = _estimateColumnWidth(context);
    final responsiveMaxCarouselH = estW >= 440.0
        ? (widget.maxCarouselHeight < 280.0 ? 280.0 : widget.maxCarouselHeight)
        : widget.maxCarouselHeight;
    final cardW = estW * _carouselViewportFraction - _carouselGap;
    final height = (cardW / 1.3).clamp(160.0, responsiveMaxCarouselH);

    return MouseRegion(
      onEnter: (e) {
        if (e.kind == PointerDeviceKind.mouse && !_hovered) {
          setState(() => _hovered = true);
        }
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: SizedBox(
        key: const Key('x_media_carousel'),
        width: double.infinity,
        height: height,
        child: Stack(
          children: <Widget>[
            ScrollConfiguration(
              behavior: const _MediaCarouselScrollBehavior(),
              child: PageView.builder(
                key: const Key('x_media_carousel_pageview'),
                controller: ctrl,
                padEnds: false,
                physics: const BouncingScrollPhysics(
                  parent: PageScrollPhysics(),
                ),
                itemCount: count,
                onPageChanged: (idx) {
                  if (_currentIndex != idx) {
                    setState(() => _currentIndex = idx);
                  }
                },
                itemBuilder: (context, index) {
                  final isLast = index == count - 1;
                  final item = widget.items[index];
                  final isPortrait = _isPortraitLike(item);
                  final align =
                      isPortrait ? Alignment.topCenter : Alignment.center;

                  return Padding(
                    padding: EdgeInsets.only(
                      right: isLast ? 0 : _carouselGap,
                    ),
                    child: _buildTile(
                      context,
                      index: index,
                      tileWidth: cardW,
                      alignment: align,
                      borderRadius: 12.0,
                      drawBorder: true,
                      showLongBadge:
                          isPortrait && _resolveNaturalAspect(item) < 0.55,
                    ),
                  );
                },
              ),
            ),

            // Compact tabular 1 / N indicator pill anchored to active card left
            Positioned(
              top: 8,
              left: 8,
              child: IgnorePointer(
                child: Container(
                  key: const Key('x_media_carousel_counter'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.56),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${_currentIndex + 1} / $count',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      height: 1.15,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ),
              ),
            ),

            // Desktop mouse-hover prev/next buttons
            if (_isDesktopPointer && _hovered && _currentIndex > 0)
              Positioned(
                left: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _CarouselNavArrow(
                    key: const Key('x_media_carousel_prev'),
                    icon: Icons.chevron_left_rounded,
                    tooltip: '上一张',
                    onTap: () => _stepCarousel(-1),
                  ),
                ),
              ),
            if (_isDesktopPointer && _hovered && _currentIndex < count - 1)
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: _CarouselNavArrow(
                    key: const Key('x_media_carousel_next'),
                    icon: Icons.chevron_right_rounded,
                    tooltip: '下一张',
                    onTap: () => _stepCarousel(1),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(
    BuildContext context, {
    required int index,
    required double tileWidth,
    required Alignment alignment,
    required double borderRadius,
    required bool drawBorder,
    bool showLongBadge = false,
  }) {
    final palette = context.xPalette;
    final item = widget.items[index];
    final primaryUrl =
        item.previewUrl.isNotEmpty ? item.previewUrl : item.originalUrl;
    final fallbacks = (item.previewUrl.isNotEmpty &&
            item.originalUrl.isNotEmpty &&
            item.previewUrl != item.originalUrl)
        ? <String>[item.originalUrl]
        : const <String>[];
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final memWidth = (tileWidth.isFinite && tileWidth > 0)
        ? (tileWidth * dpr).round().clamp(320, 1280)
        : null;

    Widget content = Hero(
      tag: item.heroTag,
      child: XNetworkImage(
        url: primaryUrl,
        fallbackUrls: fallbacks,
        alignment: alignment,
        width: double.infinity,
        height: double.infinity,
        memCacheWidth: memWidth,
      ),
    );

    if (showLongBadge) {
      content = Stack(
        fit: StackFit.expand,
        children: <Widget>[
          content,
          Positioned(
            right: 8,
            bottom: 8,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.56),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '长图',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (drawBorder) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Container(
          decoration: BoxDecoration(
            color: palette.surfaceElevated,
            borderRadius: BorderRadius.circular(borderRadius),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(color: palette.divider),
          ),
          child: content,
        ),
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: Key('x_media_tile_$index'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _openLightbox(context, index),
        child: content,
      ),
    );
  }
}

class _CarouselNavArrow extends StatelessWidget {
  const _CarouselNavArrow({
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
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.62),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}
