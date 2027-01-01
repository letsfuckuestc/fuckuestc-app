import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../core/theme/x_theme.dart';

/// Interruptible, freeze-proof replacement for Material's [TabBarView].
///
/// - **Desktop / programmatic tab clicks**: keeps visited tabs mounted
///   (preserving scroll offsets via [PageStorageKey]) and drives an
///   interruptible directional micro-slide + opacity transition (`210ms kEaseOut`).
/// - **Mobile touch drag**: Track phase maps finger delta 1:1 via
///   `ValueNotifier<double>` (zero `setState` per move, `kRubberBandFactor = 0.2`
///   at edges) while live-updating `TabController.offset` so the tab indicator
///   follows the finger physically. Release phase runs a velocity-seeded
///   [SpringSimulation] (`kReleaseSpring` / `kCriticalSpring`) that remains
///   catchable mid-flight!
class XAnimatedTabView extends StatefulWidget {
  const XAnimatedTabView({
    super.key,
    required this.controller,
    required this.children,
    this.enableTouchSwipe = true,
    @visibleForTesting this.forceTouchSwipeForTesting = false,
  });

  final TabController controller;
  final List<Widget> children;
  final bool enableTouchSwipe;
  final bool forceTouchSwipeForTesting;

  @override
  State<XAnimatedTabView> createState() => _XAnimatedTabViewState();
}

/// Width (in logical pixels) reserved along both the left and right screen
/// bezels so horizontal tab drags NEVER compete with OS edge-back gestures.
const double kSystemEdgeBackGuardWidth = 28.0;

