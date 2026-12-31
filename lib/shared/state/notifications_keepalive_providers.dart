import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import 'app_state.dart';

/// Global X-blue unread notification counter powering desktop rail pill,
/// tablet icon badge, and mobile bottom bar blue dot.
class UnreadNotificationCountNotifier extends StateNotifier<int> {
  UnreadNotificationCountNotifier(this._ref) : super(0) {
    _sub = _ref.listen<AuthSessionState>(
      authSessionProvider,
      (prev, next) {
        final identityChanged =
            prev?.isAuthenticated != next.isAuthenticated ||
                prev?.isDemoMode != next.isDemoMode ||
                prev?.bootstrap?.user.id != next.bootstrap?.user.id ||
                prev?.hepanSession?.bbsUid != next.hepanSession?.bbsUid ||
                prev?.hepanSession?.authorization !=
                    next.hepanSession?.authorization ||
                prev?.bbsBinding?.bbsUid != next.bbsBinding?.bbsUid;
        final canPoll = !next.isDemoMode &&
            ((next.hepanSession?.isValid ?? false) ||
                (next.isAuthenticated && next.hasServerHepanFallback));
        _syncTimer(canPoll);
        if (identityChanged || prev == null) {
          _identityGen++;
          _inFlightForGen = -1;
          if (!canPoll) {
            state = 0;
          } else {
            if (prev != null) state = 0;
            unawaited(refresh());
          }
        }
      },
      fireImmediately: true,
    );
  }

  final Ref _ref;
  ProviderSubscription<AuthSessionState>? _sub;
  Timer? _pollTimer;
  int _identityGen = 0;
  int _reqGen = 0;
  int _inFlightForGen = -1;

  void _syncTimer(bool active) {
    if (!active) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollTimer ??= Timer.periodic(
      const Duration(seconds: 90),
      (_) => unawaited(refresh()),
    );
  }

  void setCount(int count) {
    if (!mounted) return;
    state = count < 0 ? 0 : count;
  }

  Future<void> refresh({bool forceCloudRefresh = false}) async {
    if (!mounted) return;
    final myIdentity = _identityGen;
    if (_inFlightForGen == myIdentity && !forceCloudRefresh) return;
    final auth = _ref.read(authSessionProvider);
    if (auth.isDemoMode ||
        (!auth.isAuthenticated && !(auth.hepanSession?.isValid ?? false))) {
      if (mounted && myIdentity == _identityGen) state = 0;
      return;
    }
    final myReq = ++_reqGen;
    _inFlightForGen = myIdentity;
    try {
      // 1. Prefer direct device IP call when local Hepan session is valid.
      if (auth.hepanSession?.isValid ?? false) {
        try {
          final summary =
              await _ref.read(hepanDirectClientProvider).fetchMessagesSummary();
          if (mounted && myIdentity == _identityGen && myReq == _reqGen) {
            state = summary.unreadTotal;
          }
          return;
        } on HepanSessionExpiredException {
          if (myIdentity == _identityGen) {
            unawaited(
              _ref.read(authSessionProvider.notifier).refreshHepanSession(),
            );
          }
          // Fall through to cloud relay if available.
        } catch (_) {
          // Transient direct failure -> fall through if cloud fallback exists.
        }
      }

      if (!mounted || myIdentity != _identityGen || myReq != _reqGen) return;

      // 2. Cloud fallback when authenticated and server Hepan session exists.
      if (auth.isAuthenticated && auth.hasServerHepanFallback) {
        try {
          final summary = await _ref
              .read(fuckUestcClientProvider)
              .fetchNotificationsSummary(refresh: forceCloudRefresh);
          if (mounted && myIdentity == _identityGen && myReq == _reqGen) {
            state = summary.unreadTotal;
          }
        } catch (_) {
          // Keep last known badge silently.
        }
      }
    } finally {
      if (_inFlightForGen == myIdentity && myReq == _reqGen) {
        _inFlightForGen = -1;
      }
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _sub?.close();
    super.dispose();
  }
}

final unreadNotificationCountProvider =
    StateNotifierProvider<UnreadNotificationCountNotifier, int>((ref) {
  return UnreadNotificationCountNotifier(ref);
});

/// Device-local Qingshuihepan online-time keepalive pacemaker.
///
/// Uses the user's own device IP & local `HepanDirectSession` to send a
/// lightweight legacy `GET https://bbs.uestc.edu.cn/forum.php` heartbeat every
/// ~3.5–4.1 minutes (strictly under the 5-minute Discuz offline cutoff),
/// merging returned `Set-Cookie` headers and periodically reading `online_time`.
class LocalKeepaliveNotifier extends StateNotifier<LocalKeepaliveState> {
  LocalKeepaliveNotifier(this._ref) : super(const LocalKeepaliveState()) {
    _authSub = _ref.listen<AuthSessionState>(
      authSessionProvider,
      (prev, next) {
        if (prev?.hepanSession != null &&
            !(next.hepanSession?.isValid ?? false) &&
            state.enabled) {
          _timer?.cancel();
          _timer = null;
          state = state.copyWith(
            enabled: false,
            pinging: false,
            nextPingAt: 0,
            lastStatus: 'idle',
            lastError: '',
          );
          unawaited(
            _ref.read(localStoreProvider).writeLocalKeepaliveEnabled(false),
          );
        }
      },
    );
    unawaited(_hydrate());
  }

