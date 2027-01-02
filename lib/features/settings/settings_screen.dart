import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/state/notifications_keepalive_providers.dart';
import '../../shared/widgets/x_account_switcher_sheet.dart';
import '../../shared/widgets/x_avatar.dart';
import '../../shared/widgets/x_display_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_toast.dart';
import '../../shared/widgets/x_update_dialog.dart';
import 'preferences_sections.dart';

part 'settings_preferences_sections.dart';
part 'settings_tabs_primary.dart';
part 'settings_tabs_system.dart';

const List<String> _kTabLabels = <String>[
  '外观与阅读',
  '账号与河畔',
  '内容与推荐',
  '网络与缓存',
  '关于与更新',
];

String _clientReportSubtitle({
  required bool localEnabled,
  required bool serverEnabled,
  required bool isTrusted,
  required bool isAuthenticated,
}) {
  if (!localEnabled) {
    return '已关闭 · 仅本地展示本机 IP 直连结果，不向归档服务器上报';
  }
  if (!isAuthenticated) {
    return '已开启 · 登录归档账号并开启河畔直连后，可信用户访问帖子会自动更新归档';
  }
  if (!serverEnabled) {
    return '已开启 · 服务端总开关当前已关闭，暂不上报';
  }
  if (!isTrusted) {
    return '服务端已开启 · 当前账号暂未加入可信上报白名单';
  }
  return '已开启（可信用户）· 本机 IP 获取帖子详情后自动同步更新归档与赞踩';
}

/// Full Web-parity Settings screen featuring:
/// 1. X Display (Light / Dim / Lights Out + 6 Accents)
/// 2. Reading Preferences (font scale, card density, posts/page)
/// 3. Dual-account & Cloud Hepan Binding shortcuts
/// 4. Persistent Disk Media/Avatar Cache stats & purge + offline sync queue
/// 5. Content Filters (7-bit `hide_mask`) & Style Guardrails (5-bit `guard_mask`)
/// 6. Feed Switches, Topics / 10-D Styles, & Ranking Presets / Core Knobs / Profile
/// 7. Forum & Author Mute/Follow Moderation
/// 8. Dual-channel Split Proxy Router
/// 9. Auto Update & Changelog (`/changelog`)
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