class _XAnimatedTabViewState extends State<XAnimatedTabView>
    with TickerProviderStateMixin {
  late final AnimationController _tabClickAnim;
  late final CurvedAnimation _tabClickCurve;
  late final Animation<double> _tabClickOpacity;
  late final AnimationController _dragSpringCtrl;
  final ValueNotifier<double> _dragDx = ValueNotifier<double>(0.0);

  late int _activeIndex;
  int _direction = 1;
  bool _isDragging = false;
  bool _ignoreCurrentDrag = false;
  double? _dragDownGlobalX;
  bool _suppressNextTabAnim = false;
  double _viewportWidth = 360.0;
  final Set<int> _mountedIndices = <int>{};

  bool get _isTouchSwipeActive =>
      widget.enableTouchSwipe &&
      (widget.forceTouchSwipeForTesting ||
          (!kIsWeb && (Platform.isAndroid || Platform.isIOS)));

  @override
  void initState() {
    super.initState();
    _activeIndex = widget.controller.index.clamp(0, widget.children.length - 1);
    _mountedIndices.add(_activeIndex);
    _tabClickAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
      value: 1.0,
    );
    _tabClickCurve = CurvedAnimation(parent: _tabClickAnim, curve: kEaseOut);
    _tabClickOpacity = Tween<double>(begin: 0.55, end: 1.0).animate(
      _tabClickCurve,
    );
    _dragSpringCtrl = AnimationController.unbounded(vsync: this)
      ..addListener(_onDragSpringTick);
    widget.controller.addListener(_onTabChange);
  }

  @override
  void didUpdateWidget(covariant XAnimatedTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onTabChange);
      widget.controller.addListener(_onTabChange);
      _activeIndex =
          widget.controller.index.clamp(0, widget.children.length - 1);
      _mountedIndices.add(_activeIndex);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTabChange);
    _dragSpringCtrl
      ..removeListener(_onDragSpringTick)
      ..dispose();
    _tabClickCurve.dispose();
    _tabClickAnim.dispose();
    _dragDx.dispose();
    super.dispose();
  }

  void _onDragSpringTick() {
    _dragDx.value = _dragSpringCtrl.value;
    _syncControllerOffset(_dragDx.value);
  }

  void _syncControllerOffset(double dx) {
    if (!mounted || widget.controller.indexIsChanging) return;
    if (_viewportWidth <= 0 || widget.children.length <= 1) return;
    final rawOffset = -dx / _viewportWidth;
    final minOff = _activeIndex == 0 ? 0.0 : -0.99;
    final maxOff = _activeIndex == widget.children.length - 1 ? 0.0 : 0.99;
    final clamped = rawOffset.clamp(minOff, maxOff);
    if ((widget.controller.offset - clamped).abs() > 0.001) {
      widget.controller.offset = clamped;
    }
  }

  void _onTabChange() {
    final next = widget.controller.index;
    if (next == _activeIndex || next < 0 || next >= widget.children.length) {
      return;
    }
    final skipAnim = _suppressNextTabAnim;
    _suppressNextTabAnim = false;

    if (skipAnim || kReducedMotionGate(context)) {
      _tabClickAnim.value = 1.0;
    } else {
      unawaited(_tabClickAnim.forward(from: 0.0));
    }

    setState(() {
      _direction = next > _activeIndex ? 1 : -1;
      _activeIndex = next;
      _mountedIndices.add(next);
    });
  }

  void _onHorizontalDragDown(DragDownDetails details) {
    _dragDownGlobalX = details.globalPosition.dx;
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    if (!_isTouchSwipeActive || widget.children.length <= 1) return;
    final screenWidth = MediaQuery.sizeOf(context).width;
    // Check BOTH original pointer-down X (before touch slop) and drag-start X
    // so bezel edge-back gestures never slip past after DragStartBehavior.start
    // arena resolution on scrollable tabs.
    final downX = _dragDownGlobalX ?? details.globalPosition.dx;
    final startX = details.globalPosition.dx;
    _dragDownGlobalX = null;
    if (screenWidth > kSystemEdgeBackGuardWidth * 3 &&
        (downX < kSystemEdgeBackGuardWidth ||
            downX > screenWidth - kSystemEdgeBackGuardWidth ||
            startX < kSystemEdgeBackGuardWidth ||
            startX > screenWidth - kSystemEdgeBackGuardWidth)) {
      _ignoreCurrentDrag = true;
      return;
    }
    _ignoreCurrentDrag = false;
    // Interruptible mid-flight: catch active release spring immediately.
    if (_dragSpringCtrl.isAnimating) {
      _dragSpringCtrl.stop();
    }
    if (!_isDragging) {
      setState(() => _isDragging = true);
    }
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (!_isTouchSwipeActive ||
        _ignoreCurrentDrag ||
        widget.children.length <= 1) {
      return;
    }
    final delta = details.primaryDelta ?? details.delta.dx;
    if (delta == 0) return;

    final nextRaw = _dragDx.value + delta;
    final atLeadingEdge = _activeIndex == 0 && nextRaw > 0;
    final atTrailingEdge =
        _activeIndex == widget.children.length - 1 && nextRaw < 0;

    if (atLeadingEdge || atTrailingEdge) {
      // Edge rubber-band resistance (kRubberBandFactor = 0.2).
      _dragDx.value += applyRubberBand(delta);
    } else {
      _dragDx.value = nextRaw.clamp(-_viewportWidth, _viewportWidth);
    }

    // Lazily mount the neighbor tab currently sliding into view.
    final neighbor = _neighborIndexFor(_dragDx.value);
    if (neighbor != null && !_mountedIndices.contains(neighbor)) {
      setState(() => _mountedIndices.add(neighbor));
    }
    _syncControllerOffset(_dragDx.value);
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    if (_ignoreCurrentDrag) {
      _ignoreCurrentDrag = false;
      return;
    }
    if (!_isTouchSwipeActive || widget.children.length <= 1) return;
    final dx = _dragDx.value;
    final vx = details.velocity.pixelsPerSecond.dx;
    final width = _viewportWidth > 0 ? _viewportWidth : 360.0;
    final reduced = kReducedMotionGate(context);

    var targetIndex = _activeIndex;
    final swipedNext =
        (dx <= -width * 0.30 || vx <= -420.0) &&
            _activeIndex < widget.children.length - 1;
    final swipedPrev =
        (dx >= width * 0.30 || vx >= 420.0) && _activeIndex > 0;

    if (swipedNext) {
      targetIndex = _activeIndex + 1;
    } else if (swipedPrev) {
      targetIndex = _activeIndex - 1;
    }

    if (targetIndex != _activeIndex) {
      // Switch active tab seamlessly and spring remaining travel to 0.
      final shift = targetIndex > _activeIndex ? width : -width;
      final remainingDx = dx + shift;
      _suppressNextTabAnim = true;
      _activeIndex = targetIndex;
      _mountedIndices.add(targetIndex);
      widget.controller.index = targetIndex;
      widget.controller.offset = 0.0;
      _dragDx.value = remainingDx;

      if (reduced) {
        _dragDx.value = 0.0;
        if (mounted) setState(() => _isDragging = false);
        return;
      }

      final sim = SpringSimulation(kReleaseSpring, remainingDx, 0.0, vx);
      unawaited(
        _dragSpringCtrl.animateWith(sim).whenComplete(() {
          if (!mounted) return;
          _dragDx.value = 0.0;
          widget.controller.offset = 0.0;
          setState(() => _isDragging = false);
        }),
      );
      return;
    }

    // Snap back with velocity-seeded spring.
    if (reduced || dx.abs() < 0.5) {
      _dragDx.value = 0.0;
      widget.controller.offset = 0.0;
      if (mounted) setState(() => _isDragging = false);
      return;
    }

    final sim = SpringSimulation(kReleaseSpring, dx, 0.0, vx);
    unawaited(
      _dragSpringCtrl.animateWith(sim).whenComplete(() {
        if (!mounted) return;
        _dragDx.value = 0.0;
        widget.controller.offset = 0.0;
        setState(() => _isDragging = false);
      }),
    );
  }

  void _onHorizontalDragCancel() {
    _dragDownGlobalX = null;
    _ignoreCurrentDrag = false;
    // Never clobber an active settling release spring when an unrelated tap or
    // vertical scroll loses the horizontal drag arena.
    if (_dragSpringCtrl.isAnimating) return;
    if (_isDragging) {
      _dragDx.value = 0.0;
      if (mounted && !widget.controller.indexIsChanging) {
        widget.controller.offset = 0.0;
      }
      if (mounted) {
        setState(() => _isDragging = false);
      }
    }
  }

  int? _neighborIndexFor(double dx) {
    if (dx < -0.5 && _activeIndex + 1 < widget.children.length) {
      return _activeIndex + 1;
    }
    if (dx > 0.5 && _activeIndex - 1 >= 0) {
      return _activeIndex - 1;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = kReducedMotionGate(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
          _viewportWidth = constraints.maxWidth;
        }
        final width = _viewportWidth;

        final content = ValueListenableBuilder<double>(
          valueListenable: _dragDx,
          builder: (context, dx, _) {
            final dragging = _isDragging || dx.abs() > 0.5;
            final neighbor = dragging ? _neighborIndexFor(dx) : null;

            return ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  for (var i = 0; i < widget.children.length; i++)
                    if (_mountedIndices.contains(i))
                      _buildTabSlot(
                        index: i,
                        width: width,
                        dx: dx,
                        dragging: dragging,
                        neighbor: neighbor,
                        reduced: reduced,
                        curved: _tabClickCurve,
                      ),
                ],
              ),
            );
          },
        );

        if (!_isTouchSwipeActive) {
          return content;
        }

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragDown: _onHorizontalDragDown,
          onHorizontalDragStart: _onHorizontalDragStart,
          onHorizontalDragUpdate: _onHorizontalDragUpdate,
          onHorizontalDragEnd: _onHorizontalDragEnd,
          onHorizontalDragCancel: _onHorizontalDragCancel,
          child: content,
        );
      },
    );
  }

  Widget _buildTabSlot({
    required int index,
    required double width,
    required double dx,
    required bool dragging,
    required int? neighbor,
    required bool reduced,
    required Animation<double> curved,
  }) {
    final isActive = index == _activeIndex;
    final isVisibleNeighbor = dragging && neighbor == index;
    final visible = isActive || isVisibleNeighbor;

    // Keep ONE stable ancestor chain across idle, click-animating, and touch-
    // dragging states so Flutter NEVER unmounts/remounts tab subtrees.
    // Uses compositor-level FadeTransition (zero per-frame RenderOpacity rebuild)
    // and skips opacity layers completely at rest (opacity == 1.0).
    return Offstage(
      key: ValueKey<int>(index),
      offstage: !visible,
      child: TickerMode(
        enabled: isActive,
        child: FadeTransition(
          opacity: (isActive && !dragging && !reduced)
              ? _tabClickOpacity
              : kAlwaysCompleteAnimation,
          child: AnimatedBuilder(
            animation: curved,
            child: RepaintBoundary(child: widget.children[index]),
            builder: (context, child) {
              var slideDx = 0.0;
              if (dragging && visible) {
                slideDx = isActive
                    ? dx
                    : (index > _activeIndex ? dx + width : dx - width);
              } else if (isActive && _tabClickAnim.isAnimating && !reduced) {
                slideDx = (1.0 - curved.value) * 10.0 * _direction;
              }
              return Transform.translate(
                offset: Offset(slideDx, 0),
                child: child,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Subtle staggered reveal for initial visible list items (`32ms` stagger,
/// capped at first 6 cards, `opacity 0 -> 1` + `translateY 10 -> 0`, `220ms kEaseOut`).
///
/// Persists its revealed state into the nearest [PageStorage] bucket so
/// scrolling back up or rebuilding recycled list items NEVER replays the reveal.
class XStaggerReveal extends StatefulWidget {
  const XStaggerReveal({
    super.key,
    required this.index,
    required this.child,
    this.storageKey,
  });

  final int index;
  final Widget child;

  /// Optional explicit identifier inside [PageStorage]; defaults to a key
  /// derived from [index].
  final Object? storageKey;

  @override
  State<XStaggerReveal> createState() => _XStaggerRevealState();
}

class _XStaggerRevealState extends State<XStaggerReveal>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _curved;
  Timer? _delayTimer;
  bool _initialized = false;
  bool _alreadyRevealed = false;

  Object get _effectiveStorageId =>
      widget.storageKey ?? 'x_stagger_reveal_seen_${widget.index}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    if (widget.index >= 6) {
      _alreadyRevealed = true;
      return;
    }

    final bucket = PageStorage.maybeOf(context);
    final seen =
        bucket?.readState(context, identifier: _effectiveStorageId) == true;
    if (seen || kReducedMotionGate(context)) {
      _alreadyRevealed = true;
      bucket?.writeState(context, true, identifier: _effectiveStorageId);
      return;
    }

    bucket?.writeState(context, true, identifier: _effectiveStorageId);
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _controller = ctrl;
    _curved = CurvedAnimation(parent: ctrl, curve: kEaseOut);

    final delay = Duration(milliseconds: widget.index * 32);
    if (delay == Duration.zero) {
      unawaited(ctrl.forward());
    } else {
      _delayTimer = Timer(delay, () {
        if (mounted) {
          unawaited(ctrl.forward());
        }
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _curved?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = _curved;
    if (_alreadyRevealed || curved == null || kReducedMotionGate(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: curved,
      child: widget.child,
      builder: (context, child) {
        final t = curved.value;
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1.0 - t) * 10.0),
            child: child,
          ),
        );
      },
    );
  }
}

/// Zero-`saveLayer` lightweight shimmer pulse (`1100ms easeInOut`) isolated in
/// its own [RepaintBoundary].
///
/// Unlike `ShaderMask` (which allocates a full-viewport offscreen FBO every
/// frame and stalls Linux desktop compositors), this drives a single GPU-cheap
/// [FadeTransition] layer and pauses automatically when off-screen or under
/// [kReducedMotionGate].
class _XShimmerSweep extends StatefulWidget {
  const _XShimmerSweep({required this.child});

  final Widget child;

  @override
  State<_XShimmerSweep> createState() => _XShimmerSweepState();
}

class _XShimmerSweepState extends State<_XShimmerSweep>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _curved;
  Animation<double>? _opacity;

  void _syncController(bool reduced) {
    if (reduced) {
      _curved?.dispose();
      _curved = null;
      _controller?.dispose();
      _controller = null;
      _opacity = null;
      return;
    }
    if (_controller != null) return;
    final ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    final curved = CurvedAnimation(parent: ctrl, curve: Curves.easeInOut);
    _controller = ctrl;
    _curved = curved;
    _opacity = Tween<double>(begin: 0.48, end: 0.96).animate(curved);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController(kReducedMotionGate(context));
  }

  @override
  void dispose() {
    _curved?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = _opacity;
    if (kReducedMotionGate(context) || opacity == null) {
      return RepaintBoundary(child: widget.child);
    }
    return RepaintBoundary(
      child: FadeTransition(
        key: const Key('x_shimmer_pulse'),
        opacity: opacity,
        child: widget.child,
      ),
    );
  }
}

/// Diagonal shimmer skeleton list for feeds while loading.
class XFeedSkeletonList extends StatelessWidget {
  const XFeedSkeletonList({super.key, this.itemCount = 6});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final bone = palette.surfaceElevated;

    return _XShimmerSweep(
      child: ListView.builder(
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          return Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: bone,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _Bone(width: 88, height: 13, color: bone),
                          const SizedBox(width: 8),
                          _Bone(width: 56, height: 13, color: bone),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _Bone(width: double.infinity, height: 15, color: bone),
                      const SizedBox(height: 8),
                      _Bone(width: 220, height: 13, color: bone),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          _Bone(width: 34, height: 12, color: bone),
                          _Bone(width: 26, height: 12, color: bone),
                          _Bone(width: 34, height: 12, color: bone),
                          _Bone(width: 26, height: 12, color: bone),
                          _Bone(width: 22, height: 12, color: bone),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Diagonal shimmer skeleton for `ThreadScreen` replacing raw loading spinners.
class XThreadSkeleton extends StatelessWidget {
  const XThreadSkeleton({super.key, this.replyCount = 3});

  final int replyCount;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final bone = palette.surfaceElevated;

    return _XShimmerSweep(
      child: ListView(
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        children: <Widget>[
          // OP Skeleton Block
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: bone,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        _Bone(width: 108, height: 14, color: bone),
                        const SizedBox(height: 6),
                        _Bone(width: 72, height: 12, color: bone),
                      ],
                    ),
                    const Spacer(),
                    _Bone(width: 64, height: 24, color: bone, radius: 999),
                  ],
                ),
                const SizedBox(height: 16),
                _Bone(width: double.infinity, height: 20, color: bone),
                const SizedBox(height: 8),
                _Bone(width: 240, height: 18, color: bone),
                const SizedBox(height: 16),
                _Bone(width: double.infinity, height: 14, color: bone),
                const SizedBox(height: 8),
                _Bone(width: double.infinity, height: 14, color: bone),
                const SizedBox(height: 8),
                _Bone(width: 260, height: 14, color: bone),
                const SizedBox(height: 16),
                _Bone(
                  width: double.infinity,
                  height: 160,
                  color: bone,
                  radius: 14,
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: <Widget>[
                    _Bone(width: 40, height: 14, color: bone),
                    _Bone(width: 40, height: 14, color: bone),
                    _Bone(width: 40, height: 14, color: bone),
                    _Bone(width: 40, height: 14, color: bone),
                    _Bone(width: 28, height: 14, color: bone),
                  ],
                ),
              ],
            ),
          ),

          // Reply Skeleton Tiles
          for (var i = 0; i < replyCount; i++)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Column(
                    children: <Widget>[
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: bone,
                          shape: BoxShape.circle,
                        ),
                      ),
                      if (i == 0) ...<Widget>[
                        const SizedBox(height: 6),
                        Container(
                          width: 2,
                          height: 34,
                          color: palette.threadLine.withValues(alpha: 0.5),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            _Bone(width: 82, height: 13, color: bone),
                            const SizedBox(width: 8),
                            _Bone(width: 48, height: 12, color: bone),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _Bone(width: double.infinity, height: 13, color: bone),
                        const SizedBox(height: 7),
                        _Bone(
                          width: i.isEven ? 210 : 165,
                          height: 13,
                          color: bone,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: <Widget>[
                            _Bone(width: 30, height: 11, color: bone),
                            const SizedBox(width: 24),
                            _Bone(width: 30, height: 11, color: bone),
                            const SizedBox(width: 24),
                            _Bone(width: 26, height: 11, color: bone),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Bone extends StatelessWidget {
  const _Bone({
    required this.width,
    required this.height,
    required this.color,
    this.radius = 6,
  });

  final double width;
  final double height;
  final Color color;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
