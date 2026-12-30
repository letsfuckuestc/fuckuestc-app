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

/// Pointer-gated hover + tactile mobile press surface optimized for 60/120fps
/// desktop scrolling:
/// - Tracks hover/press state inside a [ValueNotifier] so hovering a card
///   updates ONLY the lightweight background [DecoratedBox] and NEVER rebuilds
///   [child] (avatars, media grids, or action bars).
/// - Uses zero-jank instant tint on desktop mouse hover (matching X web) and
///   immediate `pointerdown` feedback on mobile touch.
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
  // 0 = normal, 1 = mouse hovered, 2 = touch pressed
  final ValueNotifier<int> _visualState = ValueNotifier<int>(0);
  bool _hovered = false;
  bool _touchPressed = false;

  void _syncVisualState() {
    final next = _touchPressed ? 2 : (_hovered ? 1 : 0);
    if (_visualState.value != next) {
      _visualState.value = next;
    }
  }

  void _onEnter(PointerEnterEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    _hovered = true;
    _syncVisualState();
  }

  void _onExit(PointerExitEvent event) {
    if (_hovered) {
      _hovered = false;
      _syncVisualState();
    }
  }

  void _setTouchPressed(bool value) {
    if (_touchPressed != value) {
      _touchPressed = value;
      _syncVisualState();
    }
  }

  @override
  void dispose() {
    _visualState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final hoverTint = widget.hoverColor ?? palette.surfaceHover;
    final pressTint = hoverTint.withValues(alpha: 0.78);
    final normalColor = widget.normalColor;
    final borderRadius = widget.borderRadius;

    final surface = ValueListenableBuilder<int>(
      valueListenable: _visualState,
      child: widget.child,
      builder: (context, mode, child) {
        final bg = switch (mode) {
          2 => pressTint,
          1 => hoverTint,
          _ => normalColor,
        };
        if (borderRadius == null) {
          return ColoredBox(color: bg, child: child);
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: borderRadius,
          ),
          child: child,
        );
      },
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
              child: surface,
            )
          : surface,
    );
  }
}

