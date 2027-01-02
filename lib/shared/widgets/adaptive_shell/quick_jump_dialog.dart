import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import 'shell_nav_config.dart';

/// Quick Jump / Search modal opened by desktop CTA button or mobile bottom slot.
Future<void> showQuickJumpDialog(BuildContext context) {
  final reduced = kReducedMotionGate(context);
  final controller = TextEditingController();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '直达帖子',
    barrierColor: context.xPalette.scrim,
    transitionDuration: reduced ? Duration.zero : kStandardDuration,
    pageBuilder: (ctx, _, __) {
      return StatefulBuilder(
        builder: (ctx, setModalState) {
          final palette = ctx.xPalette;
          final target = parseThreadJumpTarget(controller.text);
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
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
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Text(
                              '直达归档帖 / 检索',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: palette.inkPrimary,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('x_quick_jump_field'),
                          controller: controller,
                          autofocus: true,
                          onChanged: (_) => setModalState(() {}),
                          onSubmitted: (raw) {
                            final t = parseThreadJumpTarget(raw);
                            Navigator.of(ctx).pop();
                            if (t != null) {
                              context.push(t.toAppRoute());
                            } else if (raw.trim().isNotEmpty) {
                              context.go(
                                '/explore?q=${Uri.encodeQueryComponent(raw.trim())}',
                              );
                            }
                          },
                          decoration: const InputDecoration(
                            hintText: '粘贴河畔链接、tid=2513226、goto/42058027 或关键词…',
                            prefixIcon: Icon(Icons.search_rounded),
                          ),
                        ),
                        if (target != null) ...<Widget>[
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            key: const Key('x_quick_jump_action_btn'),
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              context.push(target.toAppRoute());
                            },
                            icon: const Icon(Icons.bolt_rounded, size: 18),
                            label: Text(formatJumpTargetLabel(target)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
    transitionBuilder: (ctx, animation, _, child) {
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
  ).whenComplete(controller.dispose);
}
