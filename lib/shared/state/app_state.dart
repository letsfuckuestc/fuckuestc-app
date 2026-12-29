import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../utils/sample_data.dart';

/// Direct Qingshuihepan connection health status used for status dots
/// (green = matched/healthy, amber = mismatch or unbound, red = disconnected).
enum HepanHealthStatus {
  connectedMatched,
  connectedWarning,
  disconnected,
}

/// Global authentication & dual-account session state.
@immutable
class AuthSessionState {
  const AuthSessionState({
    this.initialized = false,
    this.isLoading = false,
    this.isAuthenticated = false,
    this.isDemoMode = false,
    this.bootstrap,
    this.hepanSession,
    this.errorMessage,
  });

  final bool initialized;
  final bool isLoading;
  final bool isAuthenticated;
  final bool isDemoMode;
  final AppBootstrap? bootstrap;
  final HepanDirectSession? hepanSession;
  final String? errorMessage;

  bool get canBrowse => isAuthenticated || isDemoMode;

  int? get boundBbsUid => bootstrap?.bbsBinding?.bbsUid;
  String get boundBbsUsername => bootstrap?.bbsBinding?.bbsUsername ?? '';

  AccountMatchResult? get accountMatch {
    final direct = hepanSession;
    if (direct == null || !direct.isValid) return null;
    return HepanAuthService.checkAccountMatch(
      directUid: direct.bbsUid,
      directUsername: direct.bbsUsername,
      boundUid: boundBbsUid,
      boundUsername: boundBbsUsername,
    );
  }

  HepanHealthStatus get hepanHealth {
    final direct = hepanSession;
    if (direct == null || !direct.isValid) {
      return HepanHealthStatus.disconnected;
    }
    final match = accountMatch;
    if (match != null && match.isMismatch) {
      return HepanHealthStatus.connectedWarning;
    }
    if (match != null && match.status == AccountMatchStatus.unbound) {
      return HepanHealthStatus.connectedWarning;
    }
    return HepanHealthStatus.connectedMatched;
  }

