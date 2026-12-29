import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/theme/x_theme.dart';
import '../utils/time_format.dart';

bool _isTouchMobilePlatform() =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);

/// Pointer-gated hover + tactile mobile press surface:
/// - Desktop mouse pointers (`PointerDeviceKind.mouse`) trigger subtle hover
///   surface tint (`kHoverDuration`), eliminating phantom touch hover flashes.
/// - Mobile touch taps trigger an immediate `pointerdown` micro-press tint
///   (`100ms kEaseOut`) that clears cleanly on finger lift/cancel.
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
  static const Duration _kTouchPressDuration = Duration(milliseconds: 100);

  bool _hovered = false;
  bool _touchPressed = false;

  void _onEnter(PointerEnterEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    if (!_hovered) setState(() => _hovered = true);
  }

  void _onExit(PointerExitEvent event) {
    if (_hovered) setState(() => _hovered = false);
  }

  void _setTouchPressed(bool value) {
    if (_touchPressed != value) {
      setState(() => _touchPressed = value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final hoverTint = widget.hoverColor ?? palette.surfaceHover;
    final Color bg;
    if (_touchPressed) {
      bg = hoverTint.withValues(alpha: 0.78);
    } else if (_hovered) {
      bg = hoverTint;
    } else {
      bg = widget.normalColor;
    }

    final animated = AnimatedContainer(
      duration: xMotionDuration(
        context,
        _touchPressed ? _kTouchPressDuration : kHoverDuration,
      ),
      curve: _touchPressed ? kEaseOut : Curves.ease,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: widget.borderRadius,
      ),
      child: widget.child,
    );

    final hasInteraction = widget.onTap != null || widget.onLongPress != null;

    return MouseRegion(
      onEnter: _onEnter,
      onExit: _onExit,
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      child: hasInteraction
          ? GestureDetector(
              onTapDown: (details) {
                if (details.kind == PointerDeviceKind.touch ||
                    _isTouchMobilePlatform()) {
                  _setTouchPressed(true);
                }
              },
              onTapUp: (_) => _setTouchPressed(false),
              onTapCancel: () => _setTouchPressed(false),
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
/// - `>= 44×44` touch-compliant invisible hit target (`/gestures` touch rule)
/// - `120ms kEaseOut` press scale (`0.94 -> 1.0`, gated by `kReducedMotionGate`)
/// - Interruptible [SpringSimulation] heart/action pop + expanding halo ring
///   when [active] flips `false -> true` (never resets to zero on rapid taps!)
/// - Mobile haptic confirmation (`HapticFeedback.lightImpact` on activation,
///   `selectionClick` on deactivation/ordinary taps)
/// - Rolling vertical tabular-figure counter animation (`160ms kEaseOut`)
/// - Desktop mouse-only hover halo tint (`kHoverDuration`)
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

class _XActionIconButtonState extends State<XActionIconButton>
    with TickerProviderStateMixin {
  static const SpringDescription _kActionPopSpring = SpringDescription(
    mass: 1.0,
    stiffness: 520.0,
    damping: 18.0,
  );

  bool _hovered = false;
  bool _pressed = false;
  int _lastCount = 0;
  int _countDirection = 1;
  late final AnimationController _popScaleController;
  late final AnimationController _ringController;

  @override
  void initState() {
    super.initState();
    _lastCount = widget.count ?? 0;
    _popScaleController = AnimationController.unbounded(
      vsync: this,
      value: 1.0,
    );
    _ringController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
  }

  @override
  void didUpdateWidget(covariant XActionIconButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduced = kReducedMotionGate(context);
    if (!oldWidget.active && widget.active) {
      if (reduced) {
        _popScaleController.value = 1.0;
      } else {
        // Interruptible spring pop: launches from current scale with outward
        // velocity so rapid double-taps blend smoothly instead of jumping.
        final startScale = _popScaleController.value.clamp(0.75, 1.15);
        final sim = SpringSimulation(
          _kActionPopSpring,
          startScale,
          1.0,
          5.2,
        );
        unawaited(_popScaleController.animateWith(sim));
        unawaited(_ringController.forward(from: 0.0));
      }
    } else if (oldWidget.active && !widget.active) {
      if (reduced) {
        _popScaleController.value = 1.0;
      } else {
        final sim = SpringSimulation(
          kCriticalSpring,
          _popScaleController.value,
          1.0,
          0.0,
        );
        unawaited(_popScaleController.animateWith(sim));
      }
    }

    final nextCount = widget.count ?? 0;
    if (nextCount != _lastCount) {
      _countDirection = nextCount >= _lastCount ? 1 : -1;
      _lastCount = nextCount;
    }
  }

  @override
  void dispose() {
    _popScaleController.dispose();
    _ringController.dispose();
    super.dispose();
  }

  void _setPressed(bool value) {
    if (_pressed != value) {
      setState(() => _pressed = value);
    }
  }

  void _handleTap() {
    final cb = widget.onTap;
    if (cb == null) return;
    if (_isTouchMobilePlatform()) {
      if (!widget.active && widget.activeIcon != null) {
        unawaited(HapticFeedback.lightImpact());
      } else {
        unawaited(HapticFeedback.selectionClick());
      }
    }
    cb();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final reduced = kReducedMotionGate(context);
    final isHighlighted = widget.active || _hovered;
    final fgColor = isHighlighted ? widget.activeColor : palette.inkSecondary;
    final label = widget.countLabel ??
        (widget.count != null ? formatCompactCount(widget.count!) : '');

    final iconGlyph = AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        _popScaleController,
        _ringController,
      ]),
      builder: (context, child) {
        final ringT = kEaseOut.transform(_ringController.value);
        final showRing = !reduced && _ringController.isAnimating;
        final popScale =
            reduced ? 1.0 : _popScaleController.value.clamp(0.7, 1.38);
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: <Widget>[
            if (showRing)
              Transform.scale(
                scale: 0.55 + ringT * 0.95,
                child: Opacity(
                  opacity: (1.0 - ringT).clamp(0.0, 1.0) * 0.45,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: widget.activeColor,
                        width: 2.0 * (1.0 - ringT * 0.6),
                      ),
                    ),
                  ),
                ),
              ),
            Transform.scale(
              scale: popScale,
              child: child,
            ),
          ],
        );
      },
      child: Icon(
        widget.active ? (widget.activeIcon ?? widget.icon) : widget.icon,
        size: widget.iconSize,
        color: fgColor,
      ),
    );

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
            child: iconGlyph,
          ),
          if (label.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 1, right: 4),
              child: AnimatedSwitcher(
                duration: reduced ? Duration.zero : kFastDuration,
                switchInCurve: kEaseOut,
                switchOutCurve: kEaseOut,
                transitionBuilder: (child, animation) {
                  if (reduced) return child;
                  final slide = Tween<Offset>(
                    begin: Offset(0, 0.35 * _countDirection),
                    end: Offset.zero,
                  ).animate(animation);
                  return ClipRect(
                    child: SlideTransition(
                      position: slide,
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                  );
                },
                child: Text(
                  label,
                  key: ValueKey<String>(label),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        widget.active ? FontWeight.w600 : FontWeight.w400,
                    color: fgColor,
                    fontFeatures: XTheme.tabularFigures,
                  ),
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
          onTap: widget.onTap != null ? _handleTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