abstract class _SettingsScreenStateBase extends ConsumerState<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _c1ProxyUrlController = TextEditingController();
  final TextEditingController _c2ProxyUrlController = TextEditingController();
  bool _syncedControllers = false;
  int _pendingSyncCount = 0;
  String? _proxyError;

  // Remote synced preferences state
  bool _prefsLoading = false;
  bool _prefsBusy = false;
  bool _showCoreRankingKnobs = false;
  UserPreferencesState _userPrefs = const UserPreferencesState();
  ForumModerationPreferences _forumPrefs = const ForumModerationPreferences();
  AuthorPreferencesState _authorPrefs = const AuthorPreferencesState();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _kTabLabels.length, vsync: this);
    unawaited(_refreshPendingCount());
    unawaited(_loadRemotePreferences());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _c1ProxyUrlController.dispose();
    _c2ProxyUrlController.dispose();
    super.dispose();
  }

  Future<void> _refreshPendingCount() async {
    final pending =
        await ref.read(localStoreProvider).listPendingReactionSyncs();
    if (mounted) {
      setState(() => _pendingSyncCount = pending.length);
    }
  }

  Future<void> _loadRemotePreferences() async {
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated) return;
    if (mounted) setState(() => _prefsLoading = true);
    try {
      final client = ref.read(fuckUestcClientProvider);
      final results = await Future.wait<dynamic>(<Future<dynamic>>[
        client.fetchUserPreferencesState().then<UserPreferencesState?>(
              (v) => v,
              onError: (_, __) => null,
            ),
        client
            .fetchForumModerationPreferences()
            .then<ForumModerationPreferences?>(
              (v) => v,
              onError: (_, __) => null,
            ),
        client.fetchAuthorPreferencesState().then<AuthorPreferencesState?>(
              (v) => v,
              onError: (_, __) => null,
            ),
      ]);
      if (!mounted) return;
      setState(() {
        if (results[0] is UserPreferencesState) {
          _userPrefs = results[0] as UserPreferencesState;
        }
        if (results[1] is ForumModerationPreferences) {
          _forumPrefs = results[1] as ForumModerationPreferences;
        }
        if (results[2] is AuthorPreferencesState) {
          _authorPrefs = results[2] as AuthorPreferencesState;
        }
        _prefsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _prefsLoading = false);
    }
  }

  Future<void> _updateTagMask(int nextMask) async {
    final prev = _userPrefs.hideMask;
    setState(() => _userPrefs = _userPrefs.copyWith(hideMask: nextMask));
    if (!ref.read(authSessionProvider).isAuthenticated) return;
    try {
      final saved =
          await ref.read(fuckUestcClientProvider).updateTagHideMask(nextMask);
      if (mounted) {
        setState(() => _userPrefs = _userPrefs.copyWith(hideMask: saved));
      }
    } catch (_) {
      if (mounted) {
        setState(() => _userPrefs = _userPrefs.copyWith(hideMask: prev));
        ref
            .read(xToastProvider.notifier)
            .show('保存标签过滤偏好失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _updateGuardMask(int nextMask) async {
    final prev = _userPrefs.styleGuardMask;
    setState(
      () => _userPrefs = _userPrefs.copyWith(styleGuardMask: nextMask),
    );
    if (!ref.read(authSessionProvider).isAuthenticated) return;
    try {
      final saved = await ref
          .read(fuckUestcClientProvider)
          .updateStyleGuardMask(nextMask);
      if (mounted) {
        setState(
          () => _userPrefs = _userPrefs.copyWith(styleGuardMask: saved),
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _userPrefs = _userPrefs.copyWith(styleGuardMask: prev),
        );
        ref
            .read(xToastProvider.notifier)
            .show('保存内容护栏失败', kind: XToastKind.error);
      }
    }
  }

  Future<void> _applyRankingUpdate({
    String? preset,
    Map<String, dynamic>? overrides,
    bool reset = false,
    bool resetImplicitOnly = false,
    String? scope,
    String? toastMessage,
  }) async {
    if (!ref.read(authSessionProvider).isAuthenticated) {
      ref.read(xToastProvider.notifier).show(
            '请先登录正式账号以同步推荐偏好',
            kind: XToastKind.warning,
          );
      return;
    }
    setState(() => _prefsBusy = true);
    try {
      await ref.read(fuckUestcClientProvider).updateRankingPreferences(
            preset: preset,
            overrides: overrides,
            reset: reset,
            resetImplicitOnly: resetImplicitOnly,
            scope: scope,
          );
      await _loadRemotePreferences();
      if (mounted && toastMessage != null) {
        ref.read(xToastProvider.notifier).show(
              toastMessage,
              kind: XToastKind.success,
            );
      }
    } on FuckUestcApiException catch (err) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.error,
            );
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '更新推荐算法偏好失败',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _prefsBusy = false);
    }
  }

  Future<void> _saveProxyConfig(DualProxyConfig current) async {
    final nextC1 = current.fuckuestc.copyWith(
      customUrl: _c1ProxyUrlController.text.trim(),
    );
    final nextC2 = current.hepanDirect.copyWith(
      customUrl: _c2ProxyUrlController.text.trim(),
    );
    final err1 = nextC1.validate();
    final err2 = nextC2.validate();
    if (err1 != null || err2 != null) {
      setState(() => _proxyError = err1 ?? err2);
      return;
    }
    setState(() => _proxyError = null);
    await ref
        .read(dualProxyConfigProvider.notifier)
        .update(DualProxyConfig(fuckuestc: nextC1, hepanDirect: nextC2));
    ref.read(xToastProvider.notifier).show(
          '双通道代理路由已保存并立即生效',
          kind: XToastKind.success,
        );
  }
}

