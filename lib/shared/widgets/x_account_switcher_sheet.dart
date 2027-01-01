import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../state/app_state.dart';
import '../state/notifications_keepalive_providers.dart';
import 'x_avatar.dart';
import 'x_toast.dart';

const Color _kSwitcherXBlue = Color(0xFF1D9BF0);

class _HepanSwitchCandidate {
  const _HepanSwitchCandidate({
    required this.bbsUid,
    required this.bbsUsername,
    this.binding,
    this.directEntry,
  });

  final int bbsUid;
  final String bbsUsername;
  final BbsBindingInfo? binding;
  final HepanDirectAccountEntry? directEntry;
}

/// Opens a minimal X-style bottom sheet allowing instant 1-tap switching
/// across all bound/direct Qingshuihepan accounts while leaving every account's
/// background online-time keepalive and auto-water schedules running independently.
Future<bool> showHepanAccountSwitcherSheet(
  BuildContext context, {
  VoidCallback? onSwitched,
}) async {
  var switched = false;
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _HepanAccountSwitcherBody(
      onSwitched: () {
        switched = true;
        onSwitched?.call();
      },
    ),
  );
  return switched;
}

class _HepanAccountSwitcherBody extends ConsumerStatefulWidget {
  const _HepanAccountSwitcherBody({this.onSwitched});

  final VoidCallback? onSwitched;

  @override
  ConsumerState<_HepanAccountSwitcherBody> createState() =>
      _HepanAccountSwitcherBodyState();
}

class _HepanAccountSwitcherBodyState
    extends ConsumerState<_HepanAccountSwitcherBody> {
  int? _switchingUid;

  List<_HepanSwitchCandidate> _buildCandidates(AuthSessionState session) {
    final byUid = <int, _HepanSwitchCandidate>{};
    for (final b in session.bbsBindings) {
      if (b.bbsUid <= 0) continue;
      byUid[b.bbsUid] = _HepanSwitchCandidate(
        bbsUid: b.bbsUid,
        bbsUsername: b.bbsUsername,
        binding: b,
      );
    }
    for (final d in session.hepanDirectAccounts) {
      if (d.bbsUid <= 0) continue;
      final existing = byUid[d.bbsUid];
      byUid[d.bbsUid] = _HepanSwitchCandidate(
        bbsUid: d.bbsUid,
        bbsUsername: existing?.bbsUsername.isNotEmpty == true
            ? existing!.bbsUsername
            : d.bbsUsername,
        binding: existing?.binding,
        directEntry: d,
      );
    }
    final activeUid = session.boundBbsUid ?? session.hepanSession?.bbsUid;
    final list = byUid.values.toList(growable: true);
    list.sort((a, b) {
      final aActive = a.bbsUid == activeUid ? 0 : 1;
      final bActive = b.bbsUid == activeUid ? 0 : 1;
      if (aActive != bActive) return aActive.compareTo(bActive);
      return a.bbsUid.compareTo(b.bbsUid);
    });
    return list;
  }

  Future<void> _select(_HepanSwitchCandidate item) async {
    if (_switchingUid != null) return;
    setState(() => _switchingUid = item.bbsUid);
    try {
      await ref.read(authSessionProvider.notifier).switchActiveHepanAccount(
            bindingId: item.binding?.id,
            bbsUid: item.bbsUid,
          );
      unawaited(ref.read(unreadNotificationCountProvider.notifier).refresh());
      if (!mounted) return;
      widget.onSwitched?.call();
      Navigator.of(context).pop();
      ref.read(xToastProvider.notifier).show(
            '已切换当前河畔账号为 @${item.bbsUsername}',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _switchingUid = null);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _switchingUid = null);
      ref.read(xToastProvider.notifier).show(
            '切换河畔账号失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  String _subtitleFor(_HepanSwitchCandidate item) {
    final parts = <String>['UID ${item.bbsUid}'];
    if (item.binding != null) {
      if (item.binding!.savedPasswordEnabled) {
        parts.add('云端已存密');
      } else if (item.binding!.hasServerSession) {
        parts.add('云端有效');
      } else {
        parts.add('云端已绑定');
      }
    }
    if (item.directEntry != null) {
      parts.add(item.directEntry!.hasSavedPassword ? '本机直连·自动重登' : '本机直连');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final candidates = _buildCandidates(session);
    final activeCloudUid = session.boundBbsUid;
    final activeDirectUid = session.hepanSession?.bbsUid;

    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: palette.divider)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: palette.divider,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '切换清水河畔账号',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: palette.inkPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '切换仅改变当前回帖、赞踩与通知身份，各号挂时长与水水继续独立运行',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(color: palette.divider, height: 1),
            if (candidates.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  '暂未绑定或直连任何清水河畔账号',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: palette.inkSecondary),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  separatorBuilder: (_, __) =>
                      Divider(color: palette.divider, height: 1),
                  itemBuilder: (context, idx) {
                    final item = candidates[idx];
                    final isCloudActive =
                        activeCloudUid != null && item.bbsUid == activeCloudUid;
                    final isDirectActive = activeDirectUid != null &&
                        item.bbsUid == activeDirectUid;
                    final cloudAligned =
                        item.binding == null || isCloudActive;
                    final directAligned =
                        item.directEntry == null || isDirectActive;
                    final isFullyActive =
                        (isCloudActive || isDirectActive) &&
                            cloudAligned &&
                            directAligned;
                    final busy = _switchingUid == item.bbsUid;
                    final statusSuffix = (!isFullyActive && isCloudActive)
                        ? ' · 仅云端当前'
                        : (!isFullyActive && isDirectActive)
                            ? ' · 仅本机当前'
                            : '';
                    return ListTile(
                      enabled: _switchingUid == null,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: XAvatar(
                        name: item.bbsUsername,
                        authorId: item.bbsUid,
                        size: 40,
                      ),
                      title: Text(
                        '@${item.bbsUsername}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: isFullyActive
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: palette.inkPrimary,
                        ),
                      ),
                      subtitle: Text(
                        '${_subtitleFor(item)}$statusSuffix',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                      trailing: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : (isFullyActive
                              ? const Icon(
                                  Icons.check_circle_rounded,
                                  color: _kSwitcherXBlue,
                                  size: 22,
                                )
                              : null),
                      onTap: isFullyActive
                          ? () => Navigator.of(context).pop()
                          : () => _select(item),
                    );
                  },
                ),
              ),
            Divider(color: palette.divider, height: 1),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              leading: Icon(Icons.add_circle_outline_rounded, color: palette.accent),
              title: Text(
                (session.bootstrap?.hasMaxBbsBindings ?? false)
                    ? '添加或管理河畔账号（${session.bbsBindings.length}/${session.bootstrap!.maxBbsBindings}）'
                    : '添加或管理河畔账号（已绑 ${session.bbsBindings.length} 个）',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: palette.accent,
                  fontFeatures: XTheme.tabularFigures,
                ),
              ),
              onTap: () {
                Navigator.of(context).pop();
                context.push('/hepan-connect');
              },
            ),
          ],
        ),
      ),
    );
  }
}
