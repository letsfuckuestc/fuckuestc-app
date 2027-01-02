import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../core/core.dart';
import 'share_theme_models.dart';

/// Generates a deterministic timestamped PNG filename for a share card export.
String buildShareCardFileName({
  required XSharePayload payload,
  required XShareLayout layout,
  required XShareWidthMode widthMode,
}) {
  final ts = DateTime.now().millisecondsSinceEpoch;
  final suffix = payload.isMultiFloor
      ? 'm${payload.effectivePosts.length}'
      : 'f${payload.sequenceNo}';
  return 'qingshuihepan_t${payload.threadId}_${suffix}_${layout.name}_${widthMode.name}_$ts.png';
}

/// Captures the [RenderRepaintBoundary] associated with [boundaryKey] into
/// high-DPI PNG bytes while capping vertical pixels to avoid GPU texture OOM.
Future<Uint8List> captureShareCardPng({
  required GlobalKey boundaryKey,
  required XShareWidthMode widthMode,
  required double devicePixelRatio,
}) async {
  final boundary =
      boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  if (boundary == null) {
    throw StateError('分享图画布尚未渲染完成');
  }
  final size = boundary.size;
  final targetDpr = math.min(
    widthMode.preferredPixelRatio,
    devicePixelRatio.clamp(2.0, 3.0),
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

class SharePreviewArrowButton extends StatelessWidget {
  const SharePreviewArrowButton({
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

class ShareTogglePill extends StatelessWidget {
  const ShareTogglePill({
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
