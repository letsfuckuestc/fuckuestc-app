import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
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
    this.hepanVaultState = HepanDirectVaultState.empty,
    this.hasSavedMainPassword = false,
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
  final HepanDirectVaultState hepanVaultState;
  final bool hasSavedMainPassword;
  final String? errorMessage;
  final bool oauthCallbackBusy;
  final String? oauthCallbackError;

  bool get canBrowse => isAuthenticated || isDemoMode;

  BbsBindingInfo? get bbsBinding => bootstrap?.bbsBinding;
  List<BbsBindingInfo> get bbsBindings =>
      bootstrap?.effectiveBindings ?? const <BbsBindingInfo>[];
  List<HepanDirectAccountEntry> get hepanDirectAccounts =>
      hepanVaultState.orderedEntries;
  int? get boundBbsUid => bootstrap?.bbsBinding?.bbsUid;
  String get boundBbsUsername => bootstrap?.bbsBinding?.bbsUsername ?? '';
  bool get hasServerHepanFallback =>
      isAuthenticated && (bootstrap?.bbsBinding?.hasServerSession ?? false);

  /// Distinct Hepan UIDs known across both cloud bindings and local direct sessions.
  int get totalDistinctHepanAccounts {
    final uids = <int>{};
    for (final b in bbsBindings) {
      if (b.bbsUid > 0) uids.add(b.bbsUid);
    }
    for (final d in hepanDirectAccounts) {
      if (d.bbsUid > 0) uids.add(d.bbsUid);
    }
    return uids.length;
  }

  bool get hasMultipleHepanAccounts => totalDistinctHepanAccounts > 1;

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
    HepanDirectVaultState? hepanVaultState,
    bool? hasSavedMainPassword,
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
      hepanVaultState: hepanVaultState ?? this.hepanVaultState,
      hasSavedMainPassword: hasSavedMainPassword ?? this.hasSavedMainPassword,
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
  bool _oauthCallbackLocked = false;
  int _sessionGen = 0;
  int _bootstrapReqSeq = 0;
  final Set<Timer> _hydrateTimers = <Timer>{};

  @override
  void dispose() {
    for (final t in _hydrateTimers) {
      t.cancel();
    }
    _hydrateTimers.clear();
    super.dispose();
  }

  Future<T> _boundedVaultRead<T>(
    Future<T> future, {
    Duration timeout = const Duration(seconds: 10),
  }) {
    final completer = Completer<T>();
    late final Timer timer;
    timer = Timer(timeout, () {
      _hydrateTimers.remove(timer);
      if (!completer.isCompleted) {
        completer.completeError(TimeoutException('Vault read timed out'));
      }
    });
    _hydrateTimers.add(timer);
    future.then(
      (value) {
        timer.cancel();
        _hydrateTimers.remove(timer);
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object err, StackTrace st) {
        timer.cancel();
        _hydrateTimers.remove(timer);
        if (!completer.isCompleted) completer.completeError(err, st);
      },
    );
    return completer.future;
  }

  /// Exchanges an Android Custom Tabs OAuth deep-link callback URI
  /// (`com.fuckuestc.app://oauth/callback?code=...&state=...`) using the
  /// PKCE verifier persisted in [SecureVault] before launching the browser.
  ///
  /// Idempotent against duplicate intents and safe even when Android recreates
  /// the Activity while Custom Tabs is in the foreground.
  Future<bool> completeOAuthCallbackUri(Uri uri) async {
    final raw = uri.toString();
    if (_oauthCallbackLocked ||
        _lastHandledOAuthCallback == raw ||
        state.oauthCallbackBusy) {
      return false;
    }
    final hasParams = uri.queryParameters.containsKey('code') ||
        uri.queryParameters.containsKey('error');
    if (!hasParams) return false;

    // Lock synchronously BEFORE the first `await` so duplicate intents can
    // never race past the busy guard while PKCE state is being read.
    _oauthCallbackLocked = true;
    try {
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
      if (err.code != 'STATE_MISMATCH') {
        await _ref.read(secureVaultProvider).clearPendingOAuthPkce();
      }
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
    } finally {
      _oauthCallbackLocked = false;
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
    OAuthTokens? tokens;
    MainAccountCredentials? savedMainCreds;
    var hepanVault = HepanDirectVaultState.empty;
    String? vaultWarning;

    // Guard OS keyring reads independently with bounded timeout so a locked
    // Linux keyring or transient platform-channel error never freezes startup
    // or destroys stored credentials.
    try {
      tokens = await _boundedVaultRead(vault.readOAuthTokens());
    } catch (_) {
      vaultWarning = '系统密钥环暂不可用，请解锁后重试或重新登录。';
    }
    try {
      savedMainCreds = await _boundedVaultRead<MainAccountCredentials?>(
        vault.readMainAccountCreds(),
      );
    } catch (_) {}
    try {
      hepanVault = await _boundedVaultRead(vault.readHepanVaultState());
    } catch (_) {
      // Non-fatal: keep browsing even if direct session read failed.
    }
    final hepan = hepanVault.activeSession;

    if ((tokens == null || tokens.accessToken.trim().isEmpty) &&
        savedMainCreds != null &&
        savedMainCreds.isValid) {
      tokens = await _ref
          .read(oauthServiceProvider)
          .tryAutoLoginFromSavedCredentials();
      try {
        savedMainCreds = await _boundedVaultRead<MainAccountCredentials?>(
          vault.readMainAccountCreds(),
        );
      } catch (_) {}
    }

    if (tokens == null || tokens.accessToken.trim().isEmpty) {
      if (!mounted) return;
      state = state.copyWith(
        initialized: true,
        isLoading: false,
        isAuthenticated: false,
        hepanSession: hepan,
        clearHepanSession: hepan == null,
        hepanVaultState: hepanVault,
        hasSavedMainPassword: savedMainCreds?.isValid ?? false,
        errorMessage: vaultWarning,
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
      hepanVaultState: hepanVault,
      hasSavedMainPassword: savedMainCreds?.isValid ?? false,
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
    final gen = _sessionGen;
    final reqSeq = ++_bootstrapReqSeq;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final boot = await _ref.read(fuckUestcClientProvider).fetchBootstrap();
      if (!mounted || gen != _sessionGen || reqSeq != _bootstrapReqSeq) return;
      state = state.copyWith(
        initialized: true,
        isLoading: false,
        bootstrap: boot,
      );
      final worker = _ref.read(reactionSyncWorkerProvider);
      worker.setActiveIdentity(
        userId: boot.user.id,
        boundBbsUid: boot.bbsBinding?.bbsUid,
      );
      worker.startPeriodic();
      unawaited(worker.drainOnce());
    } on FuckUestcApiException catch (err) {
      if (!mounted || gen != _sessionGen || reqSeq != _bootstrapReqSeq) return;
      if (err.isUnauthorized) {
        _sessionGen++;
        _ref.read(reactionSyncWorkerProvider).stop();
        await _ref.read(oauthServiceProvider).signOut();
        await _ref.read(hepanAuthServiceProvider).disconnect();
        final store = _ref.read(localStoreProvider);
        await store.clearPendingReactionSyncs();
        await store.clearCaches();
        _ref.read(hepanDirectClientProvider).clearLiveCache();
        try {
          await clearAllMediaCaches(_ref);
        } catch (_) {
          // Safe fallback in isolated test containers.
        }
        if (!mounted) return;
        state = state.copyWith(
          initialized: true,
          isLoading: false,
          isAuthenticated: false,
          clearBootstrap: true,
          clearHepanSession: true,
          hepanVaultState: HepanDirectVaultState.empty,
          hasSavedMainPassword: false,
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
      if (!mounted || gen != _sessionGen || reqSeq != _bootstrapReqSeq) return;
      state = state.copyWith(
        initialized: true,
        isLoading: false,
      );
    }
  }

  Future<void> onOAuthCompleted() async {
    _sessionGen++;
    final vault = _ref.read(secureVaultProvider);
    final hepanVault = await vault.readHepanVaultState();
    final mainCreds = await vault.readMainAccountCreds();
    if (!mounted) return;
    state = state.copyWith(
      initialized: true,
      isAuthenticated: true,
      isDemoMode: false,
      hepanSession: hepanVault.activeSession,
      clearHepanSession: hepanVault.activeSession == null,
      hepanVaultState: hepanVault,
      hasSavedMainPassword: mainCreds?.isValid ?? false,
      clearError: true,
    );
    await refreshBootstrap();
  }

  /// Signs in to FuckUESTC directly with username & password (`grant_type=password`),
  /// optionally saving encrypted credentials locally for silent auto-relogin.
  Future<void> loginWithPassword({
    required String username,
    required String password,
    bool savePasswordLocally = false,
  }) async {
    await _ref.read(oauthServiceProvider).loginWithPassword(
          username: username,
          password: password,
          savePasswordLocally: savePasswordLocally,
        );
    await onOAuthCompleted();
  }

  Future<void> clearSavedMainPassword() async {
    await _ref.read(secureVaultProvider).clearMainAccountCreds();
    if (!mounted) return;
    state = state.copyWith(hasSavedMainPassword: false);
  }

  void enterDemoMode() {
    _sessionGen++;
    state = state.copyWith(
      initialized: true,
      isLoading: false,
      isAuthenticated: false,
      isDemoMode: true,
      bootstrap: DemoFixtures.bootstrap,
      clearHepanSession: true,
      hepanVaultState: HepanDirectVaultState.empty,
      clearError: true,
    );
  }

  void setHepanSession(HepanDirectSession? session) {
    state = state.copyWith(
      hepanSession: session,
      clearHepanSession: session == null,
    );
    unawaited(refreshHepanSession());
  }

  /// Optimistically updates the server-side cloud Hepan binding inside the
  /// cached [AppBootstrap] before/alongside [refreshBootstrap].
  void updateBootstrapBinding(
    BbsBindingInfo? binding, {
    List<BbsBindingInfo>? bindings,
  }) {
    final boot = state.bootstrap;
    if (boot == null) return;
    state = state.copyWith(
      bootstrap: boot.copyWith(
        bbsBinding: binding,
        clearBbsBinding: binding == null,
        bbsBindings: bindings,
      ),
    );
  }

  void updateBootstrapBindings(BbsBindingStatusResponse status) {
    updateBootstrapBinding(
      status.binding,
      bindings: status.effectiveBindings,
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
    final hepanVault =
        await _ref.read(secureVaultProvider).readHepanVaultState();
    if (!mounted) return;
    state = state.copyWith(
      hepanSession: hepanVault.activeSession,
      clearHepanSession: hepanVault.activeSession == null,
      hepanVaultState: hepanVault,
    );
  }

  /// Switches the active Qingshuihepan account across BOTH local direct vault
  /// and server cloud binding (when present), keeping every account's
  /// background keepalive and auto-water jobs running independently.
  Future<void> switchActiveHepanAccount({
    int? bindingId,
    int? bbsUid,
  }) async {
    var targetUid = bbsUid;
    var targetBindingId = bindingId;
    final bindings = state.bbsBindings;
    if (targetUid == null && targetBindingId != null && targetBindingId > 0) {
      for (final b in bindings) {
        if (b.id == targetBindingId) {
          targetUid = b.bbsUid;
          break;
        }
      }
    }
    if (targetBindingId == null && targetUid != null && targetUid > 0) {
      for (final b in bindings) {
        if (b.bbsUid == targetUid) {
          targetBindingId = b.id;
          break;
        }
      }
    }

    // 1. Switch cloud primary binding FIRST when authenticated & bound on server
    //    so a failed network request never leaves the local direct vault out of
    //    sync with the displayed cloud identity.
    if (state.isAuthenticated &&
        !state.isDemoMode &&
        ((targetBindingId != null && targetBindingId > 0) ||
            (targetUid != null &&
                bindings.any((b) => b.bbsUid == targetUid)))) {
      final resp = await _ref.read(fuckUestcClientProvider).switchAppBbsBinding(
            bindingId: targetBindingId,
            bbsUid: targetUid,
          );
      if (mounted) {
        updateBootstrapBindings(resp);
      }
      final boot = state.bootstrap;
      if (boot != null) {
        _ref.read(reactionSyncWorkerProvider).setActiveIdentity(
              userId: boot.user.id,
              boundBbsUid: resp.binding?.bbsUid,
            );
      }
    }

    // 2. Switch local direct session only after cloud switch succeeds (or when
    //    switching a local-only direct account).
    if (targetUid != null &&
        targetUid > 0 &&
        state.hepanVaultState.accounts.containsKey(targetUid)) {
      await _ref.read(hepanAuthServiceProvider).switchActiveAccount(targetUid);
    }

    _ref.read(hepanDirectClientProvider).clearLiveCache();
    await refreshHepanSession();
  }

  Future<void> clearHepanLocalPassword(int bbsUid) async {
    await _ref.read(hepanAuthServiceProvider).clearSavedPassword(bbsUid);
    await refreshHepanSession();
  }

  Future<void> disconnectHepanAccount(int bbsUid) async {
    await _ref.read(hepanAuthServiceProvider).disconnectAccount(bbsUid);
    _ref.read(hepanDirectClientProvider).clearLiveCache();
    await refreshHepanSession();
  }

  Future<void> disconnectHepan() async {
    final activeUid = state.hepanSession?.bbsUid;
    if (activeUid != null && activeUid > 0 && state.hepanDirectAccounts.length > 1) {
      await disconnectHepanAccount(activeUid);
      return;
    }
    await _ref.read(hepanAuthServiceProvider).disconnect();
    _ref.read(hepanDirectClientProvider).clearLiveCache();
    if (!mounted) return;
    state = state.copyWith(
      clearHepanSession: true,
      hepanVaultState: HepanDirectVaultState.empty,
    );
  }

  Future<void> signOutFuckuestc() async {
    _sessionGen++;
    _ref.read(reactionSyncWorkerProvider).stop();
    await _ref.read(oauthServiceProvider).signOut();
    // Always disconnect local Hepan sessions alongside FuckUESTC sign-out so a
    // subsequent user signing in on the same device can never accidentally post
    // replies or reactions under the previous user's Hepan identity.
    await _ref.read(hepanAuthServiceProvider).disconnect();
    final store = _ref.read(localStoreProvider);
    await store.clearPendingReactionSyncs();
    await store.clearCaches();
    _ref.read(hepanDirectClientProvider).clearLiveCache();
    try {
      await clearAllMediaCaches(_ref);
    } catch (_) {
      // Safe fallback in isolated test containers.
    }
    if (!mounted) return;
    state = state.copyWith(
      isAuthenticated: false,
      isDemoMode: false,
      clearBootstrap: true,
      clearHepanSession: true,
      hepanVaultState: HepanDirectVaultState.empty,
      hasSavedMainPassword: false,
      clearError: true,
    );
  }
}

/// Broadcast signal emitted by `ThreadScreen` ONLY after a thread detail has
/// genuinely loaded and synced read progress, so feed & history lists clear
/// unread badges accurately without prematurely clearing failed loads.
final threadReadSyncedProvider =
    StateProvider<({int threadId, int lastFloor, int seq})?>((ref) => null);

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

/// Platform bridge updating the OS launcher/window icon when [XSiteIcon] changes.
final systemAppIconServiceProvider = Provider<SystemAppIconService>((ref) {
  if (kIsWeb || Platform.environment['FLUTTER_TEST'] == 'true') {
    return const NoopSystemAppIconService();
  }
  return const NativeSystemAppIconService();
});

class ReadingPreferencesNotifier extends StateNotifier<ReadingPreferences> {
  ReadingPreferencesNotifier(
    this._store, {
    SystemAppIconService appIconService = const NoopSystemAppIconService(),
    Future<void> Function(String slug)? onSyncSiteIcon,
  })  : _appIconService = appIconService,
        _onSyncSiteIcon = onSyncSiteIcon,
        super(const ReadingPreferences()) {
    _hydrateFuture = _hydrate();
    unawaited(_hydrateFuture);
  }

  final ReadingPreferencesStore _store;
  final SystemAppIconService _appIconService;
  final Future<void> Function(String slug)? _onSyncSiteIcon;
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
      // Restore Linux live GTK window icon ONLY when user picked a non-default
      // icon, and never rewrite XDG hicolor files or run gtk-update-icon-cache
      // during cold startup.
      if (!kIsWeb &&
          Platform.isLinux &&
          loaded.siteIconStyle != XSiteIcon.defaultIcon.slug) {
        unawaited(
          _appIconService
              .applyIcon(
                XSiteIcon.fromSlug(loaded.siteIconStyle),
                updateDesktopFiles: false,
              )
              .catchError((_) => false),
        );
      }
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

  Future<bool> setSiteIcon(XSiteIcon icon) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(siteIconStyle: icon.slug);
    state = next;
    await _store.write(next);
    final appliedOsIcon = await _appIconService.applyIcon(icon);
    final syncCb = _onSyncSiteIcon;
    if (syncCb != null) {
      unawaited(syncCb(icon.slug).catchError((_) {}));
    }
    return appliedOsIcon;
  }

  Future<void> setShowRecommendationReason(bool show) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(showRecommendationReason: show);
    state = next;
    await _store.write(next);
  }

  Future<void> setEnableClientThreadReport(bool enabled) async {
    _hasLocalUpdate = true;
    final next = state.copyWith(enableClientThreadReport: enabled);
    state = next;
    await _store.write(next);
  }

  Future<void> resetDefaults() async {
    _hasLocalUpdate = true;
    const next = ReadingPreferences();
    state = next;
    await _store.write(next);
    unawaited(
      _appIconService.applyIcon(XSiteIcon.defaultIcon).catchError((_) => false),
    );
  }
}

/// Persisted local reading ergonomics (font scale, card density, posts/page).
final readingPreferencesProvider =
    StateNotifierProvider<ReadingPreferencesNotifier, ReadingPreferences>((ref) {
  return ReadingPreferencesNotifier(
    ref.watch(readingPreferencesStoreProvider),
    appIconService: ref.watch(systemAppIconServiceProvider),
    onSyncSiteIcon: (slug) async {
      final session = ref.read(authSessionProvider);
      if (session.isAuthenticated && !session.isDemoMode) {
        await ref.read(fuckUestcClientProvider).syncSiteIconPreference(slug);
      }
    },
  );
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

/// Continuous scroll-collapse progress for mobile Top AppBar/TabBar and
/// Bottom Navigation Bar (`0.0` = fully expanded, `1.0` = fully collapsed).
///
/// Driven 1:1 by vertical finger scroll delta with pure GPU `Transform.translate`
/// overlays (ZERO layout shifts) plus an interruptible release settle.
final mobileChromeCollapseProvider = Provider<ValueNotifier<double>>((ref) {
  final notifier = ValueNotifier<double>(0.0);
  ref.onDispose(notifier.dispose);
  return notifier;
});

/// Monotonic counter incremented when the user re-taps the active Home tab
/// (mobile bottom bar, tablet rail, or desktop left nav) to scroll back to the
/// very top post of the current Home feed tab.
final homeScrollToTopSignalProvider = StateProvider<int>((ref) => 0);

/// Active Home feed tab index (`0` = 为你推荐, `1` = 关注, `2` = 最新, `3` = 精华),
/// consulted by mobile system-back handling before exiting the app.
final homeFeedTabIndexProvider = StateProvider<int>((ref) => 0);

/// Monotonic counter incremented by mobile back handling to return Home to
/// tab `0` (`为你推荐`) before offering the double-back exit guard.
final homeSelectFirstTabSignalProvider = StateProvider<int>((ref) => 0);

/// Optional per-branch mobile system-back interceptors (keyed by shell branch
/// index) so nested in-branch sub-views (e.g. Forums single-board view) can
/// step back to their own root before switching shell branches.
final mobileBranchBackHandlersProvider =
    Provider<Map<int, bool Function()>>((ref) => <int, bool Function()>{});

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
