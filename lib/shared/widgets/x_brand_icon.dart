import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/x_colors.dart';
import '../state/app_state.dart';

/// Official Qingshuihepan site brand icon, dynamically reflecting the user's
/// chosen [XSiteIcon] (all 9 official web variants bundled in `assets/site_icons/`).
class XBrandIcon extends ConsumerWidget {
  const XBrandIcon({
    super.key,
    this.size = 32,
    this.withSurfaceBadge = false,
    this.overrideIcon,
  });

  final double size;
  final bool withSurfaceBadge;
  final XSiteIcon? overrideIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(siteIconProvider);
    final selected = overrideIcon ?? current;
    final innerSize = withSurfaceBadge ? size * 0.78 : size;

    final image = ClipRRect(
      borderRadius: BorderRadius.circular(innerSize * 0.22),
      child: Image.asset(
        selected.assetPath,
        width: innerSize,
        height: innerSize,
        fit: BoxFit.contain,
        semanticLabel: '清水河畔 · ${selected.label}',
        errorBuilder: (_, __, ___) => Image.asset(
          'assets/brand_icon.png',
          width: innerSize,
          height: innerSize,
          fit: BoxFit.contain,
        ),
      ),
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
        color: selected.hasDarkBackdrop ? const Color(0xFF0B0E14) : Colors.white,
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
