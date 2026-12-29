import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/theme/x_theme.dart';
import '../utils/time_format.dart';

/// Pointer-gated hover container that ONLY activates on desktop mouse pointers
/// (`PointerDeviceKind.mouse`), eliminating phantom touch hover flashes on
/// mobile per Emil Kowalski `/animate` + `/mobile-native` rules.
class XHoverSurface extends StatefulWidget {
  const XHoverSurface({
    super.key,
    required this.child,
    this.hoverColor,
    this.normalColor = Colors.transparent,
    this.borderRadius,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final Color? hoverColor;
  final Color normalColor;
  final BorderRadius? borderRadius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<XHoverSurface> createState() => _XHoverSurfaceState();
}

class _XHoverSurfaceState extends State<XHoverSurface> {
  bool _hovered = false;

  void _onEnter(PointerEnterEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    if (!_hovered) setState(() => _hovered = true);
  }

  void _onExit(PointerExitEvent event) {
    if (_hovered) setState(() => _hovered = false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final bg = _hovered
        ? (widget.hoverColor ?? palette.surfaceHover)
        : widget.normalColor;

    final animated = AnimatedContainer(
      duration: xMotionDuration(context, kHoverDuration),
      curve: Curves.ease,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: widget.borderRadius,
      ),
      child: widget.child,
    );

    return MouseRegion(
      onEnter: _onEnter,
      onExit: _onExit,
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      child: widget.onTap != null || widget.onLongPress != null
          ? GestureDetector(
              onTap: widget.onTap,
              onLongPress: widget.onLongPress,
              behavior: HitTestBehavior.opaque,
              child: animated,
            )
          : animated,
    );
  }
}

/// X 5-slot action button with:
/// - `120ms kEaseOut` press scale (`0.94 -> 1.0`, gated by `kReducedMotionGate`)
/// - Desktop mouse-only hover halo tint (`kHoverDuration`)
/// - `FontFeature.tabularFigures()` counter typography (zero horizontal jitter)
class XActionIconButton extends StatefulWidget {
  const XActionIconButton({
    super.key,
    required this.icon,
    this.activeIcon,
    required this.activeColor,
    this.count,
    this.countLabel,
    this.active = false,
    this.iconSize = 18.5,
    this.tooltip,
    this.semanticLabel,
    this.onTap,
  });

  final IconData icon;
  final IconData? activeIcon;
  final Color activeColor;
  final int? count;
  final String? countLabel;
  final bool active;
  final double iconSize;
  final String? tooltip;
  final String? semanticLabel;
  final VoidCallback? onTap;

  @override
  State<XActionIconButton> createState() => _XActionIconButtonState();
}

class _XActionIconButtonState extends State<XActionIconButton> {
  bool _hovered = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) {
      setState(() => _pressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final reduced = kReducedMotionGate(context);
    final isHighlighted = widget.active || _hovered;
    final fgColor = isHighlighted ? widget.activeColor : palette.inkSecondary;
    final label = widget.countLabel ??
        (widget.count != null ? formatCompactCount(widget.count!) : '');

    final content = AnimatedScale(
      scale: (_pressed && !reduced) ? kPressScale : 1.0,
      duration: reduced ? Duration.zero : kPressDuration,
      curve: kEaseOut,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AnimatedContainer(
            duration: xMotionDuration(context, kHoverDuration),
            curve: Curves.ease,
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: _hovered
                  ? widget.activeColor.withValues(alpha: 0.11)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              widget.active ? (widget.activeIcon ?? widget.icon) : widget.icon,
              size: widget.iconSize,
              color: fgColor,
            ),
          ),
          if (label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 1, right: 4),
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight:
                      widget.active ? FontWeight.w600 : FontWeight.w400,
                  color: fgColor,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
            ),
        ],
      ),
    );

    final interactive = Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.tooltip,
      selected: widget.active,
      child: MouseRegion(
        cursor: widget.onTap != null
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        onEnter: (event) {
          if (event.kind == PointerDeviceKind.mouse && !_hovered) {
            setState(() => _hovered = true);
          }
        },
        onExit: (_) {
          if (_hovered) setState(() => _hovered = false);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.onTap != null ? (_) => _setPressed(true) : null,
          onTapUp: widget.onTap != null ? (_) => _setPressed(false) : null,
          onTapCancel: widget.onTap != null ? () => _setPressed(false) : null,
          onTap: widget.onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
            child: Align(
              alignment: Alignment.centerLeft,
              widthFactor: 1,
              child: content,
            ),
          ),
        ),
      ),
    );

    if (widget.tooltip == null) return interactive;
    return Tooltip(
      message: widget.tooltip!,
      waitDuration: const Duration(milliseconds: 500),
      child: interactive,
    );
  }
}