class _SettingsScreenState extends _SettingsScreenStateBase
    with
        _SettingsPreferencesSectionsMixin,
        _SettingsTabsPrimaryMixin,
        _SettingsTabsSystemMixin {
  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final session = ref.watch(authSessionProvider);
    final readingPrefs = ref.watch(readingPreferencesProvider);
    final proxy = ref.watch(dualProxyConfigProvider);
    final forumsAsync = ref.watch(forumsDirectoryProvider);

    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.isAuthenticated != next.isAuthenticated &&
          next.isAuthenticated) {
        unawaited(_loadRemotePreferences());
      }
    });

    if (!_syncedControllers) {
      _c1ProxyUrlController.text = proxy.fuckuestc.customUrl;
      _c2ProxyUrlController.text = proxy.hepanDirect.customUrl;
      _syncedControllers = true;
    }

    final forumNamesById = <int, String>{
      for (final f in forumsAsync.valueOrNull ?? const <ForumItem>[])
        f.forumId: f.forumName,
    };

    return Scaffold(
      backgroundColor: palette.surface,
      body: Column(
        children: <Widget>[
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Row(
                    children: <Widget>[
                      Text(
                        '设置',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: palette.inkPrimary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        'v${config.appVersion}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    ],
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: palette.divider)),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: <Tab>[
                      for (final label in _kTabLabels) Tab(text: label),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: XAnimatedTabView(
              controller: _tabController,
              children: <Widget>[
                _buildAppearanceTab(palette),
                _buildAccountTab(palette, session, readingPrefs),
                _buildContentTab(palette, session, forumNamesById),
                _buildNetworkTab(palette, config, proxy),
                _buildAboutTab(palette, config),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RankingSliderRow extends StatefulWidget {
  const _RankingSliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.valueLabel,
    required this.onChangeEnd,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String valueLabel;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_RankingSliderRow> createState() => _RankingSliderRowState();
}

class _RankingSliderRowState extends State<_RankingSliderRow> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final shown = (_dragging ?? widget.value).clamp(widget.min, widget.max);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              widget.label,
              style: TextStyle(fontSize: 13, color: palette.inkPrimary),
            ),
            const Spacer(),
            Text(
              _dragging != null ? shown.toStringAsFixed(2) : widget.valueLabel,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: palette.accent,
                fontFeatures: XTheme.tabularFigures,
              ),
            ),
          ],
        ),
        Slider(
          value: shown,
          min: widget.min,
          max: widget.max,
          divisions: widget.divisions,
          onChanged: (v) => setState(() => _dragging = v),
          onChangeEnd: (v) {
            setState(() => _dragging = null);
            widget.onChangeEnd(v);
          },
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: palette.inkPrimary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: TextStyle(fontSize: 12.5, color: palette.inkSecondary),
        ),
      ],
    );
  }
}

class _ProxyEndpointCard extends StatelessWidget {
  const _ProxyEndpointCard({
    required this.title,
    required this.hostHint,
    required this.config,
    required this.urlController,
    required this.onModeChanged,
  });

  final String title;
  final String hostHint;
  final ProxyEndpointConfig config;
  final TextEditingController urlController;
  final ValueChanged<ProxyMode> onModeChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            hostHint,
            style: TextStyle(
              fontSize: 12,
              fontFamily: 'monospace',
              color: palette.inkSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final mode in ProxyMode.values)
                ChoiceChip(
                  label: Text(mode.label),
                  selected: config.mode == mode,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onModeChanged(mode),
                ),
            ],
          ),
          if (config.mode == ProxyMode.custom) ...<Widget>[
            const SizedBox(height: 10),
            TextField(
              controller: urlController,
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:7890 或 socks5://127.0.0.1:1080',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
