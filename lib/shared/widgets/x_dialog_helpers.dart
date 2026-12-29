import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/theme/x_theme.dart';

/// Unified X dialog launcher adhering to Emil Kowalski `/animate`:
/// - Enters from `scale(0.95) -> 1.0` + `opacity` over `220ms kEaseOut`
///   (NEVER `scale(0)`, NEVER `ease-in`).
/// - Under [kReducedMotionGate], uses an instant opacity transition with zero
///   scale displacement.
Future<T?> showXDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) {
  final reduced = kReducedMotionGate(context);
  final palette = context.xPalette;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: palette.scrim,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    transitionDuration: reduced ? Duration.zero : kStandardDuration,
    pageBuilder: (ctx, _, __) => builder(ctx),
    transitionBuilder: (ctx, animation, _, child) {
      if (reduced) {
        return FadeTransition(opacity: animation, child: child);
      }
      final curved = CurvedAnimation(
        parent: animation,
        curve: kEaseOut,
        reverseCurve: kEaseOut,
      );
      final scale = Tween<double>(
        begin: kModalEntryScale,
        end: 1.0,
      ).animate(curved);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: scale,
          child: child,
        ),
      );
    },
  );
}

/// Unified X bottom sheet launcher adhering to Emil Kowalski `/gestures`:
/// - Enters smoothly via `kEaseDrawer` (`260ms`, instant under
///   [kReducedMotionGate]).
/// - **Track phase**: 1:1 finger-tracked downward drag via `ValueNotifier`
///   with `kRubberBandFactor` (0.2) upward resistance and single-source-of-truth
///   scrim opacity derived directly from drag progress.
/// - **Release phase**: velocity-seeded [SpringSimulation] (`kReleaseSpring` /
///   `kCriticalSpring`) dismissing when dragged `>= 40%` OR flung `>= 700 px/s`,
///   interruptible mid-flight.
/// - Keyboard `Esc` dismisses instantly with 0ms animation.
Future<T?> showXBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isDismissible = true,
  bool enableDrag = true,
  bool useSafeArea = true,
  bool useRootNavigator = false,
  bool showDragHandle = true,
  double maxHeightFraction = 0.90,
  Color? backgroundColor,
  RouteSettings? routeSettings,
}) {
  final reduced = kReducedMotionGate(context);
  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    _XBottomSheetRoute<T>(
      builder: builder,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useSafeArea: useSafeArea,
      showDragHandle: showDragHandle,
      maxHeightFraction: maxHeightFraction,
      backgroundColor: backgroundColor,
      reducedMotion: reduced,
      settings: routeSettings,
    ),
  );
}

class _XBottomSheetRoute<T> extends PopupRoute<T> {
  _XBottomSheetRoute({
    required this.builder,
    required this.isDismissible,
    required this.enableDrag,
    required this.useSafeArea,
    required this.showDragHandle,
    required this.maxHeightFraction,
    required this.backgroundColor,
    required this.reducedMotion,
    super.settings,
  });

  final WidgetBuilder builder;
  final bool isDismissible;
  final bool enableDrag;
  final bool useSafeArea;
  final bool showDragHandle;
  final double maxHeightFraction;
  final Color? backgroundColor;
  final bool reducedMotion;

  static const Duration _kSheetEnterDuration = Duration(milliseconds: 260);
  static const Duration _kSheetExitDuration = Duration(milliseconds: 200);

  @override
  Color? get barrierColor => null; // Drawn by single-source-of-truth scrim.

  @override
  bool get barrierDismissible => false; // Handled cleanly inside sheet host.

  @override
  String? get barrierLabel => '关闭抽屉';

  @override
  Duration get transitionDuration =>
      reducedMotion ? Duration.zero : _kSheetEnterDuration;

  @override
  Duration get reverseTransitionDuration =>
      reducedMotion ? Duration.zero : _kSheetExitDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _XDraggableBottomSheetHost(
      routeAnimation: animation,
      isDismissible: isDismissible,
      enableDrag: enableDrag,
      useSafeArea: useSafeArea,
      showDragHandle: showDragHandle,
      maxHeightFraction: maxHeightFraction,
      backgroundColor: backgroundColor,
      onDismiss: () {
        if (isCurrent) {
          Navigator.of(context).pop();
        }
      },
      child: builder(context),
    );
  }
}

class _XDraggableBottomSheetHost extends StatefulWidget {
  const _XDraggableBottomSheetHost({
    required this.routeAnimation,
    required this.isDismissible,
    required this.enableDrag,
    required this.useSafeArea,
    required this.showDragHandle,
    required this.maxHeightFraction,
    required this.backgroundColor,
    required this.onDismiss,
    required this.child,
  });

