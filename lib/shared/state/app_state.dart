import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/core.dart';
import '../utils/sample_data.dart';

/// Direct Qingshuihepan connection health status used for status dots:
/// - [connectedMatched]: green (device-local direct IP, matched UID)
/// - [cloudRelayReady]: accent blue (server has bound account & valid/saved credentials)
/// - [connectedWarning]: amber (UID mismatch or unbound direct session)
/// - [disconnected]: red (neither local direct nor server binding ready)
enum HepanHealthStatus {
  connectedMatched,
  cloudRelayReady,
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
    this.oauthCallbackBusy = false,
    this.oauthCallbackError,
  });

  final bool initialized;
  final bool isLoading;
  final bool isAuthenticated;
  final bool isDemoMode;
  final AppBootstrap? bootstrap;
  final HepanDirectSession? hepanSession;
  final String? errorMessage;
  final bool oauthCallbackBusy;
  final String? oauthCallbackError;

  bool get canBrowse => isAuthenticated || isDemoMode;

  BbsBindingInfo? get bbsBinding => bootstrap?.bbsBinding;
  int? get boundBbsUid => bootstrap?.bbsBinding?.bbsUid;
  String get boundBbsUsername => bootstrap?.bbsBinding?.bbsUsername ?? '';
  bool get hasServerHepanFallback =>
      isAuthenticated && (bootstrap?.bbsBinding?.hasServerSession ?? false);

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
      if (hasServerHepanFallback) {
        return HepanHealthStatus.cloudRelayReady;
      }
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
    bool? oauthCallbackBusy,
    String? oauthCallbackError,
    bool clearOAuthCallbackError = false,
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
      oauthCallbackBusy: oauthCallbackBusy ?? this.oauthCallbackBusy,
      oauthCallbackError: clearOAuthCallbackError
          ? null
          : (oauthCallbackError ?? this.oauthCallbackError),
    );
  }
}

class AuthSessionNotifier extends StateNotifier<AuthSessionState> {
  AuthSessionNotifier(this._ref) : super(const AuthSessionState()) {
    unawaited(hydrate());
  }

  final Ref _ref;
  String? _lastHandledOAuthCallback;

  /// Exchanges an Android Custom Tabs OAuth deep-link callback URI
  /// (`com.fuckuestc.app://oauth/callback?code=...&state=...`) using the
  /// PKCE verifier persisted in [SecureVault] before launching the browser.
  ///
  /// Idempotent against duplicate intents and safe even when Android recreates
  /// the Activity while Custom Tabs is in the foreground.
  Future<bool> completeOAuthCallbackUri(Uri uri) async {
    final raw = uri.toString();
    if (_lastHandledOAuthCallback == raw || state.oauthCallbackBusy) {
      return false;
    }
    final hasParams = uri.queryParameters.containsKey('code') ||
        uri.queryParameters.containsKey('error');
    if (!hasParams) return false;

    final vault = _ref.read(secureVaultProvider);
    final pending = await vault.readPendingOAuthPkce();
    if (pending == null) {
      if (!mounted) return false;
      state = state.copyWith(
        oauthCallbackBusy: false,
        oauthCallbackError: '登录授权已过期，请重新点击「使用浏览器安全登录」。',
      );
      return false;
    }

    _lastHandledOAuthCallback = raw;
    if (mounted) {
      state = state.copyWith(
        oauthCallbackBusy: true,
        clearOAuthCallbackError: true,
      );
    }

    try {
      final oauth = _ref.read(oauthServiceProvider);
      final parsed = oauth.parseAuthorizationCallback(
        uri,
        expectedState: pending.state,
      );
      await oauth.exchangeAuthorizationCode(
        code: parsed.code,
        redirectUri: pending.redirectUri.isNotEmpty
            ? pending.redirectUri
            : _ref.read(appConfigProvider).oauthRedirectUri,
        codeVerifier: pending.codeVerifier,
      );
      await vault.clearPendingOAuthPkce();
      if (!mounted) return true;
      state = state.copyWith(
        oauthCallbackBusy: false,
        clearOAuthCallbackError: true,
      );
      await onOAuthCompleted();
      return true;
    } on OAuthException catch (err) {
      await vault.clearPendingOAuthPkce();
      if (mounted) {
        state = state.copyWith(
          oauthCallbackBusy: false,
          oauthCallbackError: err.message,
        );
      }
      return false;
    } catch (_) {
      if (mounted) {
        state = state.copyWith(
          oauthCallbackBusy: false,
          oauthCallbackError: '处理 OAuth 回调失败，请重试或改用设备码登录。',
        );
      }
      return false;
    }
  }

