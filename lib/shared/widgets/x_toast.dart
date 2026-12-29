import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/x_theme.dart';

enum XToastKind { info, success, warning, error }

@immutable
class XToastMessage {
  const XToastMessage({
    required this.id,
    required this.message,
    this.kind = XToastKind.info,
    this.actionLabel,
    this.onAction,
  });

  final int id;
  final String message;
  final XToastKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
}

/// Global toast controller. Re-triggering smoothly retargets without keyframe
/// restarts (Emil Kowalski `/animate` interruptible transition rule).
class XToastNotifier extends StateNotifier<XToastMessage?> {
  XToastNotifier() : super(null);

  Timer? _dismissTimer;
  int _seq = 0;

  void show(
    String message, {
    XToastKind kind = XToastKind.info,
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 3),
  }) {
    _dismissTimer?.cancel();
    state = XToastMessage(
      id: ++_seq,
      message: message,
      kind: kind,
      actionLabel: actionLabel,
      onAction: onAction,
    );
    _dismissTimer = Timer(duration, dismiss);
  }

  void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    if (mounted) {
      state = null;
    }
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }
}

final xToastProvider =
    StateNotifierProvider<XToastNotifier, XToastMessage?>((ref) {
  return XToastNotifier();
});

/// Interruptible X-style bottom pill toast overlay:
/// - Same-axis entry & exit (slides up from bottom, exits back down)
/// - `kEaseOut` (`Cubic(0.23, 1, 0.32, 1)`), NEVER `ease-in`, NEVER `scale(0)`
/// - 1:1 finger-tracked swipe-down dismissal via `ValueNotifier<double>` +
///   rubber-band upward resistance + release [SpringSimulation]
/// - Honors `kReducedMotionGate` (opacity-only transition when reduced)
class XToastOverlay extends ConsumerStatefulWidget {
  const XToastOverlay({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  ConsumerState<XToastOverlay> createState() => _XToastOverlayState();
}

class _XToastOverlayState extends ConsumerState<XToastOverlay>
    with SingleTickerProviderStateMixin {
  static const double _kDismissDistance = 36.0;
  static const double _kDismissVelocity = 240.0;

  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0.0);
  late final AnimationController _springCtrl;
  int? _lastToastId;

  @override
  void initState() {
    super.initState();
    _springCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(_syncSpring);
  }

  @override
  void dispose() {
    _springCtrl
      ..removeListener(_syncSpring)
      ..dispose();
    _dragOffsetY.dispose();
    super.dispose();
  }

  void _syncSpring() {
    _dragOffsetY.value = _springCtrl.value;
  }

  void _onDragStart(DragStartDetails details) {
    if (_springCtrl.isAnimating) {
      _springCtrl.stop();
    }
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final dy = details.delta.dy;
    final next = _dragOffsetY.value + dy;
    if (next < 0) {
      // Gentle rubber-band resistance upward so toast stays anchored to its track.
      _dragOffsetY.value = applyRubberBand(next);
    } else {
      _dragOffsetY.value = next;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final currentY = _dragOffsetY.value;
    final velocityY = details.velocity.pixelsPerSecond.dy;
    final reduced = kReducedMotionGate(context);

    if (currentY >= _kDismissDistance || velocityY >= _kDismissVelocity) {
      ref.read(xToastProvider.notifier).dismiss();
      _springCtrl.stop();
      _dragOffsetY.value = 0.0;
      return;
    }

    if (reduced) {
      _dragOffsetY.value = 0.0;
      return;
    }

    final sim = SpringSimulation(kReleaseSpring, currentY, 0.0, velocityY);
    unawaited(_springCtrl.animateWith(sim));
  }

  @override
  Widget build(BuildContext context) {
    final toast = ref.watch(xToastProvider);
    if (toast != null && toast.id != _lastToastId) {
      _lastToastId = toast.id;
      _springCtrl.stop();
      _dragOffsetY.value = 0.0;
    } else if (toast == null && _lastToastId != null) {
      _lastToastId = null;
    }

    final palette = context.xPalette;
    final reduced = kReducedMotionGate(context);
    final duration = reduced ? kFastDuration : kStandardDuration;

    final visible = toast != null;
    final bgColor = switch (toast?.kind) {
      XToastKind.success => palette.statusConnected,
      XToastKind.warning => palette.statusWarning,
      XToastKind.error => palette.statusError,
      _ => palette.accent,
    };
    final fgColor = toast?.kind == XToastKind.info
        ? palette.onAccent
        : Colors.white;

    return Stack(
      children: <Widget>[
        widget.child,
        Positioned(
          left: 16,
          right: 16,
          bottom: 72,
          child: IgnorePointer(
            ignoring: !visible,
            child: Center(
              child: AnimatedSlide(
                offset: visible || reduced
                    ? Offset.zero
                    : const Offset(0, 0.45),
                duration: duration,
                curve: kEaseOut,
                child: AnimatedOpacity(
                  opacity: visible ? 1.0 : 0.0,
                  duration: duration,
                  curve: kEaseOut,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _dragOffsetY,
                    builder: (context, dragY, pillChild) {
                      final dragFade = (1.0 - (dragY.clamp(0.0, 96.0) / 96.0))
                          .clamp(0.15, 1.0);
                      return Transform.translate(
                        offset: Offset(0, dragY),
                        child: Opacity(
                          opacity: dragFade,
                          child: pillChild,
                        ),
                      );
                    },
                    child: GestureDetector(
                      onVerticalDragStart: _onDragStart,
                      onVerticalDragUpdate: _onDragUpdate,
                      onVerticalDragEnd: _onDragEnd,
                      child: Material(
                        color: Colors.transparent,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: bgColor,
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: const <BoxShadow>[
                                BoxShadow(
                                  color: Color(0x33000000),
                                  blurRadius: 14,
                                  offset: Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Flexible(
                                  child: Text(
                                    toast?.message ?? '',
                                    style: TextStyle(
                                      color: fgColor,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (toast != null &&
                                    toast.actionLabel != null &&
                                    toast.onAction != null) ...<Widget>[
                                  const SizedBox(width: 12),
                                  TextButton(
                                    onPressed: () {
                                      final cb = toast.onAction;
                                      ref
                                          .read(xToastProvider.notifier)
                                          .dismiss();
                                      cb?.call();
                                    },
                                    style: TextButton.styleFrom(
                                      foregroundColor: fgColor,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      minimumSize: Size.zero,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(
                                      toast.actionLabel!,
                                      style: TextStyle(
                                        color: fgColor,
                                        fontWeight: FontWeight.w800,
                                        decoration: TextDecoration.underline,
                                        decorationColor: fgColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
