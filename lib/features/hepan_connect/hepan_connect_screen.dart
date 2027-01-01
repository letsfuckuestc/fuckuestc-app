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

class _HepanConnectScreenState extends ConsumerState<HepanConnectScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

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

  void _initWebView() {
    final config = ref.read(appConfigProvider);
    final loginUrl =
        '${config.normalizedHepanOrigin}${HepanAuthService.loginPath}';
    final hepanHost = config.hepanUri.host.toLowerCase();
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            final allowed = host == hepanHost ||
                host == 'idas.uestc.edu.cn' ||
                host.endsWith('.uestc.edu.cn');
            return allowed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageFinished: (url) {
            final uri = Uri.tryParse(url);
            if (uri != null &&
                uri.host.toLowerCase() == hepanHost &&
                !url.contains('action=login')) {
              unawaited(_tryExtractAndroidWebViewCookies());
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(loginUrl));
    _webController = controller;
  }

  Future<void> _tryExtractAndroidWebViewCookies() async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final authService = ref.read(hepanAuthServiceProvider);
      final rawCookie = await authService.extractAndroidWebViewCookies();
      if (!mounted) return;
      if (rawCookie == null || rawCookie.isEmpty) {
        setState(() => _busy = false);
        return;
      }

      final session = await authService.adoptCookiesAndVerify(rawCookie);
      await authService.clearAndroidWebViewCookies();
      if (!mounted) return;
      await _onSessionEstablished(session);
    } on HepanAuthException catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '读取 WebView 登录态失败，请确认已在清水河畔完成登录。';
        });
      }
    }
  }

  Future<void> _submitFormLogin() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入河畔用户名和独立密码。');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _suggestWebView = false;
    });

    try {
      final session = await ref.read(hepanAuthServiceProvider).loginWithPassword(
            username: username,
            password: password,
            savePasswordLocally: _localSavePassword,
          );
      _passwordController.clear();
      await _onSessionEstablished(
        session,
        savedPasswordLocally: _localSavePassword,
      );
    } on HepanAuthException catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err.message;
          _suggestWebView = err.suggestWebView;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '直连清水河畔失败，请检查网络或河畔直连代理配置。';
        });
      }
    }
  }

  Future<void> _submitManualCookie() async {
    final cookie = _cookieController.text.trim();
    if (cookie.isEmpty) {
      setState(() => _error = '请粘贴来自 bbs.uestc.edu.cn 的 Cookie 字符串。');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    try {
      final session = await ref
          .read(hepanAuthServiceProvider)
          .adoptCookiesAndVerify(cookie, authChannel: 'manual_cookie');
      _cookieController.clear();
      await _onSessionEstablished(session);
    } on HepanAuthException catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '换取新版河畔授权令牌失败，请检查 Cookie 是否有效。';
        });
      }
    }
  }

  Future<void> _onSessionEstablished(
    HepanDirectSession session, {
    bool savedPasswordLocally = false,
  }) async {
    ref.read(authSessionProvider.notifier).setHepanSession(session);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = null;
    });

    final authState = ref.read(authSessionProvider);
    final match = HepanAuthService.checkAccountMatch(
      directUid: session.bbsUid,
      directUsername: session.bbsUsername,
      boundUid: authState.boundBbsUid,
      boundUsername: authState.boundBbsUsername,
    );

    if (match.isMismatch) {
      final hasMatchingCloud = authState.bbsBindings
          .any((b) => b.bbsUid == session.bbsUid);
      final choice = await showAccountMismatchDialog(
        context,
        match: match,
        canSwitchBoundToDirect: hasMatchingCloud,
      );
      if (!mounted) return;
      if (choice == MismatchResolution.switchBoundAccount && hasMatchingCloud) {
        await ref
            .read(authSessionProvider.notifier)
            .switchActiveHepanAccount(bbsUid: session.bbsUid);
        unawaited(_loadCloudBindingStatus());
        if (mounted) {
          ref.read(xToastProvider.notifier).show(
                '已将当前河畔身份切换至 @${session.bbsUsername}',
                kind: XToastKind.success,
              );
        }
        return;
      }
      if (choice == MismatchResolution.reloginBoundAccount) {
        await ref
            .read(authSessionProvider.notifier)
            .disconnectHepanAccount(session.bbsUid);
        ref.read(xToastProvider.notifier).show(
              '已断开错登账号，请使用站内绑定账号重登',
              kind: XToastKind.warning,
            );
        return;
      }
    }

    if (mounted) {
      ref.read(xToastProvider.notifier).show(
            savedPasswordLocally
                ? '河畔直连成功：@${session.bbsUsername}（已本机加密保存密码）'
                : '河畔直连成功：@${session.bbsUsername} (UID ${session.bbsUid})',
            kind: XToastKind.success,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final authState = ref.watch(authSessionProvider);
    final hepan = authState.hepanSession;
    final bindings = _cloudStatus != null &&
            _cloudStatus!.effectiveBindings.isNotEmpty
        ? _cloudStatus!.effectiveBindings
        : authState.bbsBindings;
    final maxBindings = _cloudStatus != null
        ? _cloudStatus!.maxBindings
        : authState.bootstrap?.maxBbsBindings;
    final binding = _cloudStatus?.binding ??
        authState.bbsBinding ??
        (bindings.isNotEmpty ? bindings.first : null);
    final directAccounts = authState.hepanDirectAccounts.isNotEmpty
        ? authState.hepanDirectAccounts
        : (hepan != null
            ? <HepanDirectAccountEntry>[
                HepanDirectAccountEntry(session: hepan),
              ]
            : const <HepanDirectAccountEntry>[]);
    final match = authState.accountMatch;

    if (!_didPrefillDirectUser &&
        _usernameController.text.isEmpty &&
        binding != null &&
        binding.bbsUsername.isNotEmpty) {
      _usernameController.text = binding.bbsUsername;
      _didPrefillDirectUser = true;
    }
    if (!_didPrefillCloudUser &&
        _cloudUserController.text.isEmpty &&
        binding != null &&
        binding.bbsUsername.isNotEmpty) {
      _cloudUserController.text = binding.bbsUsername;
      _didPrefillCloudUser = true;
    }

    return Scaffold(
      backgroundColor: palette.surface,
      body: NestedScrollView(
        headerSliverBuilder: (context, _) => <Widget>[
          SliverAppBar(
            pinned: true,
            title: const Text('清水河畔直连'),
            actions: <Widget>[
              IconButton(
                tooltip: '刷新绑定状态',
                onPressed: _cloudLoading ? null : _loadCloudBindingStatus,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                children: <Widget>[
                  // Card 1: Multi-Account Cloud Server Hepan Bindings
                  _buildCloudStatusCard(
                    context,
                    palette,
                    binding: binding,
                    bindings: bindings,
                    maxBindings: maxBindings,
                  ),
                  const SizedBox(height: 10),
                  // Card 2: Multi-Account Device-Local Direct Sessions
                  _buildDirectStatusCard(
                    context,
                    palette,
                    hepan: hepan,
                    directAccounts: directAccounts,
                    activeDirectUid: authState.hepanVaultState.activeBbsUid ??
                        hepan?.bbsUid,
                    binding: binding,
                    bindings: bindings,
                    match: match,
                  ),
                ],
              ),
            ),
          ),
          SliverPersistentHeader(
            pinned: true,
            delegate: _HepanTabBarDelegate(
              backgroundColor: palette.surface,
              dividerColor: palette.divider,
              tabBar: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: const <Tab>[
                  Tab(text: '云端绑定河畔'),
                  Tab(text: '本机直连（密码）'),
                  Tab(text: 'WebView / Cookie'),
                ],
              ),
            ),
          ),
        ],
        body: XAnimatedTabView(
          controller: _tabController,
          enableTouchSwipe: false,
          children: <Widget>[
            _buildCloudBindingTab(
              context,
              palette,
              binding: binding,
              bindings: bindings,
              maxBindings: maxBindings,
            ),
            _buildFormLoginTab(context),
            _buildWebViewTab(context),
          ],
        ),
      ),
    );
  }

  Widget _buildCloudStatusCard(
    BuildContext context,
    XPalette palette, {
    required BbsBindingInfo? binding,
    required List<BbsBindingInfo> bindings,
    required int? maxBindings,
  }) {
    final hasLimit = maxBindings != null && maxBindings > 0;
    final canAddMore = !hasLimit || bindings.length < maxBindings;
    final savedPw = binding?.savedPasswordEnabled ?? false;
    final hasSession = binding?.hasServerSession ?? false;
    final dotColor = binding == null
        ? palette.inkTertiary
        : (savedPw || hasSession
            ? palette.statusConnected
            : palette.statusWarning);

    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: savedPw
              ? palette.statusConnected.withValues(alpha: 0.45)
              : palette.divider,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    bindings.length > 1
                        ? (hasLimit
                            ? '云端河畔绑定（${bindings.length}/$maxBindings · 可切换多账号）'
                            : '云端河畔绑定（已绑 ${bindings.length} 个 · 可切换多账号）')
                        : (binding != null
                            ? '云端河畔绑定：@${binding.bbsUsername} · UID ${binding.bbsUid}'
                            : '云端河畔绑定：未绑定'),
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ),
                if (canAddMore)
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: _cloudBusy
                        ? null
                        : () {
                            _didPrefillCloudUser = true;
                            _cloudUserController.clear();
                            _cloudPassController.clear();
                            _tabController.animateTo(0);
                          },
                    child: const Text('+ 添加账号'),
                  ),
                if (_cloudLoading)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (savedPw)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: palette.statusConnected.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: palette.statusConnected.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.verified_user_rounded,
                      size: 16,
                      color: palette.statusConnected,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '服务端已保存河畔密码，可直接点赞/回复，免每台设备重登',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: palette.statusConnected,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (binding != null && hasSession)
              Text(
                '服务端会话当前有效，可直接点赞/回复；若需免过期自动续期，可在下方「云端绑定河畔」重新勾选保存密码。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.inkSecondary,
                ),
              )
            else if (binding != null)
              Text(
                '已绑定河畔身份，但服务端未保存密码且会话已过期。可在下方重新绑定并选择是否保存密码，或使用本机直连。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.statusWarning,
                ),
              )
            else
              Text(
                hasLimit
                    ? '最多支持绑定 $maxBindings 个清水河畔账号并随时一键切换；各账号的挂时长与自动水水相互独立运行。'
                    : '支持绑定多个清水河畔账号并随时一键切换（不限数量）；各账号的挂时长与自动水水相互独立运行。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: palette.inkSecondary,
                ),
              ),
            if (bindings.length > 1) ...<Widget>[
              const SizedBox(height: 10),
              for (var i = 0; i < bindings.length; i++) ...<Widget>[
                Divider(color: palette.divider, height: 1),
                _buildCloudBindingRow(palette, bindings[i]),
              ],
            ] else if (binding != null) ...<Widget>[
              const SizedBox(height: 10),
              Divider(color: palette.divider, height: 1),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text(
                  '公开展示绑定身份',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  binding.showBbsAccount
                      ? '其他登录用户可在个人资料中看到你的河畔绑定标识'
                      : '已对其他用户隐藏河畔绑定标识',
                  style: TextStyle(fontSize: 12, color: palette.inkSecondary),
                ),
                value: binding.showBbsAccount,
                onChanged: _cloudBusy
                    ? null
                    : (v) => _toggleCloudVisibility(binding, v),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (binding.savedPasswordEnabled)
                    OutlinedButton.icon(
                      onPressed: _cloudBusy
                          ? null
                          : () => _clearCloudSavedPassword(binding),
                      icon: const Icon(Icons.key_off_outlined, size: 16),
                      label: const Text('清除已保存密码'),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.statusError,
                      side: BorderSide(
                        color: palette.statusError.withValues(alpha: 0.45),
                      ),
                    ),
                    onPressed:
                        _cloudBusy ? null : () => _unbindCloudAccount(binding),
                    icon: const Icon(Icons.link_off_rounded, size: 16),
                    label: const Text('解绑河畔账号'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCloudBindingRow(XPalette palette, BbsBindingInfo item) {
    final rowDot = item.savedPasswordEnabled || item.hasServerSession
        ? palette.statusConnected
        : palette.statusWarning;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: rowDot,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '@${item.bbsUsername} · UID ${item.bbsUid}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight:
                        item.isPrimary ? FontWeight.w800 : FontWeight.w600,
                    color: palette.inkPrimary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
              if (item.isPrimary)
                Text(
                  '当前活跃',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.accent,
                  ),
                )
              else
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed:
                      _cloudBusy ? null : () => _switchCloudBinding(item),
                  child: const Text('切换为主账号'),
                ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            '${item.savedPasswordEnabled ? '已存密自动续期' : (item.hasServerSession ? '会话有效' : '会话已过期')} · '
            '${item.showBbsAccount ? '公开展示' : '已隐藏'}',
            style: TextStyle(fontSize: 12, color: palette.inkSecondary),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: _cloudBusy
                    ? null
                    : () => _toggleCloudVisibility(item, !item.showBbsAccount),
                child: Text(item.showBbsAccount ? '设为隐藏' : '公开展示'),
              ),
              if (item.savedPasswordEnabled)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed:
                      _cloudBusy ? null : () => _clearCloudSavedPassword(item),
                  child: const Text('清密'),
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: palette.statusError,
                  side: BorderSide(
                    color: palette.statusError.withValues(alpha: 0.45),
                  ),
                ),
                onPressed: _cloudBusy ? null : () => _unbindCloudAccount(item),
                child: const Text('解绑'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDirectStatusCard(
    BuildContext context,
    XPalette palette, {
    required HepanDirectSession? hepan,
    required List<HepanDirectAccountEntry> directAccounts,
    required int? activeDirectUid,
    required BbsBindingInfo? binding,
    required List<BbsBindingInfo> bindings,
    required AccountMatchResult? match,
  }) {
    final directDotColor = hepan == null
        ? palette.inkTertiary
        : (match != null && match.isMismatch
            ? palette.statusWarning
            : palette.statusConnected);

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
          Row(
            children: <Widget>[
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: directDotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  directAccounts.length > 1
                      ? '本机直连会话（${directAccounts.length} 个 · 本机 IP）'
                      : (hepan != null
                          ? '本机直连会话：@${hepan.bbsUsername} · UID ${hepan.bbsUid}'
                          : '本机直连会话（可选 · 走本机 IP）：未连接'),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () {
                  _didPrefillDirectUser = true;
                  _usernameController.clear();
                  _passwordController.clear();
                  _tabController.animateTo(1);
                },
                child: Text(directAccounts.isEmpty ? '去连接' : '+ 新增'),
              ),
            ],
          ),
          if (directAccounts.isEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              binding != null && binding.hasServerSession
                  ? '当前已由云端绑定自动处理点赞/回复；仅当你希望由本机 IP 直发原站、本机多号挂时长或拉取实时最新楼层时，才需建立本机直连。'
                  : '建立本机直连后，点赞、点踩、回复、实时刷楼与 IPv4 挂时长将由你的设备 IP 直接发往 bbs.uestc.edu.cn。',
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: palette.inkSecondary,
              ),
            ),
          ] else ...<Widget>[
            const SizedBox(height: 6),
            for (var i = 0; i < directAccounts.length; i++) ...<Widget>[
              if (i > 0) Divider(color: palette.divider, height: 1),
              _buildDirectAccountRow(
                palette,
                entry: directAccounts[i],
                isActive: directAccounts[i].bbsUid == activeDirectUid ||
                    directAccounts.length == 1,
                showHeaderName: directAccounts.length > 1,
              ),
            ],
          ],
          if (match != null && match.isMismatch) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.statusWarning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: palette.statusWarning.withValues(alpha: 0.5),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: palette.statusWarning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'UID 不一致：本机 ${match.directUid} ≠ 站内绑定 ${match.boundUid}，已暂停同步站内「赞过」。',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.inkPrimary,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final hasMatchCloud =
                          bindings.any((b) => b.bbsUid == match.directUid);
                      final choice = await showAccountMismatchDialog(
                        context,
                        match: match,
                        canSwitchBoundToDirect: hasMatchCloud,
                      );
                      if (!mounted) return;
                      if (choice == MismatchResolution.switchBoundAccount &&
                          hasMatchCloud) {
                        await ref
                            .read(authSessionProvider.notifier)
                            .switchActiveHepanAccount(bbsUid: match.directUid);
                        unawaited(_loadCloudBindingStatus());
                      } else if (choice ==
                          MismatchResolution.reloginBoundAccount) {
                        await ref
                            .read(authSessionProvider.notifier)
                            .disconnectHepan();
                      }
                    },
                    child: const Text('处理'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDirectAccountRow(
    XPalette palette, {
    required HepanDirectAccountEntry entry,
    required bool isActive,
    required bool showHeaderName,
  }) {
    final s = entry.session;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: showHeaderName ? 8 : 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (showHeaderName)
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '@${s.bbsUsername} · UID ${s.bbsUid}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                      color: palette.inkPrimary,
                      fontFeatures: XTheme.tabularFigures,
                    ),
                  ),
                ),
                if (isActive)
                  Text(
                    '当前活跃',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  )
                else
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    onPressed: () async {
                      await ref
                          .read(authSessionProvider.notifier)
                          .switchActiveHepanAccount(bbsUid: s.bbsUid);
                      unawaited(_loadCloudBindingStatus());
                      if (mounted) {
                        ref.read(xToastProvider.notifier).show(
                              '已切换活跃河畔账号为 @${s.bbsUsername}',
                              kind: XToastKind.success,
                            );
                      }
                    },
                    child: const Text('切换'),
                  ),
              ],
            ),
          Text(
            '通道：${s.authChannel} · 刷新于 ${formatShortDate(s.refreshedAt.toLocal())}'
            '${entry.hasSavedPassword ? ' · 本机已加密存密（自动重登）' : ' · 未存密码'}',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: entry.hasSavedPassword
                  ? palette.statusConnected
                  : palette.inkSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              if (entry.hasSavedPassword)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () async {
                    await ref
                        .read(authSessionProvider.notifier)
                        .clearHepanLocalPassword(s.bbsUid);
                    if (mounted) {
                      ref.read(xToastProvider.notifier).show(
                            '已清除 @${s.bbsUsername} 的本机加密密码',
                          );
                    }
                  },
                  child: const Text('清除本机密码'),
                ),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () async {
                  await ref
                      .read(authSessionProvider.notifier)
                      .disconnectHepanAccount(s.bbsUid);
                  if (mounted) {
                    ref.read(xToastProvider.notifier).show(
                          '已断开 @${s.bbsUsername} 本机直连',
                        );
                  }
                },
                child: const Text('断开'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCloudBindingTab(
    BuildContext context,
    XPalette palette, {
    required BbsBindingInfo? binding,
    required List<BbsBindingInfo> bindings,
    required int? maxBindings,
  }) {
    final hasLimit = maxBindings != null && maxBindings > 0;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_cloudError != null) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: palette.statusError.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _cloudError!,
                style: TextStyle(fontSize: 13, color: palette.statusError),
              ),
            ),
          ],
          TextField(
            key: const Key('x_cloud_hepan_username_field'),
            controller: _cloudUserController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '清水河畔用户名',
              hintText: '输入要绑定的河畔账号名',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('x_cloud_hepan_password_field'),
            controller: _cloudPassController,
            obscureText: _cloudObscure,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitCloudBinding(),
            decoration: InputDecoration(
              labelText: '河畔独立密码',
              hintText: '用于服务端验证绑定身份',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _cloudObscure = !_cloudObscure),
                icon: Icon(
                  _cloudObscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: palette.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: palette.divider),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                SwitchListTile(
                  key: const Key('x_cloud_show_public_switch'),
                  title: const Text(
                    '公开展示绑定身份',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '在站内资料页展示已验证的清水河畔账号标识',
                    style: TextStyle(fontSize: 12, color: palette.inkSecondary),
                  ),
                  value: _cloudShowPublic,
                  onChanged: _cloudBusy
                      ? null
                      : (v) => setState(() => _cloudShowPublic = v),
                ),
                Divider(color: palette.divider, height: 1),
                SwitchListTile(
                  key: const Key('x_cloud_save_password_switch'),
                  title: const Text(
                    '保存密码到服务端',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    _cloudSavePassword && _cloudSavePasswordConfirmed
                        ? '已二次确认：服务端加密保存，支持全端自动续期点赞/回帖'
                        : '可选：加密保存于服务端以支持全端免重登自动续期（需二次确认）',
                    style: TextStyle(
                      fontSize: 12,
                      color: _cloudSavePassword
                          ? palette.statusConnected
                          : palette.inkSecondary,
                    ),
                  ),
                  value: _cloudSavePassword,
                  onChanged: _cloudBusy ? null : _onToggleSavePassword,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 46,
            child: FilledButton(
              key: const Key('x_cloud_bind_submit_btn'),
              onPressed: _cloudBusy ? null : _submitCloudBinding,
              child: _cloudBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      bindings.isEmpty
                          ? '验证并绑定到云端账号'
                          : (hasLimit
                              ? '验证并添加 / 更新河畔绑定（${bindings.length}/$maxBindings）'
                              : '验证并添加 / 更新河畔绑定（已绑 ${bindings.length} 个）'),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebViewTab(BuildContext context) {
    final palette = context.xPalette;
    if (_supportsEmbeddedWebView && _webController != null) {
      return Column(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            color: palette.surfaceElevated,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '支持 IDAS 统一身份认证与验证码，登录回河畔首页自动提取 Cookie。',
                    style: TextStyle(fontSize: 12, color: palette.inkSecondary),
                  ),
                ),
                TextButton(
                  onPressed: _busy ? null : _tryExtractAndroidWebViewCookies,
                  child: const Text('我已登录，立即同步'),
                ),
              ],
            ),
          ),
          Expanded(child: WebViewWidget(controller: _webController!)),
        ],
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_error != null) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: palette.statusError.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _error!,
                style: TextStyle(fontSize: 13, color: palette.statusError),
              ),
            ),
          ],
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.divider),
            ),
            child: Text(
              '桌面端推荐使用「云端绑定河畔」或「本机直连（密码）」。若账号仅能通过 IDAS 统一认证或图形验证码登录，可在浏览器登录 bbs.uestc.edu.cn 后粘贴该域名 Cookie 完成一次性换票。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.inkSecondary,
              ),
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _cookieController,
            maxLines: 3,
            decoration: const InputDecoration(
              hintText: '粘贴 bbs.uestc.edu.cn 请求头中的 Cookie…',
            ),
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _busy ? null : _submitManualCookie,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('验证 Cookie 并建立本机直连'),
          ),
        ],
      ),
    );
  }

  Widget _buildFormLoginTab(BuildContext context) {
    final palette = context.xPalette;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_error != null) ...<Widget>[
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: palette.statusError.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    _error!,
                    style: TextStyle(fontSize: 13, color: palette.statusError),
                  ),
                  if (_suggestWebView) ...<Widget>[
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => _tabController.animateTo(2),
                      child: const Text('切换至 WebView / Cookie 登录 →'),
                    ),
                  ],
                ],
              ),
            ),
          ],
          TextField(
            key: const Key('x_hepan_username_field'),
            controller: _usernameController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '清水河畔账号名',
              hintText: '输入河畔用户名',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('x_hepan_password_field'),
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitFormLogin(),
            decoration: InputDecoration(
              labelText: '河畔独立密码',
              hintText: _localSavePassword
                  ? '仅存于本机系统加密保险库，用于过期自动重登'
                  : '仅用于本次登录，绝不落盘',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Material(
            color: palette.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: palette.divider),
            ),
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              key: const Key('x_hepan_local_save_password_switch'),
              title: const Text(
                '本机加密保存密码（自动重登）',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                _localSavePassword
                    ? (!kIsWeb && Platform.isLinux
                        ? '按本机设备特征加密并仅存于当前用户 0600 私有凭据文件，过期自动重登，绝不上传至 bbs.fuckuestc.com'
                        : '密码经系统安全保险库加密后仅存于本机，直连会话过期时自动重登，绝不上传至 bbs.fuckuestc.com')
                    : '关闭后本次密码仅驻留内存，换票完成后立即丢弃',
                style: TextStyle(
                  fontSize: 12,
                  color: _localSavePassword
                      ? palette.statusConnected
                      : palette.inkSecondary,
                ),
              ),
              value: _localSavePassword,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _localSavePassword = v),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _localSavePassword
                ? '安全说明：本机加密密码仅用于直连 bbs.uestc.edu.cn 自动续期，支持多账号独立保存与一键清除，绝不会发送至 bbs.fuckuestc.com。'
                : '安全承诺：本机直连密码仅驻留本次请求内存，换票完成后立即丢弃；绝不会发送至 bbs.fuckuestc.com。',
            style: TextStyle(fontSize: 12, color: palette.inkSecondary),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 46,
            child: FilledButton(
              onPressed: _busy ? null : _submitFormLogin,
              child: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('直连清水河畔并验证身份'),
            ),
          ),
        ],
      ),
    );
  }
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
