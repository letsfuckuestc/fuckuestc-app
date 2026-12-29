import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

/// Instant desktop keyboard actions dispatched by [XAdaptiveShell].
enum DesktopActionKind { refresh, toggleLike, toggleBookmark, openSelected }

/// Monotonic signal emitted when the user triggers a desktop keyboard action
/// (`R`, `L`, `B`, `Enter`).
@immutable
class DesktopActionSignal {
  const DesktopActionSignal(this.kind, this.seq);

  final DesktopActionKind kind;
  final int seq;
}

/// Shared Riverpod signal consumed by active screens (`FeedScreen`, etc.)
/// to execute 0ms desktop keyboard shortcuts without animations.
final desktopActionSignalProvider = StateProvider<DesktopActionSignal?>((ref) {
  return null;
});
