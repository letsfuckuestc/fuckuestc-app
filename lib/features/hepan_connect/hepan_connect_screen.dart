import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/core.dart';
import '../../core/network/account_parity_api.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_toast.dart';

part 'hepan_connect_actions.dart';
part 'hepan_connect_status_cards.dart';
part 'hepan_connect_tabs.dart';

/// Unified Qingshuihepan Cloud Binding (B8) & Device-Local Direct Session screen:
/// - Top status area clearly separates:
///   1) Cloud Server Binding (`GET /api/app/bbs-binding`, explicit green badge
///      when `savedPasswordEnabled == true`, visibility toggle, clear-password,
///      and unbind controls)
///   2) Optional Device-Local Direct Session (`bbs.uestc.edu.cn` direct IP)
/// - Tab 1: Cloud Hepan Binding with mandatory double-confirmation dialog before
///   enabling/submitting `save_password: true, confirm_save_password: true`
/// - Tab 2: Device-Local Discuz Form Login (zero password persistence)
/// - Tab 3: Device-Local WebView / Manual Cookie Handoff
class HepanConnectScreen extends ConsumerStatefulWidget {
  const HepanConnectScreen({super.key});

  @override
  ConsumerState<HepanConnectScreen> createState() => _HepanConnectScreenState();
}

