import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/x_theme.dart';
import 'x_avatar.dart';

const Color _kBannerXBlue = Color(0xFF1D9BF0);

@immutable
class InAppNotificationBanner {
  const InAppNotificationBanner({
    required this.seq,
    required this.title,
    required this.body,
    required this.route,
    this.author = '',
    this.authorId,
    this.unreadCount = 1,
  });

  final int seq;
  final String title;
  final String body;
  final String route;
  final String author;
  final int? authorId;
  final int unreadCount;
}

/// Global interruptible controller for X-style top heads-up message popups.
class InAppNotificationBannerNotifier
    extends StateNotifier<InAppNotificationBanner?> {
  InAppNotificationBannerNotifier() : super(null);

  Timer? _dismissTimer;
  int _seq = 0;

  void show({
    required String title,
    String body = '',
    String route = '/notifications',
    String author = '',
    int? authorId,
    int unreadCount = 1,
    Duration duration = const Duration(seconds: 5),
  }) {
    _dismissTimer?.cancel();
    state = InAppNotificationBanner(
      seq: ++_seq,
      title: title.trim().isEmpty ? '收到新的清水河畔消息' : title.trim(),
      body: body.trim(),
      route: route.trim().startsWith('/') ? route.trim() : '/notifications',
      author: author.trim(),
      authorId: (authorId != null && authorId > 0) ? authorId : null,
      unreadCount: unreadCount,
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

final inAppNotificationBannerProvider = StateNotifierProvider<
    InAppNotificationBannerNotifier, InAppNotificationBanner?>((ref) {
  return InAppNotificationBannerNotifier();
});

/// Interruptible X-style top heads-up notification popup overlay:
/// - Slides in from the top safe-area (`200ms kEaseOut`, `Transform` + `Opacity`)
/// - 1:1 finger-tracked swipe-up dismissal with spring snap-back
/// - Tapping navigates immediately to the notification's target route
/// - Honors `kReducedMotionGate` (opacity-only when reduced)
class XNotificationBannerOverlay extends ConsumerStatefulWidget {
  const XNotificationBannerOverlay({
    super.key,
    required this.child,
    required this.onNavigate,
  });

  final Widget child;
  final ValueChanged<String> onNavigate;

  @override
  ConsumerState<XNotificationBannerOverlay> createState() =>
      _XNotificationBannerOverlayState();
}

class _XNotificationBannerOverlayState
    extends ConsumerState<XNotificationBannerOverlay>
    with SingleTickerProviderStateMixin {
  static const double _kDismissDistance = -32.0;
  static const double _kDismissVelocity = -240.0;

  final ValueNotifier<double> _dragOffsetY = ValueNotifier<double>(0.0);
  late final AnimationController _springCtrl;
  int? _lastSeq;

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
    if (next > 0) {
      _dragOffsetY.value = applyRubberBand(next);
    } else {
      _dragOffsetY.value = next;
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final currentY = _dragOffsetY.value;
    final velocityY = details.velocity.pixelsPerSecond.dy;
    final reduced = kReducedMotionGate(context);

    if (currentY <= _kDismissDistance || velocityY <= _kDismissVelocity) {
      ref.read(inAppNotificationBannerProvider.notifier).dismiss();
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
    final banner = ref.watch(inAppNotificationBannerProvider);
    if (banner != null && banner.seq != _lastSeq) {
      _lastSeq = banner.seq;
      _springCtrl.stop();
      _dragOffsetY.value = 0.0;
    } else if (banner == null && _lastSeq != null) {
      _lastSeq = null;
    }

    final palette = context.xPalette;
    final reduced = kReducedMotionGate(context);
    final duration = reduced ? kFastDuration : kStandardDuration;
    final visible = banner != null;
    final topPad = MediaQuery.paddingOf(context).top + 10;

    return Stack(
      children: <Widget>[
        widget.child,
        Positioned(
          top: topPad,
          left: 14,
          right: 14,
          child: IgnorePointer(
            ignoring: !visible,
            child: Align(
              alignment: Alignment.topCenter,
              child: AnimatedSlide(
                offset: visible || reduced
                    ? Offset.zero
                    : const Offset(0, -0.4),
                duration: duration,
                curve: kEaseOut,
                child: AnimatedOpacity(
                  opacity: visible ? 1.0 : 0.0,
                  duration: duration,
                  curve: kEaseOut,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _dragOffsetY,
                    builder: (context, dragY, child) {
                      final dragFade =
                          (1.0 - ((-dragY).clamp(0.0, 96.0) / 96.0))
                              .clamp(0.15, 1.0);
                      return Transform.translate(
                        offset: Offset(0, dragY),
                        child: Opacity(opacity: dragFade, child: child),
                      );
                    },
                    child: GestureDetector(
                      onVerticalDragStart: _onDragStart,
                      onVerticalDragUpdate: _onDragUpdate,
                      onVerticalDragEnd: _onDragEnd,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Material(
                          key: const Key('in_app_notification_banner'),
                          color: palette.surface,
                          elevation: 8,
                          shadowColor: const Color(0x38000000),
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: banner == null
                                ? null
                                : () {
                                    final target = banner.route;
                                    ref
                                        .read(
                                          inAppNotificationBannerProvider
                                              .notifier,
                                        )
                                        .dismiss();
                                    widget.onNavigate(target);
                                  },
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(
                                12,
                                11,
                                8,
                                11,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: palette.borderStrong,
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: <Widget>[
                                      if (banner != null &&
                                          (banner.authorId != null ||
                                              banner.author.isNotEmpty))
                                        XAvatar(
                                          name: banner.author.isNotEmpty
                                              ? banner.author
                                              : '河畔',
                                          authorId: banner.authorId,
                                          size: 36,
                                        )
                                      else
                                        Container(
                                          width: 36,
                                          height: 36,
                                          decoration: BoxDecoration(
                                            color: _kBannerXBlue.withValues(
                                              alpha: 0.14,
                                            ),
                                            shape: BoxShape.circle,
                                          ),
                                          alignment: Alignment.center,
                                          child: const Icon(
                                            Icons.notifications_active_rounded,
                                            size: 19,
                                            color: _kBannerXBlue,
                                          ),
                                        ),
                                      Positioned(
                                        right: -1,
                                        top: -1,
                                        child: Container(
                                          width: 10,
                                          height: 10,
                                          decoration: BoxDecoration(
                                            color: _kBannerXBlue,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: palette.surface,
                                              width: 1.6,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          banner?.title ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                            color: palette.inkPrimary,
                                          ),
                                        ),
                                        if ((banner?.body ?? '')
                                            .isNotEmpty) ...<Widget>[
                                          const SizedBox(height: 2),
                                          Text(
                                            banner!.body,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              height: 1.38,
                                              color: palette.inkSecondary,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  Semantics(
                                    button: true,
                                    label: '关闭提醒',
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(999),
                                      onTap: () => ref
                                          .read(
                                            inAppNotificationBannerProvider
                                                .notifier,
                                          )
                                          .dismiss(),
                                      child: Padding(
                                        padding: const EdgeInsets.all(6),
                                        child: Icon(
                                          Icons.close_rounded,
                                          size: 17,
                                          color: palette.inkTertiary,
                                        ),
                                      ),
                                    ),
                                  ),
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
        ),
      ],
    );
  }
}
