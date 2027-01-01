import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../widgets/x_notification_banner.dart';
import 'app_state.dart';

/// Platform bridge for native OS heads-up notifications & Android launcher
/// badge dots (automatically no-op under `flutter test` & web).
final localNotificationServiceProvider =
    Provider<LocalNotificationService>((ref) {
  if (kIsWeb || Platform.environment['FLUTTER_TEST'] == 'true') {
    return const NoopLocalNotificationService();
  }
  return NativeLocalNotificationService();
});

/// Total unread notifications across non-primary bound Hepan accounts.
final otherBindingsUnreadCountProvider = StateProvider<int>((ref) => 0);

/// Whether new-message popups (in-app top banner + OS system notification &
/// launcher icon dot) are enabled. Persisted in [LocalStore], default ON.
class NotificationsPopupEnabledNotifier extends StateNotifier<bool> {
  NotificationsPopupEnabledNotifier(this._ref) : super(true) {
    _hydrateFuture = _hydrate();
    unawaited(_hydrateFuture);
  }

  final Ref _ref;
  late final Future<bool> _hydrateFuture;
  bool _hasLocalChange = false;

  Future<bool> ensureLoaded() async {
    if (_hasLocalChange) return state;
    await _hydrateFuture;
    return state;
  }

  Future<bool> _hydrate() async {
    try {
      final saved =
          await _ref.read(localStoreProvider).readNotificationsPopupEnabled();
      if (mounted && !_hasLocalChange) {
        state = saved;
      }
    } catch (_) {
      // Keep default true on read failure.
    }
    return state;
  }

  Future<bool> setEnabled(bool enabled) async {
    _hasLocalChange = true;
    state = enabled;
    await _ref.read(localStoreProvider).writeNotificationsPopupEnabled(enabled);
    final svc = _ref.read(localNotificationServiceProvider);
    final unreadNotifier = _ref.read(unreadNotificationCountProvider.notifier);
    if (!enabled) {
      unreadNotifier.resetOsBadgeSyncCache();
      await svc.clearAll();
      return true;
    }
    final granted = await svc.ensurePermission(requestIfNeeded: true);
    unreadNotifier.resetOsBadgeSyncCache();
    unawaited(unreadNotifier.refresh());
    return granted;
  }
}

final notificationsPopupEnabledProvider =
    StateNotifierProvider<NotificationsPopupEnabledNotifier, bool>((ref) {
  return NotificationsPopupEnabledNotifier(ref);
});

