import 'dart:async';
import 'dart:math';

import 'package:meta/meta.dart';

import '../auth/hepan_auth_service.dart';
import '../auth/secure_vault.dart';
import '../models/json_helpers.dart';
import '../models/thread_models.dart';
import '../network/fuckuestc_client.dart';
import '../network/hepan_direct_client.dart';
import 'local_store.dart';

/// Summary returned by [ReactionSyncWorker.drainOnce].
@immutable
class SyncDrainSummary {
  const SyncDrainSummary({
    this.synced = 0,
    this.deferred = 0,
    this.dropped = 0,
  });

  final int synced;
  final int deferred;
  final int dropped;
}

/// Exponential-backoff background worker draining `pending_reaction_syncs` via
/// `POST /api/bbs/reactions/sync` whenever the device is online.
class ReactionSyncWorker {
  ReactionSyncWorker({
    required this.store,
    required this.client,
    this.baseDelay = const Duration(seconds: 2),
    this.maxDelay = const Duration(minutes: 5),
    this.maxAttempts = 8,
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultUtcClock;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  final LocalStore store;
  final FuckUestcClient client;
  final Duration baseDelay;
  final Duration maxDelay;
  final int maxAttempts;
  final DateTime Function() _clock;

  Timer? _timer;
  Future<SyncDrainSummary>? _inflightDrain;
  int _drainGeneration = 0;
  int? _activeUserId;
  int? _activeBoundBbsUid;

  /// Binds this worker to the currently signed-in account and invalidates any
  /// in-flight drain from a previous account session.
  void setActiveIdentity({int? userId, int? boundBbsUid}) {
    if (_activeUserId != userId || _activeBoundBbsUid != boundBbsUid) {
      _drainGeneration++;
      _activeUserId = userId;
      _activeBoundBbsUid = boundBbsUid;
    }
  }

  /// Computes deterministic exponential backoff delay for retry attempt `n` (1-indexed).
  Duration computeBackoff(int attempt) {
    final exp = max(0, attempt - 1);
    final rawMs = baseDelay.inMilliseconds * (1 << min(exp, 10));
    final cappedMs = min(rawMs, maxDelay.inMilliseconds);
    return Duration(milliseconds: cappedMs);
  }

  /// Starts periodic draining of the offline compensation queue.
  void startPeriodic({Duration interval = const Duration(seconds: 30)}) {
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) {
      unawaited(drainOnce());
    });
  }

  /// Stops periodic background draining and invalidates any in-flight drain.
  void stop() {
    _drainGeneration++;
    _activeUserId = null;
    _activeBoundBbsUid = null;
    _timer?.cancel();
    _timer = null;
  }

  /// Drains all currently due tasks once, coalescing concurrent invocations.
  Future<SyncDrainSummary> drainOnce({DateTime? now}) {
    final existing = _inflightDrain;
    if (existing != null) return existing;
    final gen = _drainGeneration;
    final fut = _drainInternal(now: now, generation: gen);
    _inflightDrain = fut;
    return fut.whenComplete(() {
      if (identical(_inflightDrain, fut)) {
        _inflightDrain = null;
      }
    });
  }

