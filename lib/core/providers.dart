import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth/hepan_auth_service.dart';
import 'auth/oauth_service.dart';
import 'auth/secure_vault.dart';
import 'config/app_config.dart';
import 'network/fuckuestc_client.dart';
import 'network/hepan_direct_client.dart';
import 'network/proxy_router.dart';
import 'storage/local_store.dart';
import 'storage/reaction_sync_worker.dart';
import 'theme/x_colors.dart';

/// Application runtime configuration (origins & public OAuth client ID).
final appConfigProvider = Provider<AppConfig>((ref) {
  return AppConfig.fromEnvironment();
});

/// Isolated OS-native secure storage vault (`oauth_tokens` + `hepan_direct_session`).
final secureVaultProvider = Provider<SecureVault>((ref) {
  return SecureVault();
});

/// Local non-secret cache, preferences, and durable `pending_reaction_syncs` store.
///
/// Override in `ProviderScope(overrides: [localStoreProvider.overrideWithValue(store)])`
/// at startup (after calling `FileLocalStore.openDefault()`) or in widget tests.
final localStoreProvider = Provider<LocalStore>((ref) {
  return MemoryLocalStore();
});

/// OAuth 2.0 PKCE + Device Code + singleflight refresh service (Client 1 proxy).
final oauthServiceProvider = Provider<OAuthService>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).fuckuestc;
  final service = OAuthService(
    config: ref.watch(appConfigProvider),
    vault: ref.watch(secureVaultProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.fuckuestc),
    (_, next) => service.updateProxyConfig(next),
  );
  return service;
});

/// Direct Qingshuihepan login (WebView cookie handoff + form login) & mismatch
/// guard (Client 2 direct proxy).
final hepanAuthServiceProvider = Provider<HepanAuthService>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).hepanDirect;
  final service = HepanAuthService(
    config: ref.watch(appConfigProvider),
    vault: ref.watch(secureVaultProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.hepanDirect),
    (_, next) => service.updateProxyConfig(next),
  );
  return service;
});

/// Independent dual-channel proxy configuration state.
final dualProxyConfigProvider =
    StateNotifierProvider<DualProxyConfigNotifier, DualProxyConfig>((ref) {
  return DualProxyConfigNotifier(ref.watch(localStoreProvider));
});

class DualProxyConfigNotifier extends StateNotifier<DualProxyConfig> {
  DualProxyConfigNotifier(this._store) : super(const DualProxyConfig()) {
    unawaited(_hydrate());
  }

  final LocalStore _store;
  bool _hasLocalUpdate = false;

  Future<void> _hydrate() async {
    final saved = await _store.readProxyConfig();
    if (mounted && !_hasLocalUpdate) state = saved;
  }

  Future<void> update(DualProxyConfig next) async {
    _hasLocalUpdate = true;
    state = next;
    await _store.writeProxyConfig(next);
  }
}

/// Client 1 (`FuckUESTCApiClient`): OAuth Bearer API stack for `bbs.fuckuestc.com`.
final fuckUestcClientProvider = Provider<FuckUestcClient>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).fuckuestc;
  final client = FuckUestcClient(
    config: ref.watch(appConfigProvider),
    oauthService: ref.watch(oauthServiceProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.fuckuestc),
    (_, next) => client.updateProxyConfig(next),
  );
  return client;
});

/// Client 2 (`DirectHepanClient`): host-pinned direct stack for `bbs.uestc.edu.cn`.
final hepanDirectClientProvider = Provider<HepanDirectClient>((ref) {
  final proxy = ref.read(dualProxyConfigProvider).hepanDirect;
  final client = HepanDirectClient(
    config: ref.watch(appConfigProvider),
    vault: ref.watch(secureVaultProvider),
    proxyConfig: proxy,
  );
  ref.listen<ProxyEndpointConfig>(
    dualProxyConfigProvider.select((c) => c.hepanDirect),
    (_, next) => client.updateProxyConfig(next),
  );
  return client;
});

/// Background exponential-backoff worker draining `pending_reaction_syncs`.
final reactionSyncWorkerProvider = Provider<ReactionSyncWorker>((ref) {
  final worker = ReactionSyncWorker(
    store: ref.watch(localStoreProvider),
    client: ref.watch(fuckUestcClientProvider),
  );
  ref.onDispose(worker.stop);
  return worker;
});

/// Optimistic direct-write + mismatch-guard + offline-sync reaction coordinator.
final reactionCoordinatorProvider = Provider<ReactionCoordinator>((ref) {
  return ReactionCoordinator(
    vault: ref.watch(secureVaultProvider),
    hepanClient: ref.watch(hepanDirectClientProvider),
    store: ref.watch(localStoreProvider),
    syncWorker: ref.watch(reactionSyncWorkerProvider),
  );
});

/// Persisted X 3-mode theme preference (Light / Dim / Lights Out).
final xThemeModeProvider =
    StateNotifierProvider<XThemeModeNotifier, XThemeMode>((ref) {
  return XThemeModeNotifier(ref.watch(localStoreProvider));
});

class XThemeModeNotifier extends StateNotifier<XThemeMode> {
  XThemeModeNotifier(this._store) : super(XThemeMode.dim) {
    unawaited(_hydrate());
  }

  final LocalStore _store;
  bool _hasLocalUpdate = false;

  Future<void> _hydrate() async {
    final saved = await _store.readThemeMode();
    if (mounted && !_hasLocalUpdate) state = saved;
  }

  Future<void> setMode(XThemeMode mode) async {
    _hasLocalUpdate = true;
    state = mode;
    await _store.writeThemeMode(mode);
  }
}

/// Persisted X 6-color accent preference.
final xAccentColorProvider =
    StateNotifierProvider<XAccentColorNotifier, XAccentColor>((ref) {
  return XAccentColorNotifier(ref.watch(localStoreProvider));
});

class XAccentColorNotifier extends StateNotifier<XAccentColor> {
  XAccentColorNotifier(this._store) : super(XAccentColor.blue) {
    unawaited(_hydrate());
  }

  final LocalStore _store;
  bool _hasLocalUpdate = false;

  Future<void> _hydrate() async {
    final saved = await _store.readAccentColor();
    if (mounted && !_hasLocalUpdate) state = saved;
  }

  Future<void> setAccent(XAccentColor accent) async {
    _hasLocalUpdate = true;
    state = accent;
    await _store.writeAccentColor(accent);
  }
}
