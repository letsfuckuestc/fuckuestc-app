import 'package:flutter/material.dart';

import '../../core/theme/x_theme.dart';
import 'x_avatar.dart';
import 'x_lightbox.dart';

/// Authentic X (Twitter) 1 / 2 / 3 / 4+ rounded (`16px`) media grid.
///
/// Uses persistent [MediaCacheManager] with DPR-scaled `memCacheWidth`
/// downsampling and `kEaseOut` cross-fade. Tapping any tile opens [XLightbox]
/// with a zero-flicker Hero transition and 1:1 vertical drag-to-dismiss physics.
class XMediaGrid extends StatelessWidget {
  const XMediaGrid({
    super.key,
    required this.items,
    this.borderRadius = 16.0,
    this.maxSingleHeight = 360.0,
  });

  final List<XMediaItem> items;
  final double borderRadius;
  final double maxSingleHeight;

  static const double _gap = 2.0;

  void _openLightbox(BuildContext context, int index) {
    XLightbox.show(context, items: items, initialIndex: index);
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final palette = context.xPalette;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: palette.divider),
          borderRadius: BorderRadius.circular(borderRadius),
          color: palette.surfaceElevated,
        ),
        child: _buildGrid(context),
      ),
    );
  }

  Widget _buildGrid(BuildContext context) {
    final count = items.length;
    if (count == 1) {
      final item = items.first;
      final double aspect = _resolveSingleAspect(item);
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSingleHeight),
        child: AspectRatio(
          aspectRatio: aspect,
          child: _buildTile(context, 0),
        ),
      );
    }

    if (count == 2) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Row(
          children: <Widget>[
            Expanded(child: _buildTile(context, 0)),
            const SizedBox(width: _gap),
            Expanded(child: _buildTile(context, 1)),
          ],
        ),
      );
    }

    if (count == 3) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Row(
          children: <Widget>[
            Expanded(child: _buildTile(context, 0)),
            const SizedBox(width: _gap),
            Expanded(
              child: Column(
                children: <Widget>[
                  Expanded(child: _buildTile(context, 1)),
                  const SizedBox(height: _gap),
                  Expanded(child: _buildTile(context, 2)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final extraCount = count - 4;
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Column(
        children: <Widget>[
          Expanded(
            child: Row(
              children: <Widget>[
                Expanded(child: _buildTile(context, 0)),
                const SizedBox(width: _gap),
                Expanded(child: _buildTile(context, 1)),
              ],
            ),
          ),
          const SizedBox(height: _gap),
          Expanded(
            child: Row(
              children: <Widget>[
                Expanded(child: _buildTile(context, 2)),
                const SizedBox(width: _gap),
                Expanded(
                  child: _buildTile(
                    context,
                    3,
                    overflowCount: extraCount > 0 ? extraCount : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  double _resolveSingleAspect(XMediaItem item) {
    if (item.width != null &&
        item.height != null &&
        item.width! > 0 &&
        item.height! > 0) {
      return (item.width! / item.height!).clamp(0.75, 2.0);
    }
    if (item.aspectMode.startsWith('portra')) {
      return 4 / 5;
    }
    if (item.aspectMode == 'square') {
      return 1.0;
    }
    return 16 / 9;
  }

  Widget _buildTile(
    BuildContext context,
    int index, {
    int? overflowCount,
  }) {
    final item = items[index];
    final primaryUrl =
        item.previewUrl.isNotEmpty ? item.previewUrl : item.originalUrl;
    final fallbacks = (item.previewUrl.isNotEmpty &&
            item.originalUrl.isNotEmpty &&
            item.previewUrl != item.originalUrl)
        ? <String>[item.originalUrl]
        : const <String>[];

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => _openLightbox(context, index),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final dpr = MediaQuery.devicePixelRatioOf(context);
            final tileW = constraints.maxWidth;
            final memWidth = (tileW.isFinite && tileW > 0)
                ? (tileW * dpr).round().clamp(240, 1080)
                : null;
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Hero(
                  tag: item.heroTag,
                  child: XNetworkImage(
                    url: primaryUrl,
                    fallbackUrls: fallbacks,
                    memCacheWidth: memWidth,
                  ),
                ),
                if (overflowCount != null && overflowCount > 0)
                  ColoredBox(
                    color: Colors.black54,
                    child: Center(
                      child: Text(
                        '+$overflowCount',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