  void clearOAuthCallbackError() {
    if (state.oauthCallbackError != null) {
      state = state.copyWith(clearOAuthCallbackError: true);
    }
  }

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

  /// Optimistically updates the server-side cloud Hepan binding inside the
  /// cached [AppBootstrap] before/alongside [refreshBootstrap].
  void updateBootstrapBinding(BbsBindingInfo? binding) {
    final boot = state.bootstrap;
    if (boot == null) return;
    state = state.copyWith(
      bootstrap: boot.copyWith(
        bbsBinding: binding,
        clearBbsBinding: binding == null,
      ),
    );
  }

  /// Optimistically updates the signed-in [AppUser] (username / avatarUrl)
  /// inside the cached [AppBootstrap] before/alongside [refreshBootstrap].
  void updateBootstrapUser(AppUser user) {
    final boot = state.bootstrap;
    if (boot == null) return;
    state = state.copyWith(bootstrap: boot.copyWith(user: user));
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
    try {
      await _ref.read(avatarNegativeCacheProvider).clearAll();
    } catch (_) {
      // Safe fallback in isolated test containers.
    }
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

/// Convenience selector for the signed-in user summary inside [authSessionProvider].
final currentUserProvider = Provider<AppUser?>((ref) {
  return ref.watch(authSessionProvider.select((s) => s.bootstrap?.user));
});

/// Lightweight storage interface for local [ReadingPreferences].
abstract interface class ReadingPreferencesStore {
  Future<ReadingPreferences> read();
  Future<void> write(ReadingPreferences prefs);
}

/// Pure in-memory store for headless tests and web fallback.
class MemoryReadingPreferencesStore implements ReadingPreferencesStore {
  ReadingPreferences _prefs = const ReadingPreferences();

  @override
  Future<ReadingPreferences> read() async => _prefs;

  @override
  Future<void> write(ReadingPreferences prefs) async {
    _prefs = prefs;
  }
}

/// Atomic JSON file-backed store for [ReadingPreferences] inside
/// `getApplicationSupportDirectory()/reading_prefs_v1.json`.
class FileReadingPreferencesStore implements ReadingPreferencesStore {
  FileReadingPreferencesStore({File? file}) : _fileOverride = file;

  final File? _fileOverride;
  Future<void> _writeChain = Future<void>.value();

  Future<File> _resolveFile() async {
    if (_fileOverride != null) return _fileOverride;
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    return File(p.join(dir.path, 'reading_prefs_v1.json'));
  }

  @override
  Future<ReadingPreferences> read() async {
    try {
      final file = await _resolveFile();
      if (!await file.exists()) return const ReadingPreferences();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return const ReadingPreferences();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return ReadingPreferences.fromJson(decoded);
      }
      if (decoded is Map) {
        return ReadingPreferences.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (_) {
      // Fail-safe recovery on missing/corrupt local preferences file.
    }
    return const ReadingPreferences();
  }

  @override
  Future<void> write(ReadingPreferences prefs) {
    final encoded = jsonEncode(prefs.toJson());
    _writeChain = _writeChain.then((_) async {
      try {
        final file = await _resolveFile();
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(encoded, flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        // Non-fatal local persistence error.
      }
    });
    return _writeChain;
  }
}

final readingPreferencesStoreProvider = Provider<ReadingPreferencesStore>((ref) {
  if (kIsWeb || Platform.environment['FLUTTER_TEST'] == 'true') {
    return MemoryReadingPreferencesStore();
  }
  return FileReadingPreferencesStore();
});

class ReadingPreferencesNotifier extends StateNotifier<ReadingPreferences> {
  ReadingPreferencesNotifier(this._store) : super(const ReadingPreferences()) {
    _hydrateFuture = _hydrate();
    unawaited(_hydrateFuture);
  }

  final ReadingPreferencesStore _store;
  late final Future<ReadingPreferences> _hydrateFuture;
  bool _hasLocalUpdate = false;

  /// Resolves once persisted preferences have been loaded (or immediately if
  /// updated in this session).
  Future<ReadingPreferences> ensureLoaded() async {
    if (_hasLocalUpdate) return state;
    await _hydrateFuture;
    return state;
  }

  Future<ReadingPreferences> _hydrate() async {
    final loaded = await _store.read();
    if (mounted && !_hasLocalUpdate) {
      state = loaded;
    }
    return state;
  }

  Future<void> setFontScale(double scale) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(fontScale: scale);
    state = next;
    await _store.write(next);
  }

  Future<void> setCardDensity(CardDensity density) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(cardDensity: density);
    state = next;
    await _store.write(next);
  }

  Future<void> setPostsPerPage(int postsPerPage) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(postsPerPage: postsPerPage);
    state = next;
    await _store.write(next);
  }

  Future<void> setSiteIcon(XSiteIcon icon) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(siteIconStyle: icon.slug);
    state = next;
    await _store.write(next);
  }

