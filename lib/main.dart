import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/core.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Cap decoded in-memory image cache to prevent OOM on low-RAM Android while
  // giving desktop ample headroom for smooth scrolling.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 400;
  imageCache.maximumSizeBytes =
      (!kIsWeb && Platform.isAndroid) ? (80 << 20) : (160 << 20);

  LocalStore store;
  try {
    store = await FileLocalStore.openDefault();
  } catch (_) {
    store = MemoryLocalStore();
  }

  final avatarNegativeCache = AvatarNegativeCache();
  try {
    await avatarNegativeCache.initialize();
  } catch (_) {
    // Degrades cleanly to in-memory negative cache if support dir is unavailable.
  }

  // Load bundled offline Qingshuihepan emoji catalog once at startup.
  try {
    await BundledEmojiRegistry.instance.ensureLoaded();
  } catch (_) {
    // Best-effort offline bundle init.
  }

  runApp(
    ProviderScope(
      overrides: <Override>[
        localStoreProvider.overrideWithValue(store),
        avatarNegativeCacheProvider.overrideWithValue(avatarNegativeCache),
      ],
      child: const _MediaCacheMaintenanceHost(
        child: FuckUestcApp(enableAutoUpdateCheck: true),
      ),
    ),
  );
}

/// Performs non-blocking startup warm-up (`/avatar/default`) and a single
/// 8-second delayed orphan disk GC to clean up any leaked cache files.
class _MediaCacheMaintenanceHost extends ConsumerStatefulWidget {
  const _MediaCacheMaintenanceHost({required this.child});

  final Widget child;

  @override
  ConsumerState<_MediaCacheMaintenanceHost> createState() =>
      _MediaCacheMaintenanceHostState();
}

class _MediaCacheMaintenanceHostState
    extends ConsumerState<_MediaCacheMaintenanceHost> {
  Timer? _gcTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(avatarPreheaterProvider).preheatDefaultAvatar());
    });
    _gcTimer = Timer(const Duration(seconds: 8), _runStartupMaintenance);
  }

  Future<void> _runStartupMaintenance() async {
    if (!mounted) return;
    try {
      await ref.read(avatarCacheManagerProvider).runOrphanGc();
      await ref.read(mediaCacheManagerProvider).runOrphanGc();
    } catch (_) {
      // Best-effort background cleanup.
    }
  }

  @override
  void dispose() {
    _gcTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
