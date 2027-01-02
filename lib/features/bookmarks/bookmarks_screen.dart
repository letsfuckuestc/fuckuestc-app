import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

part 'bookmarks_pane.dart';
part 'bookmarks_pane_actions.dart';
part 'bookmarks_pane_view.dart';
part 'history_pane.dart';
part 'history_pane_view.dart';

/// Bookmarks (type tabs / valid sorts / tags / notes / undo remove / batch ops
/// / export) & Reading History (pagination / undo delete / mark-read / clear
/// all) screen with full Web parity.
class BookmarksScreen extends ConsumerStatefulWidget {
  const BookmarksScreen({super.key, this.initialTab = 'bookmarks'});

  final String initialTab;

  @override
  ConsumerState<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends ConsumerState<BookmarksScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 2,
      initialIndex: widget.initialTab == 'history' ? 1 : 0,
      vsync: this,
    );
  }

  @override
  void didUpdateWidget(covariant BookmarksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      _tabController.index = widget.initialTab == 'history' ? 1 : 0;
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Column(
      children: <Widget>[
        SafeArea(
          bottom: false,
          child: Container(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: TabBar(
              controller: _tabController,
              tabs: const <Tab>[
                Tab(text: '收藏'),
                Tab(text: '阅读历史'),
              ],
            ),
          ),
        ),
        Expanded(
          child: XAnimatedTabView(
            controller: _tabController,
            children: const <Widget>[
              _BookmarksListPane(),
              _HistoryListPane(),
            ],
          ),
        ),
      ],
    );
  }
}

class _CompactFilterPill extends StatelessWidget {
  const _CompactFilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.accentStyle = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool accentStyle;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final bg = selected
        ? (accentStyle ? palette.accentSoft : palette.surfaceElevated)
        : Colors.transparent;
    final fg = selected
        ? (accentStyle ? palette.accent : palette.inkPrimary)
        : palette.inkSecondary;

    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: fg,
            fontFeatures: XTheme.tabularFigures,
          ),
        ),
      ),
    );
  }
}