  final Animation<double> routeAnimation;
  final bool isDismissible;
  final bool enableDrag;
  final bool useSafeArea;
  final bool showDragHandle;
  final double maxHeightFraction;
  final Color? backgroundColor;
  final VoidCallback onDismiss;
  final Widget child;

  @override
  State<_XDraggableBottomSheetHost> createState() =>
      _XDraggableBottomSheetHostState();
}

class _XDraggableBottomSheetHostState extends State<_XDraggableBottomSheetHost>
    with SingleTickerProviderStateMixin {
  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0.0);
  final GlobalKey _sheetKey = GlobalKey();
  late final AnimationController _springCtrl;
  bool _isDismissing = false;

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

  double _sheetExtent(BuildContext context) {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.size.height > 0) {
      return box.size.height;
    }
    return (MediaQuery.sizeOf(context).height * 0.55).clamp(240.0, 560.0);
  }

  void _onVerticalDragStart(DragStartDetails details) {
    if (!widget.enableDrag) return;
    if (_springCtrl.isAnimating) {
      _springCtrl.stop();
    }
    _isDismissing = false;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (!widget.enableDrag) return;
    final dy = details.delta.dy;
    final next = _dragOffsetY.value + dy;
    if (next < 0) {
      _dragOffsetY.value = applyRubberBand(next);
    } else {
      _dragOffsetY.value = next;
    }
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (!widget.enableDrag) return;
    final currentY = _dragOffsetY.value;
    final velocityY = details.velocity.pixelsPerSecond.dy;
    final extent = _sheetExtent(context);
    final progress = (currentY / extent).clamp(0.0, 1.0);
    final reduced = kReducedMotionGate(context);

    final shouldDismiss = widget.isDismissible &&
        shouldDismissGesture(
          progress: progress,
          velocityPxPerSec: velocityY,
        );

    if (shouldDismiss) {
      _isDismissing = true;
      if (reduced) {
        widget.onDismiss();
        return;
      }
      final sim = SpringSimulation(
        kCriticalSpring,
        currentY,
        extent + 24.0,
        velocityY.clamp(250.0, 4000.0),
      );
      unawaited(
        _springCtrl.animateWith(sim).whenComplete(() {
          if (mounted && _isDismissing) {
            widget.onDismiss();
          }
        }),
      );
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
    final palette = context.xPalette;
    final reduced = kReducedMotionGate(context);
    final curvedRoute = CurvedAnimation(
      parent: widget.routeAnimation,
      curve: kEaseDrawer,
      reverseCurve: kEaseOut,
    );
    final maxHeight =
        MediaQuery.sizeOf(context).height * widget.maxHeightFraction;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (widget.isDismissible) {
            widget.onDismiss();
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            curvedRoute,
            _dragOffsetY,
          ]),
          builder: (context, sheetChild) {
            final routeT = curvedRoute.value;
            final dragY = _dragOffsetY.value;
            final extent = _sheetExtent(context);
            final dragProgress = (dragY / extent).clamp(0.0, 1.0);
            final scrimOpacity =
                (routeT * (1.0 - dragProgress)).clamp(0.0, 1.0);

            final routeSlideOffset = reduced
                ? Offset.zero
                : Offset(0, (1.0 - routeT) * 1.0);

            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                // Single-source-of-truth backdrop scrim linked to drag progress.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.isDismissible ? widget.onDismiss : null,
                  child: ColoredBox(
                    color: palette.scrim.withValues(
                      alpha: palette.scrim.a * scrimOpacity,
                    ),
                  ),
                ),

                Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionalTranslation(
                    translation: routeSlideOffset,
                    child: Transform.translate(
                      offset: Offset(0, dragY),
                      child: sheetChild,
                    ),
                  ),
                ),
              ],
            );
          },
          child: SafeArea(
            top: widget.useSafeArea,
            bottom: false,
            child: GestureDetector(
              onVerticalDragStart:
                  widget.enableDrag ? _onVerticalDragStart : null,
              onVerticalDragUpdate:
                  widget.enableDrag ? _onVerticalDragUpdate : null,
              onVerticalDragEnd: widget.enableDrag ? _onVerticalDragEnd : null,
              child: Material(
                key: _sheetKey,
                color: widget.backgroundColor ?? palette.surface,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (widget.showDragHandle)
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            margin: const EdgeInsets.only(top: 10, bottom: 4),
                            decoration: BoxDecoration(
                              color: palette.divider,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      Flexible(child: widget.child),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