  Future<void> setShowRecommendationReason(bool show) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(showRecommendationReason: show);
    state = next;
    await _store.write(next);
  }

  Future<void> resetDefaults() async {
    _hasLocalUpdate = true;
    const next = ReadingPreferences();
    state = next;
    await _store.write(next);
  }
}

/// Persisted local reading ergonomics (font scale, card density, posts/page).
final readingPreferencesProvider =
    StateNotifierProvider<ReadingPreferencesNotifier, ReadingPreferences>((ref) {
  return ReadingPreferencesNotifier(ref.watch(readingPreferencesStoreProvider));
});

/// Currently selected brand / site icon (matches the 9 official Web site icons).
final siteIconProvider = Provider<XSiteIcon>((ref) {
  final slug = ref.watch(
    readingPreferencesProvider.select((p) => p.siteIconStyle),
  );
  return XSiteIcon.fromSlug(slug);
});

/// Whether to show recommendation source labels (e.g. "常看版块") above cards.
final showRecommendationReasonProvider = Provider<bool>((ref) {
  return ref.watch(
    readingPreferencesProvider.select((p) => p.showRecommendationReason),
  );
});

/// Synchronized scroll-collapse notifier for mobile Top AppBar/TabBar and
/// Bottom Navigation Bar (`true` = collapsed while scrolling down).
final mobileChromeHiddenProvider = Provider<ValueNotifier<bool>>((ref) {
  final notifier = ValueNotifier<bool>(false);
  ref.onDispose(notifier.dispose);
  return notifier;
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
  final isAuthenticated = ref.watch(
    authSessionProvider.select((s) => s.isAuthenticated),
  );
  if (!isAuthenticated) {
    return <String, String>{
      'User-Agent': ref.read(appConfigProvider).userAgent,
    };
  }
  return ref.read(fuckUestcClientProvider).buildMediaAuthHeaders();
});

/// Hotlist provider keyed by window (`now`, `24h`, `7d`).
final hotlistProvider =
    FutureProvider.family<List<HotThreadItem>, String>((ref, window) async {
  final (isAuthenticated, isDemoMode) = ref.watch(
    authSessionProvider.select((s) => (s.isAuthenticated, s.isDemoMode)),
  );
  if (isDemoMode) {
    return DemoFixtures.hotlist;
  }
  if (!isAuthenticated) {
    return const <HotThreadItem>[];
  }
  return ref.read(fuckUestcClientProvider).fetchHotlist(window: window);
});

/// Forums directory provider.
final forumsDirectoryProvider = FutureProvider<List<ForumItem>>((ref) async {
  final (isAuthenticated, isDemoMode) = ref.watch(
    authSessionProvider.select((s) => (s.isAuthenticated, s.isDemoMode)),
  );
  if (isDemoMode) {
    return DemoFixtures.forums;
  }
  if (!isAuthenticated) {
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
