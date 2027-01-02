import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';

import '../../core/core.dart';

/// Reactive state of the Server-Controlled Force-Update Gate.
@immutable
class ForceUpdateState {
  const ForceUpdateState({
    this.isBlocked = false,
    this.isChecking = false,
    this.triggeredBy426 = false,
    this.policy,
    this.lastCheckedAt,
    this.checkError,
  });

  final bool isBlocked;
  final bool isChecking;
  final bool triggeredBy426;
  final AppUpdatePolicy? policy;
  final DateTime? lastCheckedAt;
  final String? checkError;

  ForceUpdateState copyWith({
    bool? isBlocked,
    bool? isChecking,
    bool? triggeredBy426,
    AppUpdatePolicy? policy,
    bool clearPolicy = false,
    DateTime? lastCheckedAt,
    String? checkError,
    bool clearCheckError = false,
  }) {
    return ForceUpdateState(
      isBlocked: isBlocked ?? this.isBlocked,
      isChecking: isChecking ?? this.isChecking,
      triggeredBy426: triggeredBy426 ?? this.triggeredBy426,
      policy: clearPolicy ? null : (policy ?? this.policy),
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      checkError: clearCheckError ? null : (checkError ?? this.checkError),
    );
  }
}

/// Manages throttled startup/resume checks against `GET /api/app/update-policy`
/// as well as instant mid-session blocking triggered by HTTP `426`.
class ForceUpdateNotifier extends StateNotifier<ForceUpdateState> {
  ForceUpdateNotifier({
    required FuckUestcClient client,
    required AppConfig config,
    String? buildDate,
    this.throttleDuration = const Duration(minutes: 5),
    DateTime Function()? clock,
  })  : _client = client,
        _config = config,
        _buildDate = (buildDate != null && buildDate.trim().isNotEmpty)
            ? buildDate.trim()
            : client.appBuildDate,
        _clock = clock ?? DateTime.now,
        super(const ForceUpdateState());

  final FuckUestcClient _client;
  final AppConfig _config;
  final String _buildDate;
  final Duration throttleDuration;
  final DateTime Function() _clock;

  Future<bool>? _inFlight;
  int _policyGeneration = 0;

  String get currentVersion => _config.appVersion;
  String get currentBuildDate => _buildDate;

  /// Fetches `GET /api/app/update-policy` and updates [state].
  ///
  /// When [force] is `false`, skips the network call if checked within
  /// [throttleDuration]. Concurrent calls share a single in-flight future.
  Future<bool> checkPolicy({bool force = false}) {
    final existing = _inFlight;
    if (existing != null) return existing;

    final last = state.lastCheckedAt;
    if (!force &&
        last != null &&
        _clock().difference(last) < throttleDuration) {
      return Future<bool>.value(state.isBlocked);
    }

    final gen = _policyGeneration;
    final future = _runCheck(force: force, generation: gen);
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    });
    return future;
  }

  Future<bool> _runCheck({
    required bool force,
    required int generation,
  }) async {
    if (!mounted) return state.isBlocked;
    state = state.copyWith(
      isChecking: true,
      clearCheckError: true,
    );
    try {
      final fetched = await _client.fetchAppUpdatePolicy();
      if (!mounted || generation != _policyGeneration) {
        return state.isBlocked;
      }
      final blockedLocal = isClientBlockedByUpdatePolicy(
        policy: fetched,
        currentVersion: _config.appVersion,
        currentBuildDate: _buildDate,
      );
      final blocked = blockedLocal ||
          (fetched.enabled && fetched.serverRequiresUpdate == true);
      state = state.copyWith(
        isBlocked: blocked,
        isChecking: false,
        triggeredBy426: blocked ? state.triggeredBy426 : false,
        policy: fetched,
        lastCheckedAt: _clock(),
        clearCheckError: true,
      );
      return blocked;
    } catch (err) {
      if (!mounted || generation != _policyGeneration) {
        return state.isBlocked;
      }
      final msg = err is FuckUestcApiException
          ? err.message
          : '检查更新策略失败，请检查网络或代理设置后重试。';
      // Fail-open when previously unblocked so offline users aren't locked out;
      // remain blocked if already gated.
      state = state.copyWith(
        isChecking: false,
        checkError: (force || state.isBlocked) ? msg : null,
      );
      return state.isBlocked;
    }
  }

  /// Called synchronously by [FuckUestcClient] when any API response returns
  /// HTTP `426 APP_UPDATE_REQUIRED`.
  void notifyServer426(AppUpdatePolicy policy) {
    if (!mounted) return;
    _policyGeneration += 1;
    _inFlight = null;
    state = state.copyWith(
      isBlocked: true,
      isChecking: false,
      triggeredBy426: true,
      policy: policy,
      lastCheckedAt: _clock(),
      clearCheckError: true,
    );
  }
}

/// Global provider wired into [fuckUestcClientProvider] for instant 426
/// interception and lifecycle policy checks.
final forceUpdateProvider =
    StateNotifierProvider<ForceUpdateNotifier, ForceUpdateState>((ref) {
  final client = ref.watch(fuckUestcClientProvider);
  final config = ref.watch(appConfigProvider);
  final notifier = ForceUpdateNotifier(
    client: client,
    config: config,
    buildDate: client.appBuildDate,
  );
  client.setOnForceUpdateRequired(notifier.notifyServer426);
  ref.onDispose(() {
    client.setOnForceUpdateRequired(null);
  });
  return notifier;
});
