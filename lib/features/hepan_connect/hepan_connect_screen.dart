import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_mismatch_dialog.dart';
import '../../shared/widgets/x_toast.dart';

/// Direct Qingshuihepan (`https://bbs.uestc.edu.cn`) connection & health manager:
/// - Live health status card (green / amber / red indicator + direct device-IP guarantee)
/// - Tab 1: Native Discuz Form Login (default on Linux & available everywhere;
///   zero password persistence!)
/// - Tab 2: Built-in WebView Login (full Android IDAS + captcha + native HttpOnly
///   cookie handoff via `com.fuckuestc.app/hepan_cookies`, plus manual Cookie
///   fallback on desktop)
/// - Automatic `bbs_uid` account mismatch conflict resolution dialog
class HepanConnectScreen extends ConsumerStatefulWidget {
  const HepanConnectScreen({super.key});

  @override
  ConsumerState<HepanConnectScreen> createState() => _HepanConnectScreenState();
}

class _HepanConnectScreenState extends ConsumerState<HepanConnectScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _cookieController = TextEditingController();

  WebViewController? _webController;
  bool _obscurePassword = true;
  bool _busy = false;
  bool _suggestWebView = false;
  String? _error;

  bool get _supportsEmbeddedWebView =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  void initState() {
    super.initState();
    // Default to WebView tab on Android; default to native Form login on Linux/desktop.
    _tabController = TabController(
      length: 2,
      initialIndex: _supportsEmbeddedWebView ? 0 : 1,
      vsync: this,
    );
    if (_supportsEmbeddedWebView) {
      _initWebView();
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  void _initWebView() {
    final config = ref.read(appConfigProvider);
    final loginUrl =
        '${config.normalizedHepanOrigin}${HepanAuthService.loginPath}';
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) {
            final uri = Uri.tryParse(url);
            if (uri != null &&
                uri.host.toLowerCase() == config.hepanUri.host.toLowerCase() &&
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
    if (_busy) return;
    final authService = ref.read(hepanAuthServiceProvider);
    final rawCookie = await authService.extractAndroidWebViewCookies();
    if (rawCookie == null || rawCookie.isEmpty) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = await authService.adoptCookiesAndVerify(
        rawCookie,
      );
      await authService.clearAndroidWebViewCookies();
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
      final session = await ref
          .read(hepanAuthServiceProvider)
          .loginWithPassword(username: username, password: password);
      // Immediately scrub password field from memory/UI.
      _passwordController.clear();
      await _onSessionEstablished(session);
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

  Future<void> _onSessionEstablished(HepanDirectSession session) async {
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
      final choice = await showAccountMismatchDialog(context, match: match);
      if (!mounted) return;
      if (choice == MismatchResolution.reloginBoundAccount) {
        await ref.read(authSessionProvider.notifier).disconnectHepan();
        ref.read(xToastProvider.notifier).show(
              '已断开错登账号，请使用站内绑定账号重登',
              kind: XToastKind.warning,
            );
        return;
      }
    }

    if (mounted) {
      ref.read(xToastProvider.notifier).show(
            '河畔直连成功：@${session.bbsUsername} (UID ${session.bbsUid})',
            kind: XToastKind.success,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final authState = ref.watch(authSessionProvider);
    final hepan = authState.hepanSession;
    final match = authState.accountMatch;

    final statusColor = switch (authState.hepanHealth) {
      HepanHealthStatus.connectedMatched => palette.statusConnected,
      HepanHealthStatus.connectedWarning => palette.statusWarning,
      HepanHealthStatus.disconnected => palette.statusError,
    };

    return Scaffold(
      backgroundColor: palette.surface,
      appBar: AppBar(
        title: const Text('清水河畔直连'),
      ),
      body: Column(
        children: <Widget>[
          // Live Health Status Card
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Container(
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
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hepan != null
                              ? '已直连 @${hepan.bbsUsername} · UID ${hepan.bbsUid}'
                              : '未连接清水河畔直连会话',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: palette.inkPrimary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ),
                      if (hepan != null)
                        TextButton(
                          onPressed: () async {
                            await ref
                                .read(authSessionProvider.notifier)
                                .disconnectHepan();
                            ref.read(xToastProvider.notifier).show('已断开河畔直连');
                          },
                          child: const Text('断开'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    hepan != null
                        ? '通道：${hepan.authChannel} · 刷新于 ${formatShortDate(hepan.refreshedAt.toLocal())} · 凭据仅存于系统安全保险库并仅发往 bbs.uestc.edu.cn。'
                        : '所有点赞、点踩、回复和实时校验由你的本机 IP 直发 https://bbs.uestc.edu.cn，零服务端代发。',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.42,
                      color: palette.inkSecondary,
                    ),
                  ),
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
                              final choice = await showAccountMismatchDialog(
                                context,
                                match: match,
                              );
                              if (choice ==
                                      MismatchResolution.reloginBoundAccount &&
                                  mounted) {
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
            ),
          ),

          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.statusError.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _error!,
                      style: TextStyle(
                        fontSize: 13,
                        color: palette.statusError,
                      ),
                    ),
                    if (_suggestWebView) ...<Widget>[
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () => _tabController.animateTo(0),
                        child: const Text('切换至 WebView / Cookie 登录 →'),
                      ),
                    ],
                  ],
                ),
              ),
            ),

          TabBar(
            controller: _tabController,
            tabs: const <Tab>[
              Tab(text: 'WebView / IDAS 登录'),
              Tab(text: '账号密码直登'),
            ],
          ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: <Widget>[
                // Tab 1: WebView on Android / Cookie Handoff fallback on Linux/Desktop
                _buildWebViewTab(context),
                // Tab 2: Clean Native Discuz Form Login
                _buildFormLoginTab(context),
              ],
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

    // Desktop Linux / Windows / Test fallback
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: palette.divider),
            ),
            child: Text(
              '桌面端推荐使用右侧「账号密码直登」（零外部 WebView 依赖）。若账号仅能通过 IDAS 校园统一认证或图形验证码登录，可在浏览器登录 bbs.uestc.edu.cn 后粘贴该域名 Cookie 完成一次性换票。',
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
                : const Text('验证 Cookie 并建立河畔直连'),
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
              hintText: '仅用于本机直连登录，绝不落盘',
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
          const SizedBox(height: 10),
          Text(
            '安全承诺：密码仅驻留本次请求内存，换票完成后立即丢弃；绝不会发送至 bbs.fuckuestc.com。',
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
