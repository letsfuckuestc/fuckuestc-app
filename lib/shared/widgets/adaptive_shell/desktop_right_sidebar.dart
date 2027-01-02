import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import '../../state/app_state.dart';
import '../x_account_switcher_sheet.dart';
import '../x_display_dialog.dart';
import '../x_pressable.dart';
import 'shell_nav_config.dart';

class DesktopRightSidebar extends ConsumerStatefulWidget {
  const DesktopRightSidebar({
    super.key,
    required this.searchController,
    required this.searchFocusNode,
  });

  final TextEditingController searchController;
  final FocusNode searchFocusNode;

  @override
  ConsumerState<DesktopRightSidebar> createState() =>
      _DesktopRightSidebarState();
}

class _DesktopRightSidebarState extends ConsumerState<DesktopRightSidebar> {
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.searchController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.searchController.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final next = widget.searchController.text;
    if (next != _query) {
      setState(() => _query = next);
    }
  }

  void _submit() {
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return;
    final jump = parseThreadJumpTarget(trimmed);
    if (jump != null) {
      context.push(jump.toAppRoute());
      return;
    }
    context.go('/explore?q=${Uri.encodeQueryComponent(trimmed)}');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final session = ref.watch(authSessionProvider);
    final hotAsync = ref.watch(hotlistProvider('now'));
    final jumpTarget = parseThreadJumpTarget(_query);
    final dotColor = hepanDotColor(palette, session);
    final binding = session.bbsBinding;
    final cloudSavedReady = binding?.savedPasswordEnabled == true;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 10, 8, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // X-style Crisp Bordered Search Pill
            TextField(
              controller: widget.searchController,
              focusNode: widget.searchFocusNode,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
              style: TextStyle(fontSize: 14.5, color: palette.inkPrimary),
              decoration: InputDecoration(
                filled: true,
                fillColor: palette.surface,
                hintText: '搜索帖子或粘贴河畔链接 (/)',
                hintStyle: TextStyle(
                  fontSize: 14.5,
                  color: palette.inkSecondary,
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: palette.borderStrong),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: palette.borderStrong),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(999),
                  borderSide: BorderSide(color: palette.accent, width: 1.5),
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  size: 19,
                  color: palette.inkSecondary,
                ),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: widget.searchController.clear,
                      )
                    : null,
              ),
            ),

            // Instant Jump Tile when URL / tid / goto / pid detected
            if (jumpTarget != null) ...<Widget>[
              const SizedBox(height: 8),
              Material(
                color: palette.accentSoft,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => context.push(jumpTarget.toAppRoute()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 11,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.bolt_rounded,
                          size: 18,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            formatJumpTargetLabel(jumpTarget),
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Card 1: 今日热榜 (pure surface + 1px divider + 20px X title)
            Container(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Text(
                      '今日热榜',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                  hotAsync.when(
                    data: (items) {
                      if (items.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                          child: Text(
                            '登录后实时查看清水河畔今日热榜',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: palette.inkSecondary,
                            ),
                          ),
                        );
                      }
                      final top = items.take(5).toList(growable: false);
                      return Column(
                        children: <Widget>[
                          for (final item in top)
                            XHoverSurface(
                              onTap: () =>
                                  context.push('/thread/${item.threadId}'),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      item.forumName.isEmpty
                                          ? '热议趋势'
                                          : '${item.forumName} · 趋势',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: palette.inkSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item.subject,
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: palette.inkPrimary,
                                        height: 1.32,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${item.replyCount} 条回复',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: palette.inkSecondary,
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          InkWell(
                            borderRadius: const BorderRadius.vertical(
                              bottom: Radius.circular(16),
                            ),
                            onTap: () => context.go('/explore'),
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 12, 16, 14),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  '显示更多',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                    color: palette.accent,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                    loading: () => const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                    error: (_, __) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                      child: Text(
                        '热榜加载失败，请稍后刷新',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Card 2: 河畔直连状态 (pure surface + X monochrome black pill CTA)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: dotColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '河畔直连状态',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            color: palette.inkPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '外观显示',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => showXDisplayDialog(context),
                        icon: Icon(
                          Icons.palette_outlined,
                          size: 18,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (session.hepanSession == null && cloudSavedReady)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color:
                              palette.statusConnected.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '云端河畔已就绪',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: palette.statusConnected,
                          ),
                        ),
                      ),
                    ),
                  Text(
                    session.hepanSession != null
                        ? '本机 IP 直连：@${session.hepanSession!.bbsUsername} · UID ${session.hepanSession!.bbsUid}'
                        : (cloudSavedReady
                            ? '云端河畔已就绪：@${binding!.bbsUsername} · UID ${binding.bbsUid}'
                            : (binding != null
                                ? '已绑定 @${binding.bbsUsername} · UID ${binding.bbsUid}'
                                : '赞 / 踩 / 回复优先由本机 IP 直发原站。')),
                    style: TextStyle(
                      fontSize: 13.5,
                      height: 1.4,
                      color: palette.inkSecondary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      FilledButton(
                        onPressed: () => context.push('/hepan-connect'),
                        style: FilledButton.styleFrom(
                          backgroundColor: palette.inkPrimary,
                          foregroundColor: palette.surface,
                          shape: const StadiumBorder(),
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Text(
                          session.hepanSession != null
                              ? '管理直连'
                              : (cloudSavedReady
                                  ? '管理绑定'
                                  : (binding != null ? '开启直连' : '连接河畔')),
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => context.push('/tools'),
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                          side: BorderSide(color: palette.divider),
                          foregroundColor: palette.inkPrimary,
                          minimumSize: const Size(0, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          textStyle: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: const Text('河畔助手'),
                      ),
                      if (session.hasMultipleHepanAccounts)
                        OutlinedButton(
                          onPressed: () =>
                              showHepanAccountSwitcherSheet(context),
                          style: OutlinedButton.styleFrom(
                            shape: const StadiumBorder(),
                            side: BorderSide(color: palette.divider),
                            foregroundColor: palette.inkPrimary,
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            textStyle: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: Text(
                            '切换 (${session.totalDistinctHepanAccounts})',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(
                spacing: 10,
                runSpacing: 4,
                children: <Widget>[
                  GestureDetector(
                    onTap: () => context.push('/tools'),
                    child: Text(
                      '河畔助手',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => context.push('/uptime'),
                    child: Text(
                      '服务状态',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => context.push('/changelog'),
                    child: Text(
                      '版本记录',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () => showXDisplayDialog(context),
                    child: Text(
                      '外观显示',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: palette.inkSecondary,
                      ),
                    ),
                  ),
                  Text(
                    '© 清水河畔',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: palette.inkTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
