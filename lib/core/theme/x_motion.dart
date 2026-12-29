import 'package:flutter/widgets.dart';

/// Emil Kowalski `/animate` & `/gestures` motion tokens for FuckUESTC X UI.
///
/// Key engineering rules:
/// - Keyboard shortcuts (100+/day): ZERO animation, instant switch.
/// - Frequent taps (like/dislike/bookmark/tab): 120ms ease-out press (`0.94 -> 1.0`).
/// - Small popovers / menus: 160ms, entering from `scale(0.95) + opacity: 0` (NEVER `scale(0)`).
/// - Drawers / sheets / lightbox: 220-280ms (`kEaseDrawer`) or physics spring seeded
///   from finger release velocity (`kReleaseSpring`).
/// - Track phase: 1:1 finger tracking with zero lag and `kRubberBandFactor = 0.2`.

const Duration kPressDuration = Duration(milliseconds: 120);
const Duration kHoverDuration = Duration(milliseconds: 140);
const Duration kFastDuration = Duration(milliseconds: 160);
const Duration kStandardDuration = Duration(milliseconds: 220);
const Duration kDrawerDuration = Duration(milliseconds: 280);

/// Strong ease-out curve for crisp, interruptible UI transitions.
const Curve kEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

/// iOS-like sheet / edge-drawer curve for full-width/height overlays.
const Curve kEaseDrawer = Cubic(0.32, 0.72, 0.0, 1.0);

/// Release physics spring for gesture-driven sheets & lightbox (~0.15-0.2 bounce).
const SpringDescription kReleaseSpring = SpringDescription(
  mass: 1.0,
  stiffness: 360.0,
  damping: 28.0,
);

/// Critically damped spring (bounce = 0) for button-triggered dismissal or
/// reduced-motion mode.
const SpringDescription kCriticalSpring = SpringDescription(
  mass: 1.0,
  stiffness: 420.0,
  damping: 41.0,
);

/// Tactile press-down scale for action buttons.
const double kPressScale = 0.94;

/// Initial entry scale for menus, popovers, and dialogs (never `0.0`).
const double kModalEntryScale = 0.95;

/// Overscroll rubber-band damping factor during active touch drag.
const double kRubberBandFactor = 0.2;

/// Fraction of travel required to dismiss a sheet or lightbox on slow release.
const double kDismissFractionThreshold = 0.40;

/// Minimum fling velocity (px/s) that dismisses a sheet or lightbox regardless
/// of travel distance.
const double kDismissVelocityThreshold = 700.0;

/// Returns `true` when the user or OS requests reduced motion.
///
/// When true, keep color/opacity state feedback and 1:1 finger tracking, but
/// suppress displacement animations, bounce, and scale choreography.
bool kReducedMotionGate(BuildContext context) {
  final disableAnimations = MediaQuery.maybeDisableAnimationsOf(context);
  if (disableAnimations == true) return true;
  final accessibleNavigation = MediaQuery.maybeAccessibleNavigationOf(context);
  return accessibleNavigation == true;
}

/// Resolves a transition duration gated by [kReducedMotionGate].
Duration xMotionDuration(
  BuildContext context,
  Duration normal, {
  Duration reduced = Duration.zero,
}) {
  return kReducedMotionGate(context) ? reduced : normal;
}

/// Applies smooth rubber-band resistance beyond scroll/sheet bounds.
double applyRubberBand(
  double overscroll, {
  double factor = kRubberBandFactor,
}) {
  if (overscroll == 0) return 0;
  return overscroll * factor;
}

/// Decides whether a gesture-driven overlay should dismiss on finger release.
bool shouldDismissGesture({
  required double progress,
  required double velocityPxPerSec,
  double distanceThreshold = kDismissFractionThreshold,
  double velocityThreshold = kDismissVelocityThreshold,
}) {
  return progress >= distanceThreshold ||
      velocityPxPerSec >= velocityThreshold;
}
