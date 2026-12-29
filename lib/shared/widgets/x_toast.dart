import 'dart:async';

import 'package:flutter/material.dart';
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
/// - Swipe-down to dismiss
/// - Honors `kReducedMotionGate` (opacity-only transition when reduced)
class XToastOverlay extends ConsumerWidget {
  const XToastOverlay({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(xToastProvider);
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
        child,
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
                  child: GestureDetector(
                    onVerticalDragEnd: (details) {
                      if ((details.primaryVelocity ?? 0) > 180) {
                        ref.read(xToastProvider.notifier).dismiss();
                      }
                    },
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
      ],
    );
  }
}