abstract class _HepanConnectScreenStateBase
    extends ConsumerState<HepanConnectScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  void _initWebView();

  // Cloud binding form controllers
  final TextEditingController _cloudUserController = TextEditingController();
  final TextEditingController _cloudPassController = TextEditingController();
  bool _cloudObscure = true;
  bool _cloudShowPublic = true;
  bool _cloudSavePassword = false;
  bool _cloudSavePasswordConfirmed = false;
  bool _cloudBusy = false;
  bool _cloudLoading = false;
  bool _didPrefillCloudUser = false;
  bool _didPrefillDirectUser = false;
  String? _cloudError;
  BbsBindingStatusResponse? _cloudStatus;

  // Direct session form controllers
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _cookieController = TextEditingController();

  WebViewController? _webController;
  bool _obscurePassword = true;
  bool _localSavePassword = true;
  bool _busy = false;
  bool _suggestWebView = false;
  String? _error;

  bool get _supportsEmbeddedWebView =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
    );
    if (_supportsEmbeddedWebView) {
      _initWebView();
    }
    unawaited(_loadCloudBindingStatus());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _cloudUserController.dispose();
    _cloudPassController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  Future<void> _loadCloudBindingStatus() async {
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated) {
      if ((session.bbsBinding != null || session.bbsBindings.isNotEmpty) &&
          mounted) {
        setState(() {
          _cloudStatus = BbsBindingStatusResponse(
            binding: session.bbsBinding,
            bindings: session.bbsBindings,
            maxBindings: session.bootstrap?.maxBbsBindings,
          );
          if (session.bbsBinding != null) {
            _cloudShowPublic = session.bbsBinding!.showBbsAccount;
          }
        });
      }
      return;
    }
    if (mounted) {
      setState(() => _cloudLoading = true);
    }
    try {
      final resp = await ref.read(fuckUestcClientProvider).fetchAppBbsBinding();
      if (!mounted) return;
      setState(() {
        _cloudStatus = resp;
        _cloudLoading = false;
        if (resp.binding != null) {
          _cloudShowPublic = resp.binding!.showBbsAccount;
          if (!_didPrefillCloudUser &&
              _cloudUserController.text.isEmpty &&
              resp.binding!.bbsUsername.isNotEmpty) {
            _cloudUserController.text = resp.binding!.bbsUsername;
            _didPrefillCloudUser = true;
          }
        }
      });
      ref.read(authSessionProvider.notifier).updateBootstrapBindings(resp);
    } catch (_) {
      if (mounted) {
        setState(() => _cloudLoading = false);
      }
    }
  }

  Future<bool> _showSavePasswordConfirmDialog({required bool isSubmit}) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final palette = ctx.xPalette;
        return AlertDialog(
          title: const Row(
            children: <Widget>[
              Icon(Icons.shield_outlined, size: 22),
              SizedBox(width: 8),
              Expanded(child: Text('确认保存河畔密码到服务端？')),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '开启后，你的清水河畔独立密码将经服务端加密保存，用于：',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: palette.inkPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '• 在 Android / Linux / Windows / 网页全端自动续期河畔会话\n'
                '• 无需在每台设备重复登录即可直接点赞、点踩与回帖\n'
                '• 随时可在本页一键「清除已保存密码」或「解绑河畔账号」',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: palette.inkSecondary,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('暂不保存'),
            ),
            FilledButton(
              key: const Key('confirm_save_password_btn'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(isSubmit ? '确认加密保存并绑定' : '我已了解，确认开启'),
            ),
          ],
        );
      },
    );
    return confirmed == true;
  }

  Future<void> _onToggleSavePassword(bool nextValue) async {
    if (!nextValue) {
      setState(() {
        _cloudSavePassword = false;
        _cloudSavePasswordConfirmed = false;
      });
      return;
    }
    final ok = await _showSavePasswordConfirmDialog(isSubmit: false);
    if (!mounted) return;
    setState(() {
      _cloudSavePassword = ok;
      _cloudSavePasswordConfirmed = ok;
    });
  }

  Future<void> _submitCloudBinding() async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '离线演示模式无法修改云端绑定，请先登录正式账号',
            kind: XToastKind.warning,
          );
      return;
    }
    final username = _cloudUserController.text.trim();
    final password = _cloudPassController.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _cloudError = '请输入清水河畔用户名和独立密码。');
      return;
    }

    var confirmedFlag = false;
    if (_cloudSavePassword) {
      // Mandatory explicit double-confirmation right before transmitting
      // password with save_password=true.
      final ok = await _showSavePasswordConfirmDialog(isSubmit: true);
      if (!mounted) return;
      if (!ok) return;
      confirmedFlag = true;
      setState(() => _cloudSavePasswordConfirmed = true);
    }

    setState(() {
      _cloudBusy = true;
      _cloudError = null;
    });

    try {
      final resp = await ref.read(fuckUestcClientProvider).bindAppBbsAccount(
            bbsUsername: username,
            bbsPassword: password,
            savePassword: _cloudSavePassword,
            confirmSavePassword: confirmedFlag,
            showPublicBinding: _cloudShowPublic,
          );
      _cloudPassController.clear();
      if (!mounted) return;
      setState(() {
        _cloudStatus = resp;
        _cloudBusy = false;
        _cloudError = null;
      });
      ref.read(authSessionProvider.notifier).updateBootstrapBindings(resp);
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            _cloudSavePassword
                ? '云端绑定成功，已加密保存河畔密码并全端生效'
                : '云端河畔账号绑定成功',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _cloudBusy = false;
        _cloudError = err.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cloudBusy = false;
        _cloudError = '云端绑定河畔账号失败，请检查账号密码或稍后重试。';
      });
    }
  }

  Future<void> _switchCloudBinding(BbsBindingInfo target) async {
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show('演示模式不可修改云端设置');
      return;
    }
    setState(() => _cloudBusy = true);
    try {
      await ref.read(authSessionProvider.notifier).switchActiveHepanAccount(
            bindingId: target.id > 0 ? target.id : null,
            bbsUid: target.bbsUid,
          );
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      await _loadCloudBindingStatus();
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已切换当前河畔账号为 @${target.bbsUsername}',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            '切换河畔账号失败',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _toggleCloudVisibility(
    BbsBindingInfo target,
    bool showPublic,
  ) async {
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show('演示模式不可修改云端设置');
      return;
    }
    setState(() => _cloudBusy = true);
    try {
      final updated = await ref
          .read(fuckUestcClientProvider)
          .setAppBbsBindingVisibility(
            showPublic,
            bindingId: target.id > 0 ? target.id : null,
            bbsUid: target.bbsUid,
          );
      if (!mounted) return;
      setState(() {
        _cloudBusy = false;
        if (target.isPrimary) _cloudShowPublic = showPublic;
      });
      if (updated != null && target.isPrimary) {
        ref.read(authSessionProvider.notifier).updateBootstrapBinding(updated);
      }
      await _loadCloudBindingStatus();
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            showPublic ? '已开启公开展示河畔绑定身份' : '已隐藏公开河畔绑定身份',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            '更新公开状态失败',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _clearCloudSavedPassword(BbsBindingInfo target) async {
    if (ref.read(authSessionProvider).isDemoMode) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('清除 @${target.bbsUsername} 服务端已保存密码？'),
        content: const Text(
          '清除后服务端将不再保留该河畔账号密码，当前绑定关系仍会保留；若会话过期需重新绑定或使用本机直连。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认清除密码'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _cloudBusy = true);
    try {
      await ref.read(fuckUestcClientProvider).clearAppBbsSavedPassword(
            bindingId: target.id > 0 ? target.id : null,
            bbsUid: target.bbsUid,
          );
      if (!mounted) return;
      setState(() {
        _cloudBusy = false;
        if (target.isPrimary) {
          _cloudSavePassword = false;
          _cloudSavePasswordConfirmed = false;
        }
      });
      await _loadCloudBindingStatus();
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            '已清除 @${target.bbsUsername} 服务端保存的河畔密码',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            '清除密码失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _unbindCloudAccount(BbsBindingInfo target) async {
    if (ref.read(authSessionProvider).isDemoMode) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('解绑 @${target.bbsUsername}？'),
        content: const Text(
          '解绑后服务端将移除该河畔账号的绑定记录及已保存加密凭据；本机直连会话不会自动清除。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认解绑'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _cloudBusy = true);
    try {
      final resp = await ref.read(fuckUestcClientProvider).unbindAppBbsAccount(
            bindingId: target.id > 0 ? target.id : null,
            bbsUid: target.bbsUid,
          );
      if (!mounted) return;
      setState(() {
        _cloudBusy = false;
        _cloudSavePassword = false;
        _cloudSavePasswordConfirmed = false;
        _cloudStatus = resp;
      });
      ref.read(authSessionProvider.notifier).updateBootstrapBindings(resp);
      unawaited(ref.read(authSessionProvider.notifier).refreshBootstrap());
      ref.read(xToastProvider.notifier).show(
            '已解绑清水河畔账号 @${target.bbsUsername}',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _cloudBusy = false);
      ref.read(xToastProvider.notifier).show(
            '解绑河畔账号失败',
            kind: XToastKind.error,
          );
    }
  }
}

class _HepanConnectScreenState extends _HepanConnectScreenStateBase
    with
        _HepanConnectActionsMixin,
        _HepanConnectStatusCardsMixin,
        _HepanConnectTabsMixin {
  @override
  Widget build(BuildContext context) => _buildConnectScaffold(context);
}

class _HepanTabBarDelegate extends SliverPersistentHeaderDelegate {
  const _HepanTabBarDelegate({
    required this.tabBar,
    required this.backgroundColor,
    required this.dividerColor,
  });

  final TabBar tabBar;
  final Color backgroundColor;
  final Color dividerColor;

  @override
  double get minExtent => tabBar.preferredSize.height + 1;

  @override
  double get maxExtent => tabBar.preferredSize.height + 1;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border(bottom: BorderSide(color: dividerColor)),
      ),
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _HepanTabBarDelegate oldDelegate) {
    return backgroundColor != oldDelegate.backgroundColor ||
        dividerColor != oldDelegate.dividerColor;
  }
}