/// X 5-slot action button with:
/// - `>= 44×44` touch-compliant invisible hit target (`/gestures` touch rule)
/// - **Zero idle tickers**: spring pop & halo controllers are lazily allocated
///   only when activated and kept idle otherwise (no 200+ live controllers in a
///   scrolling timeline!).
/// - Interruptible [SpringSimulation] heart/action pop + expanding halo ring
///   when [active] flips `false -> true`.
/// - Mobile haptic confirmation (`HapticFeedback.lightImpact` / `selectionClick`).
/// - Crisp mouse-only hover halo via [ValueNotifier] (zero full-widget rebuilds).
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
    this.compact = false,
    this.tooltip,
    this.semanticLabel,
    this.alignEnd = false,
    this.onTap,
  });

  final IconData icon;
  final IconData? activeIcon;
  final Color activeColor;
  final int? count;
  final String? countLabel;
  final bool active;
  final double iconSize;
  final bool compact;
  final String? tooltip;
  final String? semanticLabel;
  final bool alignEnd;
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

  // Bit 0: hovered, Bit 1: pressed
  final ValueNotifier<int> _pointerState = ValueNotifier<int>(0);
  AnimationController? _popScaleController;
  AnimationController? _ringController;

  AnimationController _ensurePopController() {
    return _popScaleController ??= AnimationController.unbounded(
      vsync: this,
      value: 1.0,
    );
  }

  AnimationController _ensureRingController() {
    return _ringController ??= AnimationController(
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
        _popScaleController?.value = 1.0;
      } else {
        final popCtrl = _ensurePopController();
        final ringCtrl = _ensureRingController();
        final startScale = popCtrl.value.clamp(0.75, 1.15);
        final sim = SpringSimulation(
          _kActionPopSpring,
          startScale,
          1.0,
          5.2,
        );
        unawaited(popCtrl.animateWith(sim));
        unawaited(ringCtrl.forward(from: 0.0));
      }
    } else if (oldWidget.active && !widget.active) {
      final popCtrl = _popScaleController;
      if (popCtrl != null) {
        if (reduced) {
          popCtrl.value = 1.0;
        } else {
          final sim = SpringSimulation(
            kCriticalSpring,
            popCtrl.value,
            1.0,
            0.0,
          );
          unawaited(popCtrl.animateWith(sim));
        }
      }
    }
  }

  @override
  void dispose() {
    _pointerState.dispose();
    _popScaleController?.dispose();
    _ringController?.dispose();
    super.dispose();
  }

  void _setHovered(bool value) {
    final next =
        value ? (_pointerState.value | 1) : (_pointerState.value & ~1);
    if (_pointerState.value != next) _pointerState.value = next;
  }

  void _setPressed(bool value) {
    final next =
        value ? (_pointerState.value | 2) : (_pointerState.value & ~2);
    if (_pointerState.value != next) _pointerState.value = next;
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

  Widget _buildAnimatedGlyph(Color fgColor, bool reduced) {
    final iconWidget = Icon(
      widget.active ? (widget.activeIcon ?? widget.icon) : widget.icon,
      size: widget.iconSize,
      color: fgColor,
    );
    final popCtrl = _popScaleController;
    final ringCtrl = _ringController;
    if (reduced || (popCtrl == null && ringCtrl == null)) {
      return iconWidget;
    }

    final listenables = <Listenable>[
      if (popCtrl != null) popCtrl,
      if (ringCtrl != null) ringCtrl,
    ];

    return AnimatedBuilder(
      animation: Listenable.merge(listenables),
      child: iconWidget,
      builder: (context, child) {
        final showRing = ringCtrl != null && ringCtrl.isAnimating;
        final ringT = showRing ? kEaseOut.transform(ringCtrl.value) : 0.0;
        final popScale =
            popCtrl != null ? popCtrl.value.clamp(0.7, 1.38) : 1.0;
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final reduced = kReducedMotionGate(context);
    final label = widget.countLabel ??
        (widget.count != null ? formatCompactCount(widget.count!) : '');

    final body = ValueListenableBuilder<int>(
      valueListenable: _pointerState,
      builder: (context, bits, _) {
        final hovered = (bits & 1) != 0;
        final pressed = (bits & 2) != 0;
        final isHighlighted = widget.active || hovered;
        final idleColor = widget.compact
            ? (palette.isDark
                ? palette.inkSecondary.withValues(alpha: 0.9)
                : palette.inkTertiary)
            : palette.inkSecondary;
        final fgColor = isHighlighted ? widget.activeColor : idleColor;

        final circleSize = widget.compact ? 28.0 : 32.0;

        Widget row = Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                color: hovered
                    ? widget.activeColor.withValues(alpha: 0.11)
                    : Colors.transparent,
                shape: BoxShape.circle,
              ),
              child: SizedBox(
                width: circleSize,
                height: circleSize,
                child: Center(child: _buildAnimatedGlyph(fgColor, reduced)),
              ),
            ),
            if (label.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 1, right: 4),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: widget.compact ? 12.5 : 13,
                    fontWeight:
                        widget.active ? FontWeight.w600 : FontWeight.w400,
                    color: fgColor,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
          ],
        );

        if (pressed && !reduced) {
          row = Transform.scale(scale: kPressScale, child: row);
        }
        return row;
      },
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
          if (event.kind == PointerDeviceKind.mouse) _setHovered(true);
        },
        onExit: (_) => _setHovered(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.onTap != null ? (_) => _setPressed(true) : null,
          onTapUp: widget.onTap != null ? (_) => _setPressed(false) : null,
          onTapCancel: widget.onTap != null ? () => _setPressed(false) : null,
          onTap: widget.onTap != null ? _handleTap : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: 44,
              minHeight: widget.compact ? 32 : 44,
            ),
            child: Align(
              alignment: widget.alignEnd
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              widthFactor: 1,
              child: body,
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