/// Global X-blue unread notification counter + live popup & OS badge controller
/// powering desktop rail pill, tablet icon badge, mobile bottom bar blue dot,
/// top-left avatar blue dot, in-app heads-up banner, and OS notifications.
class UnreadNotificationCountNotifier extends StateNotifier<int>
    with WidgetsBindingObserver {
  UnreadNotificationCountNotifier(this._ref) : super(0) {
    WidgetsBinding.instance.addObserver(this);
    _sub = _ref.listen<AuthSessionState>(
      authSessionProvider,
      (prev, next) {
        final prevCanPoll = prev != null &&
            !prev.isDemoMode &&
            ((prev.hepanSession?.isValid ?? false) ||
                (prev.isAuthenticated && prev.hasServerHepanFallback));
        final canPoll = !next.isDemoMode &&
            ((next.hepanSession?.isValid ?? false) ||
                (next.isAuthenticated && next.hasServerHepanFallback));
        final identityChanged =
            prev?.isAuthenticated != next.isAuthenticated ||
                prev?.isDemoMode != next.isDemoMode ||
                prev?.bootstrap?.user.id != next.bootstrap?.user.id ||
                prev?.hepanSession?.bbsUid != next.hepanSession?.bbsUid ||
                prev?.hepanSession?.authorization !=
                    next.hepanSession?.authorization ||
                prev?.bbsBinding?.bbsUid != next.bbsBinding?.bbsUid ||
                prev?.hasServerHepanFallback != next.hasServerHepanFallback;
        _syncTimer(canPoll);
        if (identityChanged || prevCanPoll != canPoll || prev == null) {
          _identityGen++;
          _inFlightForGen = -1;
          if (prev != null) {
            state = 0;
            _ref.read(otherBindingsUnreadCountProvider.notifier).state = 0;
            _ref.read(inAppNotificationBannerProvider.notifier).dismiss();
            unawaited(_ref.read(localNotificationServiceProvider).clearAll());
          }
          if (!canPoll) {
            state = 0;
            _ref.read(otherBindingsUnreadCountProvider.notifier).state = 0;
            unawaited(_ref.read(localNotificationServiceProvider).clearAll());
          } else {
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
  bool _isForeground = true;
  final Map<int, int> _lastAlertedUnreadByUid = <int, int>{};
  final Map<int, int> _lastSyncedOsBadgeByUid = <int, int>{};
  final Set<int> _baselinedUids = <int>{};

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final nextFg = state == AppLifecycleState.resumed;
    final becameResumed = nextFg && !_isForeground;
    _isForeground = nextFg;
    if (becameResumed) {
      unawaited(refresh());
    }
  }

  void _syncTimer(bool active) {
    if (!active) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollTimer ??= Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(refresh()),
    );
  }

  void resetOsBadgeSyncCache() {
    _lastSyncedOsBadgeByUid.clear();
  }

  void setCount(int count) {
    if (!mounted) return;
    final next = count < 0 ? 0 : count;
    state = next;
    if (next == 0) {
      unawaited(_ref.read(localNotificationServiceProvider).clearAll());
    }
  }

  String _routeForNotification(HepanNotificationItem item) {
    if (item.threadId <= 0) return '/notifications';
    final params = <String, String>{};
    final localUri = Uri.tryParse(item.localUrl);
    final pageStr = localUri?.queryParameters['page'];
    if (pageStr != null && int.tryParse(pageStr) != null) {
      params['page'] = pageStr;
    }
    if (item.sequenceNo != null && item.sequenceNo! > 0) {
      params['floor'] = '${item.sequenceNo}';
    }
    if (item.postId > 0) {
      params['pid'] = '${item.postId}';
    }
    return Uri(
      path: '/thread/${item.threadId}',
      queryParameters: params.isEmpty ? null : params,
    ).toString();
  }

  Future<void> _handleSummaryAlerts({
    required HepanNotificationsSummary summary,
    required int activeUid,
    required int expectedIdentityGen,
  }) async {
    if (!mounted || expectedIdentityGen != _identityGen) return;
    _ref.read(otherBindingsUnreadCountProvider.notifier).state =
        summary.otherBindingsUnreadTotal;

    final notifSvc = _ref.read(localNotificationServiceProvider);
    final total = summary.unreadTotal;
    if (total <= 0) {
      if (activeUid > 0) {
        _lastAlertedUnreadByUid[activeUid] = 0;
        _lastSyncedOsBadgeByUid[activeUid] = 0;
        _baselinedUids.add(activeUid);
      }
      await notifSvc.clearAll();
      return;
    }

    final popupsEnabled = await _ref
        .read(notificationsPopupEnabledProvider.notifier)
        .ensureLoaded();
    if (!mounted || expectedIdentityGen != _identityGen) {
      return;
    }

    final store = _ref.read(localStoreProvider);
    final persistedSeen = activeUid > 0
        ? await store.readSeenNotificationIds(activeUid)
        : const <int>[];
    if (!mounted || expectedIdentityGen != _identityGen) return;

    final seenSet = persistedSeen.toSet();
    final prevMaxId = persistedSeen.isEmpty
        ? 0
        : persistedSeen.reduce((a, b) => a > b ? a : b);
    final unreadItems = summary.newNotifications
        .where((it) => it.unread && it.id > 0)
        .toList(growable: false);
    final currentIds = unreadItems.map((it) => it.id).toList(growable: false);
    // Only treat items strictly newer than the watermark (`id > prevMaxId`) as
    // newly arrived so older unread notifications sliding into the top-10 window
    // after marking a newer one read never trigger false popups.
    final freshItems = unreadItems
        .where((it) => it.id > prevMaxId && !seenSet.contains(it.id))
        .toList(growable: false);

    final isFirstPoll = !_baselinedUids.contains(activeUid);
    final prevUnread = _lastAlertedUnreadByUid[activeUid] ?? 0;
    final grew = !isFirstPoll && total > prevUnread;
    _baselinedUids.add(activeUid);
    _lastAlertedUnreadByUid[activeUid] = total;

    if (activeUid > 0 && currentIds.isNotEmpty) {
      final merged = <int>[
        ...currentIds,
        ...persistedSeen.where((id) => !currentIds.contains(id)),
      ]..sort((a, b) => b.compareTo(a));
      final capped = merged.take(50).toList(growable: false);
      if (!listEquals(capped, persistedSeen)) {
        unawaited(store.writeSeenNotificationIds(activeUid, capped));
      }
    }

    // P1-11: Maintain unread baseline & seen watermark even while popups are
    // muted, suppressing only the alert/OS-notification side effects so
    // re-enabling popups never replays backlogged alerts.
    if (!popupsEnabled) {
      return;
    }

    final hasNewAlert =
        (!isFirstPoll && (freshItems.isNotEmpty || grew)) ||
            (isFirstPoll && persistedSeen.isNotEmpty && freshItems.isNotEmpty);

    final topItem = freshItems.isNotEmpty ? freshItems.first : null;
    final unreadChat = summary.newChats.cast<HepanChatPreview?>().firstWhere(
          (c) => c != null && c.unread,
          orElse: () => null,
        );
    final String title;
    final String body;
    final String route;
    // Use one canonical OS notification ID per binding so subsequent badge
    // updates replace cleanly instead of piling up duplicate shade cards.
    final int notifId = activeUid > 0 ? (202600 + (activeUid % 10000)) : 202601;
    if (topItem != null) {
      title =
          '${topItem.author.isNotEmpty ? topItem.author : '清水河畔'} ${topItem.actionText}';
      body = topItem.subject.isNotEmpty ? topItem.subject : topItem.summary;
      route = _routeForNotification(topItem);
    } else if (hasNewAlert && unreadChat != null) {
      title = '站内信 · ${unreadChat.subject}';
      body = unreadChat.lastSummary.isNotEmpty
          ? unreadChat.lastSummary
          : '收到新的清水河畔站内信';
      route = '/notifications';
    } else {
      title = '收到 $total 条清水河畔未读消息';
      body = '点击查看通知中心';
      route = '/notifications';
    }

    if (!hasNewAlert) {
      // Only sync silent OS launcher badge on cold-start baseline or when the
      // unread count itself changed, never reposting a user-dismissed alert on
      // unchanged 45-second polls.
      final lastSyncedBadge = _lastSyncedOsBadgeByUid[activeUid];
      if (isFirstPoll || lastSyncedBadge != total) {
        _lastSyncedOsBadgeByUid[activeUid] = total;
        unawaited(
          notifSvc.showMessageNotification(
            id: notifId,
            title: title,
            body: body,
            route: route,
            unreadCount: total,
            silent: true,
          ),
        );
      }
      return;
    }

    _lastSyncedOsBadgeByUid[activeUid] = total;
    if (_isForeground) {
      _ref.read(inAppNotificationBannerProvider.notifier).show(
            title: title,
            body: body,
            route: route,
            author: topItem?.author ?? '',
            authorId: topItem?.authorId,
            unreadCount: total,
          );
    }
    unawaited(
      notifSvc.showMessageNotification(
        id: notifId,
        title: title,
        body: body,
        route: route,
        unreadCount: total,
        silent: _isForeground,
      ),
    );
  }

  /// Sends a local preview alert exercising BOTH the in-app X-style top popup
  /// banner AND the native OS heads-up notification + Android launcher dot.
  Future<bool> sendTestNotification() async {
    final notifSvc = _ref.read(localNotificationServiceProvider);
    final granted = await notifSvc.ensurePermission(requestIfNeeded: true);
    if (!mounted) return granted;
    const title = '清水河畔消息提醒已就绪';
    const body = '收到新回复、点评或 @提及 时，将弹出横幅并点亮消息蓝点。';
    _ref.read(inAppNotificationBannerProvider.notifier).show(
          title: title,
          body: body,
          unreadCount: state > 0 ? state : 1,
        );
    final shownOs = await notifSvc.showMessageNotification(
      id: 990001,
      title: title,
      body: body,
      route: '/notifications',
      unreadCount: state > 0 ? state : 1,
    );
    return granted || shownOs;
  }

  Future<void> refresh({bool forceCloudRefresh = false}) async {
    if (!mounted) return;
    final myIdentity = _identityGen;
    if (_inFlightForGen == myIdentity && !forceCloudRefresh) return;
    final auth = _ref.read(authSessionProvider);
    if (auth.isDemoMode ||
        (!auth.isAuthenticated && !(auth.hepanSession?.isValid ?? false))) {
      if (mounted && myIdentity == _identityGen) {
        state = 0;
        _ref.read(otherBindingsUnreadCountProvider.notifier).state = 0;
      }
      return;
    }
    final myReq = ++_reqGen;
    _inFlightForGen = myIdentity;
    final activeUid = auth.boundBbsUid ?? auth.hepanSession?.bbsUid ?? 0;
    try {
      final hasDirect = auth.hepanSession?.isValid ?? false;
      final hasCloud = auth.isAuthenticated && auth.hasServerHepanFallback;
      final directMatchesActive = hasDirect &&
          (auth.boundBbsUid == null ||
              auth.hepanSession!.bbsUid == auth.boundBbsUid);

      // 1. Prefer server DB-backed notification snapshot when cloud-bound so
      //    badge polls read SQLite in milliseconds without hitting bbs.uestc.edu.cn.
      if (hasCloud) {
        try {
          final summary = await _ref
              .read(fuckUestcClientProvider)
              .fetchNotificationsSummary(refresh: forceCloudRefresh);
          if (mounted && myIdentity == _identityGen && myReq == _reqGen) {
            state = summary.unreadTotal;
            unawaited(
              _handleSummaryAlerts(
                summary: summary,
                activeUid: activeUid,
                expectedIdentityGen: myIdentity,
              ),
            );
          }
          return;
        } catch (_) {
          // Fall through to matching direct session if available.
        }
      }

      if (!mounted || myIdentity != _identityGen || myReq != _reqGen) return;

      // 2. Device-local direct session fallback ONLY when it matches the active
      //    Hepan UID (or no cloud binding exists), preventing cross-account badges.
      if (directMatchesActive) {
        try {
          final summary =
              await _ref.read(hepanDirectClientProvider).fetchMessagesSummary();
          if (mounted && myIdentity == _identityGen && myReq == _reqGen) {
            state = summary.unreadTotal;
            unawaited(
              _handleSummaryAlerts(
                summary: summary,
                activeUid: activeUid,
                expectedIdentityGen: myIdentity,
              ),
            );
          }
          return;
        } on HepanSessionExpiredException {
          if (myIdentity == _identityGen) {
            unawaited(
              _ref.read(authSessionProvider.notifier).refreshHepanSession(),
            );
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
    WidgetsBinding.instance.removeObserver(this);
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

  final Map<int, int> _opGenByUid = <int, int>{};

  Future<void> setEnabledForUid(int bbsUid, bool enabled) async {
    if (bbsUid <= 0) return;
    _opGenByUid[bbsUid] = (_opGenByUid[bbsUid] ?? 0) + 1;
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
    final initial = stateForUid(bbsUid);
    if (initial.pinging) return;

    // P1-09: Claim `pinging` and capture per-UID op generation synchronously
    // BEFORE any `await` so disabling keepalive or concurrent pings can never
    // revive a stopped keepalive worker.
    final opGen = _opGenByUid[bbsUid] ?? 0;
    _put(bbsUid, initial.copyWith(pinging: true, lastError: ''));

    final session = await _ref
        .read(secureVaultProvider)
        .readHepanSessionByUid(bbsUid);
    if (!mounted || (_opGenByUid[bbsUid] ?? 0) != opGen) {
      if (mounted && stateForUid(bbsUid).pinging) {
        _put(bbsUid, stateForUid(bbsUid).copyWith(pinging: false));
      }
      return;
    }
    if (session == null || !session.isValid) {
      _put(
        bbsUid,
        stateForUid(bbsUid).copyWith(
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
      if ((_opGenByUid[bbsUid] ?? 0) != opGen) {
        if (stateForUid(bbsUid).pinging) {
          _put(bbsUid, stateForUid(bbsUid).copyWith(pinging: false));
        }
        return;
      }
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