  AuthSessionState copyWith({
    bool? initialized,
    bool? isLoading,
    bool? isAuthenticated,
    bool? isDemoMode,
    AppBootstrap? bootstrap,
    bool clearBootstrap = false,
    HepanDirectSession? hepanSession,
    bool clearHepanSession = false,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuthSessionState(
      initialized: initialized ?? this.initialized,
      isLoading: isLoading ?? this.isLoading,
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      isDemoMode: isDemoMode ?? this.isDemoMode,
      bootstrap: clearBootstrap ? null : (bootstrap ?? this.bootstrap),
      hepanSession:
          clearHepanSession ? null : (hepanSession ?? this.hepanSession),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AuthSessionNotifier extends StateNotifier<AuthSessionState> {
  AuthSessionNotifier(this._ref) : super(const AuthSessionState()) {
    unawaited(hydrate());
  }

  final Ref _ref;

  Future<void> hydrate() async {
    state = state.copyWith(isLoading: true, clearError: true);
    final vault = _ref.read(secureVaultProvider);
    final tokens = await vault.readOAuthTokens();
    final hepan = await vault.readHepanSession();

    if (tokens == null || tokens.accessToken.trim().isEmpty) {
      if (!mounted) return;
      state = state.copyWith(
        initialized: true,
        isLoading: false,
        isAuthenticated: false,
        hepanSession: hepan,
        clearHepanSession: hepan == null,
      );
      return;
    }

    if (!mounted) return;
    state = state.copyWith(
      initialized: true,
      isAuthenticated: true,
      isDemoMode: false,
      hepanSession: hepan,
      clearHepanSession: hepan == null,
    );
    await refreshBootstrap();
  }

  Future<void> refreshBootstrap() async {
    if (state.isDemoMode) {
      state = state.copyWith(
        initialized: true,
        isLoading: false,
        bootstrap: DemoFixtures.bootstrap,
      );
      return;
    }
    if (!state.isAuthenticated) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final boot = await _ref.read(fuckUestcClientProvider).fetchBootstrap();
      if (!mounted) return;
      state = state.copyWith(
        initialized: true,
        isLoading: false,
        bootstrap: boot,
      );
      unawaited(_ref.read(reactionSyncWorkerProvider).drainOnce());
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      if (err.isUnauthorized) {
        await _ref.read(oauthServiceProvider).signOut();
        final store = _ref.read(localStoreProvider);
        await store.clearPendingReactionSyncs();
        await store.clearCaches();
        _ref.read(hepanDirectClientProvider).clearLiveCache();
        if (!mounted) return;
        state = state.copyWith(
          initialized: true,
          isLoading: false,
          isAuthenticated: false,
          clearBootstrap: true,
          errorMessage: '登录会话已过期，请重新登录。',
        );
      } else {
        state = state.copyWith(
          initialized: true,
          isLoading: false,
          errorMessage: err.message,
        );
      }
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(
        initialized: true,
        isLoading: false,
      );
    }
  }

  Future<void> onOAuthCompleted() async {
    final hepan = await _ref.read(secureVaultProvider).readHepanSession();
    if (!mounted) return;
    state = state.copyWith(
      initialized: true,
      isAuthenticated: true,
      isDemoMode: false,
      hepanSession: hepan,
      clearHepanSession: hepan == null,
      clearError: true,
    );
    await refreshBootstrap();
  }

  void enterDemoMode() {
    state = state.copyWith(
      initialized: true,
      isLoading: false,
      isAuthenticated: false,
      isDemoMode: true,
      bootstrap: DemoFixtures.bootstrap,
      clearError: true,
    );
  }

  void setHepanSession(HepanDirectSession? session) {
    state = state.copyWith(
      hepanSession: session,
      clearHepanSession: session == null,
    );
  }

  Future<void> refreshHepanSession() async {
    final session = await _ref.read(secureVaultProvider).readHepanSession();
    if (!mounted) return;
    setHepanSession(session);
  }

  Future<void> disconnectHepan() async {
    await _ref.read(hepanAuthServiceProvider).disconnect();
    _ref.read(hepanDirectClientProvider).clearLiveCache();
    if (!mounted) return;
    state = state.copyWith(clearHepanSession: true);
  }

  Future<void> signOutFuckuestc() async {
    await _ref.read(oauthServiceProvider).signOut();
    final store = _ref.read(localStoreProvider);
    await store.clearPendingReactionSyncs();
    await store.clearCaches();
    _ref.read(hepanDirectClientProvider).clearLiveCache();
    if (!mounted) return;
    state = state.copyWith(
      isAuthenticated: false,
      isDemoMode: false,
      clearBootstrap: true,
      clearError: true,
    );
  }
}

final authSessionProvider =
    StateNotifierProvider<AuthSessionNotifier, AuthSessionState>((ref) {
  return AuthSessionNotifier(ref);
});

/// Controls whether network images attempt remote fetches (automatically
/// disabled inside headless `flutter test` unless explicitly overridden).
final xNetworkImagesEnabledProvider = Provider<bool>((ref) {
  if (kIsWeb) return true;
  return Platform.environment['FLUTTER_TEST'] != 'true';
});

/// Authenticated headers for `/avatar/*`, `/attachment-preview/*`, `/attachment/*`.
final mediaAuthHeadersProvider =
    FutureProvider<Map<String, String>>((ref) async {
  final session = ref.watch(authSessionProvider);
  if (!session.isAuthenticated) {
    return <String, String>{
      'User-Agent': ref.read(appConfigProvider).userAgent,
    };
  }
  return ref.read(fuckUestcClientProvider).buildMediaAuthHeaders();
});

/// Hotlist provider keyed by window (`now`, `24h`, `7d`).
final hotlistProvider =
    FutureProvider.family<List<HotThreadItem>, String>((ref, window) async {
  final session = ref.watch(authSessionProvider);
  if (session.isDemoMode) {
    return DemoFixtures.hotlist;
  }
  if (!session.isAuthenticated) {
    return const <HotThreadItem>[];
  }
  return ref.read(fuckUestcClientProvider).fetchHotlist(window: window);
});

/// Forums directory provider.
final forumsDirectoryProvider = FutureProvider<List<ForumItem>>((ref) async {
  final session = ref.watch(authSessionProvider);
  if (session.isDemoMode) {
    return DemoFixtures.forums;
  }
  if (!session.isAuthenticated) {
    return const <ForumItem>[];
  }
  return ref.read(fuckUestcClientProvider).fetchForums();
});

/// Zero-animation desktop keyboard navigation event (`J` = +1, `K` = -1).
@immutable
class KeyboardNavSignal {
  const KeyboardNavSignal({required this.delta, required this.seq});

  final int delta;
  final int seq;
}

final keyboardNavSignalProvider = StateProvider<KeyboardNavSignal?>((ref) {
  return null;
});

/// Monotonic counter incremented when desktop user presses `/` to focus search.
final focusSearchSignalProvider = StateProvider<int>((ref) => 0);
