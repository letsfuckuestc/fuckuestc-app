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
      final hasDirect = auth.hepanSession?.isValid ?? false;
      final hasCloud = auth.isAuthenticated && auth.hasServerHepanFallback;
      final directMatchesActive = hasDirect &&
          (auth.boundBbsUid == null ||
              auth.hepanSession!.bbsUid == auth.boundBbsUid);

      // 1. Prefer direct device IP call ONLY when the local direct session
      //    matches the currently active Hepan account (or no cloud binding).
      if (directMatchesActive) {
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
      if (hasCloud) {
        try {
          final summary = await _ref
              .read(fuckUestcClientProvider)
              .fetchNotificationsSummary(refresh: forceCloudRefresh);
          if (mounted && myIdentity == _identityGen && myReq == _reqGen) {
            state = summary.unreadTotal;
          }
          return;
        } catch (_) {
          // Keep last known badge silently.
        }
      }

      // 3. Fallback to direct session if cloud wasn't usable.
      if (!directMatchesActive && hasDirect) {
        try {
          final summary =
              await _ref.read(hepanDirectClientProvider).fetchMessagesSummary();
          if (mounted && myIdentity == _identityGen && myReq == _reqGen) {
            state = summary.unreadTotal;
          }
        } catch (_) {}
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

/// Multi-account device-local Qingshuihepan online-time keepalive pool.
///
/// Each locally connected direct Hepan account (`bbsUid`) runs its own
/// independent IPv4-only pacemaker (`GET https://bbs.uestc.edu.cn/forum.php`
/// every ~3.5–4.1 minutes), so switching active accounts NEVER stops another
/// account's background online-time keepalive.
class LocalKeepalivePoolNotifier
    extends StateNotifier<Map<int, LocalKeepaliveState>> {
  LocalKeepalivePoolNotifier(this._ref) : super(const <int, LocalKeepaliveState>{}) {
    _authSub = _ref.listen<AuthSessionState>(
      authSessionProvider,
      (prev, next) {
        final liveUids = next.hepanVaultState.accounts.keys.toSet();
        final removed = <int>[];
        for (final uid in state.keys) {
          if (!liveUids.contains(uid)) {
            removed.add(uid);
          }
        }
        if (removed.isNotEmpty) {
          final nextMap = Map<int, LocalKeepaliveState>.from(state);
          for (final uid in removed) {
            _timers.remove(uid)?.cancel();
            _lastProfileCheckedSec.remove(uid);
            _lastFlushSec.remove(uid);
            nextMap.remove(uid);
          }
          state = Map<int, LocalKeepaliveState>.unmodifiable(nextMap);
          unawaited(_persistEnabledUids());
        }
      },
    );
    unawaited(_hydrate());
  }

  final Ref _ref;
  final Random _rng = Random();
  ProviderSubscription<AuthSessionState>? _authSub;
  final Map<int, Timer> _timers = <int, Timer>{};
  final Map<int, int> _lastProfileCheckedSec = <int, int>{};
  final Map<int, int> _lastFlushSec = <int, int>{};
  bool _hydrated = false;

  LocalKeepaliveState stateForUid(int bbsUid) =>
      state[bbsUid] ?? const LocalKeepaliveState();

  void _put(int bbsUid, LocalKeepaliveState nextItem) {
    if (!mounted) return;
    final nextMap = Map<int, LocalKeepaliveState>.from(state);
    nextMap[bbsUid] = nextItem;
    state = Map<int, LocalKeepaliveState>.unmodifiable(nextMap);
  }

  Future<void> _persistEnabledUids() async {
    final enabledUids = state.entries
        .where((e) => e.value.enabled && e.key > 0)
        .map((e) => e.key)
        .toSet();
    await _ref.read(localStoreProvider).writeLocalKeepaliveUids(enabledUids);
  }

  Future<void> _hydrate() async {
    final store = _ref.read(localStoreProvider);
    final savedUids = await store.readLocalKeepaliveUids();
    final legacyEnabled = await store.readLocalKeepaliveEnabled();
    final vaultState =
        await _ref.read(secureVaultProvider).readHepanVaultState();
    if (!mounted) return;
    _hydrated = true;

    final toStart = <int>{...savedUids};
    if (toStart.isEmpty && legacyEnabled && vaultState.activeSession != null) {
      toStart.add(vaultState.activeSession!.bbsUid);
    }

    var stagger = 5;
    for (final uid in toStart) {
      if (!vaultState.accounts.containsKey(uid)) continue;
      _put(
        uid,
        stateForUid(uid).copyWith(enabled: true, lastStatus: 'scheduled'),
      );
      _scheduleNext(uid, immediateDelaySeconds: stagger);
      stagger += 4;
    }
  }

  Future<void> setEnabledForUid(int bbsUid, bool enabled) async {
    if (bbsUid <= 0) return;
    _timers.remove(bbsUid)?.cancel();
    if (!enabled) {
      _put(
        bbsUid,
        stateForUid(bbsUid).copyWith(
          enabled: false,
          pinging: false,
          nextPingAt: 0,
          lastStatus: 'idle',
          lastError: '',
        ),
      );
      await _persistEnabledUids();
      return;
    }
    _put(
      bbsUid,
      stateForUid(bbsUid).copyWith(
        enabled: true,
        lastStatus: 'scheduled',
        lastError: '',
      ),
    );
    await _persistEnabledUids();
    unawaited(pingNowForUid(bbsUid));
  }

  /// Convenience toggle for the currently active local direct Hepan account.
  Future<void> setEnabled(bool enabled) async {
    final activeUid = _ref.read(authSessionProvider).hepanSession?.bbsUid ?? 0;
    if (activeUid <= 0) return;
    await setEnabledForUid(activeUid, enabled);
  }

  void _scheduleNext(int bbsUid, {int? immediateDelaySeconds}) {
    _timers.remove(bbsUid)?.cancel();
    final cur = stateForUid(bbsUid);
    if (!mounted || !cur.enabled) return;
    final delaySec = immediateDelaySeconds ??
        (cur.intervalSeconds + _rng.nextInt(21) - 10).clamp(120, 240);
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _put(bbsUid, cur.copyWith(nextPingAt: nowSec + delaySec));
    _timers[bbsUid] = Timer(Duration(seconds: delaySec), () {
      if (mounted && stateForUid(bbsUid).enabled) {
        unawaited(pingNowForUid(bbsUid, forceProfileRefresh: false));
      }
    });
  }

  Future<void> pingNow({bool forceProfileRefresh = true}) async {
    final activeUid = _ref.read(authSessionProvider).hepanSession?.bbsUid ?? 0;
    if (activeUid <= 0) return;
    await pingNowForUid(activeUid, forceProfileRefresh: forceProfileRefresh);
  }

  Future<void> pingNowForUid(
    int bbsUid, {
    bool forceProfileRefresh = true,
  }) async {
    if (!mounted || bbsUid <= 0) return;
    final cur = stateForUid(bbsUid);
    if (cur.pinging) return;

    final session = await _ref
        .read(secureVaultProvider)
        .readHepanSessionByUid(bbsUid);
    if (session == null || !session.isValid) {
      _put(
        bbsUid,
        cur.copyWith(
          enabled: false,
          pinging: false,
          nextPingAt: 0,
          lastStatus: 'expired',
          lastError: '该河畔账号尚未建立本机直连会话，请前往「河畔直连管理」登录。',
        ),
      );
      if (_hydrated) {
        await _persistEnabledUids();
      }
      return;
    }

    final expectedAuth = session.authorization;
    _put(bbsUid, cur.copyWith(pinging: true, lastError: ''));
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final hepan = _ref.read(hepanDirectClientProvider);
    final lastFlush = _lastFlushSec[bbsUid] ?? 0;
    final shouldFlush = (forceProfileRefresh && (nowSec - lastFlush) >= 120) ||
        lastFlush <= 0 ||
        (nowSec - lastFlush) >= 3600;
    try {
      await hepan.pingLegacyOnlineKeepalive(
        bbsUid: bbsUid,
        syncOltimeFlush: shouldFlush,
      );
      if (shouldFlush) {
        // Advance cooldown even after a 5xx fallback to avoid repeating 5xx probes every ~135s.
        _lastFlushSec[bbsUid] = nowSec;
      }
      var onlineHours = stateForUid(bbsUid).onlineHours;
      final lastChecked = _lastProfileCheckedSec[bbsUid] ?? 0;
      if (forceProfileRefresh ||
          shouldFlush ||
          lastChecked <= 0 ||
          (nowSec - lastChecked) >= 900) {
        try {
          final fetched = await hepan.fetchSelfOnlineHours(bbsUid: bbsUid);
          if (fetched != null) {
            onlineHours = fetched;
            _lastProfileCheckedSec[bbsUid] = nowSec;
          }
        } catch (_) {
          // Profile fetch is informational only.
        }
      }
      if (!mounted) return;
      final latest = stateForUid(bbsUid);
      var addMins = 0;
      if (latest.lastPingAt > 0) {
        final elapsed = nowSec - latest.lastPingAt;
        if (elapsed >= 60 && elapsed <= 300) {
          addMins = (elapsed / 60.0).round().clamp(1, 5);
        }
      }
      _put(
        bbsUid,
        latest.copyWith(
          pinging: false,
          lastPingAt: nowSec,
          lastStatus: 'ok',
          lastError: '',
          pingSuccessCount: latest.pingSuccessCount + 1,
          estimatedMinutes: latest.estimatedMinutes + addMins,
          onlineHours: onlineHours,
        ),
      );
      if (stateForUid(bbsUid).enabled) {
        _scheduleNext(bbsUid);
      }
    } on HepanSessionExpiredException catch (e) {
      final latestSess = await _ref
          .read(secureVaultProvider)
          .readHepanSessionByUid(bbsUid);
      if (latestSess != null && latestSess.authorization != expectedAuth) {
        if (!mounted) return;
        _put(bbsUid, stateForUid(bbsUid).copyWith(pinging: false));
        if (stateForUid(bbsUid).enabled) {
          _scheduleNext(bbsUid, immediateDelaySeconds: 5);
        }
        return;
      }
      unawaited(
        _ref.read(authSessionProvider.notifier).refreshHepanSession(),
      );
      if (!mounted) return;
      _put(
        bbsUid,
        stateForUid(bbsUid).copyWith(
          enabled: false,
          pinging: false,
          nextPingAt: 0,
          lastStatus: 'expired',
          lastError: e.message,
        ),
      );
      await _persistEnabledUids();
    } on HepanDirectException catch (e) {
      if (!mounted) return;
      final isRate = e.code == 'UPSTREAM_RATE_LIMITED';
      _put(
        bbsUid,
        stateForUid(bbsUid).copyWith(
          pinging: false,
          lastStatus: isRate ? 'rate_limited' : 'error',
          lastError: e.message,
        ),
      );
      if (stateForUid(bbsUid).enabled) {
        _scheduleNext(bbsUid, immediateDelaySeconds: isRate ? 600 : null);
      }
    } catch (e) {
      if (!mounted) return;
      _put(
        bbsUid,
        stateForUid(bbsUid).copyWith(
          pinging: false,
          lastStatus: 'error',
          lastError: '本机心跳失败：$e',
        ),
      );
      if (stateForUid(bbsUid).enabled) {
        _scheduleNext(bbsUid);
      }
    }
  }

  @override
  void dispose() {
    for (final t in _timers.values) {
      t.cancel();
    }
    _timers.clear();
    _authSub?.close();
    super.dispose();
  }
}

final localKeepalivePoolProvider = StateNotifierProvider<
    LocalKeepalivePoolNotifier, Map<int, LocalKeepaliveState>>((ref) {
  return LocalKeepalivePoolNotifier(ref);
});

/// Returns the local keepalive state for a specific [bbsUid].
final localKeepaliveByUidProvider =
    Provider.family<LocalKeepaliveState, int>((ref, bbsUid) {
  final pool = ref.watch(localKeepalivePoolProvider);
  return pool[bbsUid] ?? const LocalKeepaliveState();
});

/// Backwards-compatible provider exposing the active local Hepan account's
/// keepalive state.
final localKeepaliveProvider = Provider<LocalKeepaliveState>((ref) {
  final activeUid = ref.watch(
    authSessionProvider.select((s) => s.hepanSession?.bbsUid ?? 0),
  );
  if (activeUid <= 0) return const LocalKeepaliveState();
  return ref.watch(localKeepaliveByUidProvider(activeUid));
});

/// Server-hosted whitelist keepalive status (`/api/bbs/keepalive?binding_id=...`).
final cloudKeepaliveByBindingProvider =
    FutureProvider.autoDispose.family<CloudKeepaliveStatus?, int?>(
  (ref, bindingId) async {
    final auth = ref.watch(authSessionProvider);
    if (!auth.isAuthenticated || auth.isDemoMode) return null;
    try {
      return await ref
          .read(fuckUestcClientProvider)
          .fetchCloudKeepalive(bindingId: bindingId);
    } catch (_) {
      return null;
    }
  },
);

/// Server-hosted whitelist keepalive status for primary binding (`/api/bbs/keepalive`).
final cloudKeepaliveProvider =
    FutureProvider.autoDispose<CloudKeepaliveStatus?>((ref) async {
  return ref.watch(cloudKeepaliveByBindingProvider(null).future);
});

/// Server-hosted whitelist 大红楼 auto-water status (`/api/bbs/water?binding_id=...`).
final cloudWaterByBindingProvider =
    FutureProvider.autoDispose.family<CloudWaterStatus?, int?>(
  (ref, bindingId) async {
    final auth = ref.watch(authSessionProvider);
    if (!auth.isAuthenticated || auth.isDemoMode) return null;
    try {
      return await ref
          .read(fuckUestcClientProvider)
          .fetchCloudWater(bindingId: bindingId);
    } catch (_) {
      return null;
    }
  },
);

/// Server-hosted whitelist 大红楼 auto-water status for primary binding (`/api/bbs/water`).
final cloudWaterProvider =
    FutureProvider.autoDispose<CloudWaterStatus?>((ref) async {
  return ref.watch(cloudWaterByBindingProvider(null).future);
});

/// Live X-style Uptime & Crawler/AI Tagging telemetry (`/api/uptime`).
final uptimeSnapshotProvider =
    FutureProvider.autoDispose<UptimeSnapshot>((ref) async {
  return ref.read(fuckUestcClientProvider).fetchUptime();
});
