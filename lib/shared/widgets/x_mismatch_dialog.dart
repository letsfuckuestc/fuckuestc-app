import 'package:flutter/material.dart';

import '../../core/core.dart';

/// User resolution choice when device-local direct Hepan `bbs_uid` does not
/// match the `bbs_uid` bound on `bbs.fuckuestc.com`.
enum MismatchResolution {
  switchBoundAccount,
  reloginBoundAccount,
  directOnlyWithoutSync,
  cancel,
}

/// Shows the `bbs_uid` account mismatch conflict resolution dialog protecting
/// the user's FuckUESTC likes ledger from cross-account pollution.
Future<MismatchResolution> showAccountMismatchDialog(
  BuildContext context, {
  required AccountMatchResult match,
  bool canSwitchBoundToDirect = false,
}) async {
  final reduced = kReducedMotionGate(context);
  final result = await showGeneralDialog<MismatchResolution>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '账号不一致提醒',
    barrierColor: context.xPalette.scrim,
    transitionDuration: reduced ? Duration.zero : kStandardDuration,
    pageBuilder: (ctx, _, __) {
      final palette = ctx.xPalette;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Material(
              color: palette.surface,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: palette.divider),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.warning_amber_rounded,
                          color: palette.statusWarning,
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '河畔账号不一致（防串号保护）',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: palette.inkPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '检测到本机直连登录的清水河畔账号与站内绑定账号不同，已自动阻断向站内「赞过」账本同步，防止大小号串账：',
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.48,
                        color: palette.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: palette.divider),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '本机河畔直连：@${match.directUsername} · UID ${match.directUid}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '站内绑定账号：@${match.boundUsername} · UID ${match.boundUid}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkSecondary,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (canSwitchBoundToDirect) ...<Widget>[
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(
                            MismatchResolution.switchBoundAccount,
                          ),
                          child: Text(
                            '切换当前绑定账号为 @${match.directUsername.isEmpty ? 'UID ${match.directUid}' : match.directUsername}',
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: canSwitchBoundToDirect
                          ? OutlinedButton(
                              onPressed: () => Navigator.of(ctx).pop(
                                MismatchResolution.reloginBoundAccount,
                              ),
                              child: Text(
                                '切换并重登 @${match.boundUsername.isEmpty ? 'UID ${match.boundUid}' : match.boundUsername}',
                              ),
                            )
                          : FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(
                                MismatchResolution.reloginBoundAccount,
                              ),
                              child: Text(
                                '切换并重登 @${match.boundUsername.isEmpty ? 'UID ${match.boundUid}' : match.boundUsername}',
                              ),
                            ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(
                          MismatchResolution.directOnlyWithoutSync,
                        ),
                        child: const Text('仅本次直发河畔（不同步至站内赞过）'),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () =>
                            Navigator.of(ctx).pop(MismatchResolution.cancel),
                        child: const Text('取消'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      if (reduced) return child;
      final curved = CurvedAnimation(parent: animation, curve: kEaseOut);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: kModalEntryScale, end: 1.0)
              .animate(curved),
          child: child,
        ),
      );
    },
  );
  return result ?? MismatchResolution.cancel;
}