  Future<SyncDrainSummary> _drainInternal({
    DateTime? now,
    required int generation,
  }) async {
    final current = (now ?? _clock()).toUtc();
    final tasks = await store.listPendingReactionSyncs();
    var synced = 0;
    var deferred = 0;
    var dropped = 0;

    for (final task in tasks) {
      if (_drainGeneration != generation) {
        break;
      }
      // Enforce strict account ownership: never submit a queued reaction when
      // the active FuckUESTC account or bound Hepan UID is unknown or belongs
      // to a different identity.
      if (task.userId != null &&
          (_activeUserId == null || task.userId != _activeUserId)) {
        deferred++;
        continue;
      }
      if (task.boundBbsUid != null &&
          (_activeBoundBbsUid == null ||
              task.boundBbsUid != _activeBoundBbsUid)) {
        deferred++;
        continue;
      }
      if (task.nextAttemptAt.toUtc().isAfter(current)) {
        deferred++;
        continue;
      }

      try {
        await client.syncReaction(
          threadId: task.threadId,
          sourcePostId: task.sourcePostId,
          reaction: task.reaction,
          supportCount: task.supportCount,
          opposeCount: task.opposeCount,
        );
        await store.removePendingReactionSync(
          task.threadId,
          task.sourcePostId,
          userId: task.userId,
          boundBbsUid: task.boundBbsUid,
          expectedRevision: task.revision,
        );
        synced++;
      } on FuckUestcApiException catch (err) {
        if (!err.isTransient &&
            err.statusCode >= 400 &&
            err.statusCode < 500 &&
            err.statusCode != 401 &&
            err.statusCode != 408 &&
            err.statusCode != 428 &&
            err.statusCode != 429) {
          // Permanent client/validation error (400/403/404): drop to prevent infinite loop.
          await store.removePendingReactionSync(
            task.threadId,
            task.sourcePostId,
            userId: task.userId,
            boundBbsUid: task.boundBbsUid,
            expectedRevision: task.revision,
          );
          dropped++;
          continue;
        }
        final nextAttempts = task.attempts + 1;
        if (nextAttempts >= maxAttempts) {
          await store.removePendingReactionSync(
            task.threadId,
            task.sourcePostId,
            userId: task.userId,
            boundBbsUid: task.boundBbsUid,
            expectedRevision: task.revision,
          );
          dropped++;
          continue;
        }
        final delay = err.retryAfterSeconds != null && err.retryAfterSeconds! > 0
            ? Duration(seconds: err.retryAfterSeconds!)
            : computeBackoff(nextAttempts);
        await store.updatePendingReactionSync(
          task.copyWith(
            attempts: nextAttempts,
            nextAttemptAt: current.add(delay),
            lastError: err.message,
          ),
        );
        deferred++;
      } catch (err) {
        final nextAttempts = task.attempts + 1;
        if (nextAttempts >= maxAttempts) {
          await store.removePendingReactionSync(
            task.threadId,
            task.sourcePostId,
            userId: task.userId,
            boundBbsUid: task.boundBbsUid,
            expectedRevision: task.revision,
          );
          dropped++;
          continue;
        }
        await store.updatePendingReactionSync(
          task.copyWith(
            attempts: nextAttempts,
            nextAttemptAt: current.add(computeBackoff(nextAttempts)),
            lastError: err.toString(),
          ),
        );
        deferred++;
      }
    }

    return SyncDrainSummary(
      synced: synced,
      deferred: deferred,
      dropped: dropped,
    );
  }
}

/// Snapshot of a post's reaction UI state (for optimistic apply & rollback).
@immutable
class ReactionSnapshot {
  const ReactionSnapshot({
    required this.reaction,
    required this.supportCount,
    required this.opposeCount,
  });

  /// `'support'`, `'against'`, or `null`.
  final String? reaction;
  final int supportCount;
  final int opposeCount;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReactionSnapshot &&
          other.reaction == reaction &&
          other.supportCount == supportCount &&
          other.opposeCount == opposeCount);

  @override
  int get hashCode => Object.hash(reaction, supportCount, opposeCount);
}

enum ReactionActionKind {
  succeeded,
  locked,
  needsHepanLogin,
  accountMismatch,
  failed,
}

/// Result returned by [ReactionCoordinator.toggleReaction].
@immutable
class ReactionActionResult {
  const ReactionActionResult({
    required this.kind,
    required this.snapshot,
    this.outcome,
    this.accountMatch,
    this.syncedToFuckuestc = false,
    this.message,
  });

  final ReactionActionKind kind;
  final ReactionSnapshot snapshot;
  final ReviewOutcome? outcome;
  final AccountMatchResult? accountMatch;
  final bool syncedToFuckuestc;
  final String? message;

  bool get isSuccess => kind == ReactionActionKind.succeeded;
}

/// End-to-end reaction coordinator orchestrating Blueprint §5.1:
/// 1. Direct Hepan session check
/// 2. `bbs_uid` Account Mismatch Guard (blocks `reactions/sync` on mismatch!)
/// 3. Immediate optimistic state update
/// 4. Direct device-IP `POST https://bbs.uestc.edu.cn/_/post/review`
/// 5. Authoritative reconciliation (`added`/`cancelled`/`updated`/`locked`) OR rollback on error
/// 6. Durable enqueue into `pending_reaction_syncs` + silent background drain
class ReactionCoordinator {
  ReactionCoordinator({
    required this.vault,
    required this.hepanClient,
    this.fuckUestcClient,
    required this.store,
    required this.syncWorker,
    DateTime Function()? clock,
  }) : _clock = clock ?? _defaultUtcClock;

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  final SecureVault vault;
  final HepanDirectClient hepanClient;
  final FuckUestcClient? fuckUestcClient;
  final LocalStore store;
  final ReactionSyncWorker syncWorker;
  final DateTime Function() _clock;

  /// Computes optimistic UI state before hitting upstream.
  static ReactionSnapshot computeOptimistic({
    required ReactionSnapshot current,
    required bool support,
  }) {
    final target = support ? 'support' : 'against';
    var sup = current.supportCount;
    var opp = current.opposeCount;

    if (current.reaction == target) {
      // Optimistically cancelling existing reaction.
      if (target == 'support') {
        sup = max(0, sup - 1);
      } else {
        opp = max(0, opp - 1);
      }
      return ReactionSnapshot(
        reaction: null,
        supportCount: sup,
        opposeCount: opp,
      );
    }

    if (current.reaction == 'support' && target == 'against') {
      sup = max(0, sup - 1);
      opp += 1;
    } else if (current.reaction == 'against' && target == 'support') {
      opp = max(0, opp - 1);
      sup += 1;
    } else if (target == 'support') {
      sup += 1;
    } else {
      opp += 1;
    }
    return ReactionSnapshot(
      reaction: target,
      supportCount: sup,
      opposeCount: opp,
    );
  }

