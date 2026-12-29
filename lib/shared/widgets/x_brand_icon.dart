import 'package:flutter/material.dart';

/// Official Qingshuihepan rainbow-wave brand mark (`assets/brand_icon.png`).
///
/// Renders cleanly on Light (`#FFFFFF`), Dim (`#15202B`), and Lights Out
/// (`#000000`) surfaces without any text placeholder.
class XBrandIcon extends StatelessWidget {
  const XBrandIcon({
    super.key,
    this.size = 32,
    this.withSurfaceBadge = false,
  });

  final double size;
  final bool withSurfaceBadge;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      'assets/brand_icon.png',
      width: withSurfaceBadge ? size * 0.72 : size,
      height: withSurfaceBadge ? size * 0.72 : size,
      fit: BoxFit.contain,
      semanticLabel: '清水河畔',
    );

    if (!withSurfaceBadge) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(child: image),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(size * 0.26),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: image,
    );
  }
}