  final Ref _ref;
  final Random _rng = Random();
  ProviderSubscription<AuthSessionState>? _authSub;
  Timer? _timer;
  int _lastProfileCheckedSec = 0;
  bool _hydrated = false;

  Future<void> _hydrate() async {
    final enabled =
        await _ref.read(localStoreProvider).readLocalKeepaliveEnabled();
    if (!mounted) return;
    _hydrated = true;
    if (enabled) {
      state = state.copyWith(enabled: true, lastStatus: 'scheduled');
      _scheduleNext(immediateDelaySeconds: 5);
    }
  }

  Future<void> setEnabled(bool enabled) async {
    await _ref.read(localStoreProvider).writeLocalKeepaliveEnabled(enabled);
    if (!mounted) return;
    _timer?.cancel();
    _timer = null;
    if (!enabled) {
      state = state.copyWith(
        enabled: false,
        pinging: false,
        nextPingAt: 0,
        lastStatus: 'idle',
        lastError: '',
      );
      return;
    }
    state = state.copyWith(
      enabled: true,
      lastStatus: 'scheduled',
      lastError: '',
    );
    unawaited(pingNow());
  }

  void _scheduleNext({int? immediateDelaySeconds}) {
    _timer?.cancel();
    if (!mounted || !state.enabled) return;
    final delaySec = immediateDelaySeconds ??
        (state.intervalSeconds + _rng.nextInt(31) - 15).clamp(180, 260);
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    state = state.copyWith(nextPingAt: nowSec + delaySec);
    _timer = Timer(Duration(seconds: delaySec), () {
      if (mounted && state.enabled) {
        unawaited(pingNow(forceProfileRefresh: false));
      }
    });
  }