  /// Reconciles local counts against the authoritative upstream [ReviewOutcome].
  static ReactionSnapshot reconcileAuthoritative({
    required ReactionSnapshot before,
    required ReviewOutcome outcome,
  }) {
    var sup = before.supportCount;
    var opp = before.opposeCount;
    final target = outcome.support ? 'support' : 'against';

    switch (outcome.status) {
      case ReviewStatus.added:
        if (before.reaction != target) {
          if (target == 'support') {
            sup += 1;
          } else {
            opp += 1;
          }
        }
        return ReactionSnapshot(
          reaction: target,
          supportCount: sup,
          opposeCount: opp,
        );
      case ReviewStatus.cancelled:
        if (before.reaction == 'support' || (before.reaction == null && target == 'support')) {
          sup = max(0, sup - 1);
        } else {
          opp = max(0, opp - 1);
        }
        return ReactionSnapshot(
          reaction: null,
          supportCount: sup,
          opposeCount: opp,
        );
      case ReviewStatus.updated:
        if (target == 'support') {
          if (before.reaction != 'support') sup += 1;
          if (before.reaction == 'against') opp = max(0, opp - 1);
        } else {
          if (before.reaction != 'against') opp += 1;
          if (before.reaction == 'support') sup = max(0, sup - 1);
        }
        return ReactionSnapshot(
          reaction: target,
          supportCount: sup,
          opposeCount: opp,
        );
      case ReviewStatus.locked:
        // Never fabricate a local reaction when locked!
        return ReactionSnapshot(
          reaction: outcome.resolveReaction(previousReaction: before.reaction),
          supportCount: before.supportCount,
          opposeCount: before.opposeCount,
        );
    }
  }

  Future<ReactionActionResult> toggleReaction({
    required int threadId,
    required int postId,
    required bool support,
    required ReactionSnapshot current,
    int? fuckuestcUserId,
    int? boundBbsUid,
    int? bindingId,
    String boundBbsUsername = '',
    bool allowDirectOnlyOnMismatch = false,
    bool allowServerFallback = false,
    void Function(ReactionSnapshot optimistic)? onOptimistic,
    void Function(ReactionSnapshot restored)? onRollback,
    bool triggerBackgroundDrain = true,
  }) async {
    final session = await vault.readHepanSession();
    if (session == null || !session.isValid) {
      if (allowServerFallback &&
          !allowDirectOnlyOnMismatch &&
          fuckUestcClient != null) {
        return _toggleViaServerFallback(
          threadId: threadId,
          postId: postId,
          support: support,
          current: current,
          bindingId: bindingId,
          onOptimistic: onOptimistic,
          onRollback: onRollback,
        );
      }
      return ReactionActionResult(
        kind: ReactionActionKind.needsHepanLogin,
        snapshot: current,
        message: '请先连接清水河畔直连账号，或在网页端绑定河畔账号后再点赞或点踩。',
      );
    }

    final match = HepanAuthService.checkAccountMatch(
      directUid: session.bbsUid,
      directUsername: session.bbsUsername,
      boundUid: boundBbsUid,
      boundUsername: boundBbsUsername,
    );

    if (match.isMismatch && !allowDirectOnlyOnMismatch) {
      return ReactionActionResult(
        kind: ReactionActionKind.accountMismatch,
        snapshot: current,
        accountMatch: match,
        message:
            '本机河畔登录账号（@${match.directUsername} · UID ${match.directUid}）'
            '与站内绑定账号（@${match.boundUsername} · UID ${match.boundUid}）不一致。',
      );
    }

    final optimistic = computeOptimistic(current: current, support: support);
    onOptimistic?.call(optimistic);

    final ReviewOutcome outcome;
    try {
      outcome = await hepanClient.reviewPost(
        threadId: threadId,
        postId: postId,
        support: support,
      );
    } on HepanSessionExpiredException catch (err) {
      // P0-01: Never fall back to a mismatched cloud binding when the user
      // explicitly chose direct-only or local/cloud accounts diverge.
      final canFallbackToServer = allowServerFallback &&
          !allowDirectOnlyOnMismatch &&
          !match.isMismatch &&
          fuckUestcClient != null;
      if (canFallbackToServer) {
        return _toggleViaServerFallback(
          threadId: threadId,
          postId: postId,
          support: support,
          current: current,
          bindingId: bindingId,
          onRollback: onRollback,
        );
      }
      onRollback?.call(current);
      return ReactionActionResult(
        kind: ReactionActionKind.needsHepanLogin,
        snapshot: current,
        accountMatch: match,
        message: err.message,
      );
    } on HepanDirectException catch (err) {
      onRollback?.call(current);
      return ReactionActionResult(
        kind: ReactionActionKind.failed,
        snapshot: current,
        accountMatch: match,
        message: err.message,
      );
    } catch (_) {
      onRollback?.call(current);
      return ReactionActionResult(
        kind: ReactionActionKind.failed,
        snapshot: current,
        accountMatch: match,
        message: '发送评价失败，请稍后重试。',
      );
    }

    final finalSnapshot = reconcileAuthoritative(
      before: current,
      outcome: outcome,
    );

    if (outcome.status == ReviewStatus.locked) {
      onRollback?.call(finalSnapshot);
      return ReactionActionResult(
        kind: ReactionActionKind.locked,
        snapshot: finalSnapshot,
        outcome: outcome,
        accountMatch: match,
        message: '您已评价过本帖，河畔当前已锁定修改。',
      );
    }

    // P2-01: Remote review already succeeded on Hepan — keep the authoritative
    // UI snapshot even if local sync queue persistence throws.
    var enqueued = false;
    if (match.canSyncToFuckuestc) {
      try {
        final now = _clock();
        await store.enqueueReactionSync(
          PendingReactionSync(
            threadId: threadId,
            sourcePostId: '$postId',
            reaction: finalSnapshot.reaction,
            userId: fuckuestcUserId,
            boundBbsUid: boundBbsUid,
            createdAt: now,
            nextAttemptAt: now,
          ),
        );
        enqueued = true;
        if (triggerBackgroundDrain) {
          unawaited(syncWorker.drainOnce());
        }
      } catch (_) {
        enqueued = false;
      }
    }

    return ReactionActionResult(
      kind: ReactionActionKind.succeeded,
      snapshot: finalSnapshot,
      outcome: outcome,
      accountMatch: match,
      syncedToFuckuestc: enqueued,
    );
  }