  Future<void> pingNow({bool forceProfileRefresh = true}) async {
    if (!mounted || state.pinging) return;
    final auth = _ref.read(authSessionProvider);
    if (!(auth.hepanSession?.isValid ?? false)) {
      state = state.copyWith(
        enabled: false,
        pinging: false,
        nextPingAt: 0,
        lastStatus: 'expired',
        lastError: '尚未连接本机河畔直连会话，请先前往「河畔直连管理」登录。',
      );
      if (_hydrated) {
        await _ref.read(localStoreProvider).writeLocalKeepaliveEnabled(false);
      }
      return;
    }

    final expectedUid = auth.hepanSession!.bbsUid;
    final expectedAuth = auth.hepanSession!.authorization;
    state = state.copyWith(pinging: true, lastError: '');
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final hepan = _ref.read(hepanDirectClientProvider);
    try {
      await hepan.pingLegacyOnlineKeepalive();
      var onlineHours = state.onlineHours;
      if (forceProfileRefresh ||
          _lastProfileCheckedSec <= 0 ||
          (nowSec - _lastProfileCheckedSec) >= 900) {
        try {
          final fetched = await hepan.fetchSelfOnlineHours();
          if (fetched != null) {
            onlineHours = fetched;
            _lastProfileCheckedSec = nowSec;
          }
        } catch (_) {
          // Profile fetch is informational only.
        }
      }
      var addMins = 0;
      if (state.lastPingAt > 0) {
        final elapsed = nowSec - state.lastPingAt;
        if (elapsed >= 60 && elapsed <= 300) {
          addMins = (elapsed / 60.0).round().clamp(1, 5);
        }
      }
      if (!mounted) return;
      state = state.copyWith(
        pinging: false,
        lastPingAt: nowSec,
        lastStatus: 'ok',
        lastError: '',
        pingSuccessCount: state.pingSuccessCount + 1,
        estimatedMinutes: state.estimatedMinutes + addMins,
        onlineHours: onlineHours,
      );
      if (state.enabled) {
        _scheduleNext();
      }
    } on HepanSessionExpiredException catch (e) {
      final latestSession = _ref.read(authSessionProvider).hepanSession;
      final sessionReplaced = latestSession != null &&
          (latestSession.bbsUid != expectedUid ||
              latestSession.authorization != expectedAuth);
      if (sessionReplaced) {
        if (!mounted) return;
        state = state.copyWith(pinging: false);
        if (state.enabled) _scheduleNext(immediateDelaySeconds: 5);
        return;
      }
      unawaited(
        _ref.read(authSessionProvider.notifier).refreshHepanSession(),
      );
      if (!mounted) return;
      state = state.copyWith(
        enabled: false,
        pinging: false,
        nextPingAt: 0,
        lastStatus: 'expired',
        lastError: e.message,
      );
      await _ref.read(localStoreProvider).writeLocalKeepaliveEnabled(false);
    } on HepanDirectException catch (e) {
      if (!mounted) return;
      final isRate = e.code == 'UPSTREAM_RATE_LIMITED';
      state = state.copyWith(
        pinging: false,
        lastStatus: isRate ? 'rate_limited' : 'error',
        lastError: e.message,
      );
      if (state.enabled) {
        _scheduleNext(immediateDelaySeconds: isRate ? 600 : null);
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        pinging: false,
        lastStatus: 'error',
        lastError: '本机心跳失败：$e',
      );
      if (state.enabled) {
        _scheduleNext();
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _authSub?.close();
    super.dispose();
  }
}

final localKeepaliveProvider =
    StateNotifierProvider<LocalKeepaliveNotifier, LocalKeepaliveState>((ref) {
  return LocalKeepaliveNotifier(ref);
});

/// Server-hosted whitelist keepalive status (`/api/bbs/keepalive`).
final cloudKeepaliveProvider =
    FutureProvider.autoDispose<CloudKeepaliveStatus?>((ref) async {
  final auth = ref.watch(authSessionProvider);
  if (!auth.isAuthenticated || auth.isDemoMode) return null;
  try {
    return await ref.read(fuckUestcClientProvider).fetchCloudKeepalive();
  } catch (_) {
    return null;
  }
});

/// Server-hosted whitelist 大红楼 auto-water status (`/api/bbs/water`).
final cloudWaterProvider =
    FutureProvider.autoDispose<CloudWaterStatus?>((ref) async {
  final auth = ref.watch(authSessionProvider);
  if (!auth.isAuthenticated || auth.isDemoMode) return null;
  try {
    return await ref.read(fuckUestcClientProvider).fetchCloudWater();
  } catch (_) {
    return null;
  }
});

/// Live X-style Uptime & Crawler/AI Tagging telemetry (`/api/uptime`).
final uptimeSnapshotProvider =
    FutureProvider.autoDispose<UptimeSnapshot>((ref) async {
  return ref.read(fuckUestcClientProvider).fetchUptime();
});