  Future<ReactionActionResult> _toggleViaServerFallback({
    required int threadId,
    required int postId,
    required bool support,
    required ReactionSnapshot current,
    int? bindingId,
    void Function(ReactionSnapshot optimistic)? onOptimistic,
    void Function(ReactionSnapshot restored)? onRollback,
  }) async {
    final optimistic = computeOptimistic(current: current, support: support);
    onOptimistic?.call(optimistic);

    try {
      final resp = await fuckUestcClient!.reactViaServer(
        threadId: threadId,
        sourcePostId: '$postId',
        support: support,
        bindingId: bindingId,
      );
      final statusStr = jsonStringOr(resp['status']).toLowerCase();
      final rawRx = jsonString(resp['user_reaction'] ?? resp['reaction']);
      final nextRx =
          (rawRx == 'support' || rawRx == 'against') ? rawRx : null;
      final nextSnap = ReactionSnapshot(
        reaction: nextRx,
        supportCount: jsonInt(resp['support_count']) ?? optimistic.supportCount,
        opposeCount: jsonInt(resp['oppose_count']) ?? optimistic.opposeCount,
      );
      if (statusStr == 'locked' || statusStr == 'already_reviewed') {
        final lockedSnap = ReactionSnapshot(
          reaction: nextRx ?? current.reaction,
          supportCount: jsonInt(resp['support_count']) ?? current.supportCount,
          opposeCount: jsonInt(resp['oppose_count']) ?? current.opposeCount,
        );
        onRollback?.call(lockedSnap);
        return ReactionActionResult(
          kind: ReactionActionKind.locked,
          snapshot: lockedSnap,
          message: '您已评价过本帖，河畔当前已锁定修改。',
        );
      }
      return ReactionActionResult(
        kind: ReactionActionKind.succeeded,
        snapshot: nextSnap,
        syncedToFuckuestc: true,
      );
    } on FuckUestcApiException catch (err) {
      onRollback?.call(current);
      if (err.code == 'BBS_ACCOUNT_NOT_BOUND' ||
          err.code == 'BBS_CRED_EXPIRED' ||
          err.statusCode == 428) {
        return ReactionActionResult(
          kind: ReactionActionKind.needsHepanLogin,
          snapshot: current,
          message: err.message,
        );
      }
      return ReactionActionResult(
        kind: ReactionActionKind.failed,
        snapshot: current,
        message: err.message,
      );
    } catch (_) {
      onRollback?.call(current);
      return ReactionActionResult(
        kind: ReactionActionKind.failed,
        snapshot: current,
        message: '发送评价失败，请稍后重试。',
      );
    }
  }
}
