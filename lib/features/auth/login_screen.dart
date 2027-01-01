import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/x_brand_icon.dart';
import '../../shared/widgets/x_toast.dart';

/// Clean X-styled OAuth 2.0 login screen:
/// - Desktop (Linux / Windows / macOS): RFC 8252 Loopback + PKCE (S256)
/// - Android: Chrome Custom Tabs + PKCE (`com.fuckuestc.app://oauth/callback`)
///   with [SecureVault]-persisted verifier/state and global callback completion
/// - Universal fallback: Device Code 8-char user code card + polling
/// - Demo / offline preview guard (explicitly read-only fixtures)
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _savePasswordLocally = true;
  bool _busyPassword = false;
  bool _busyPkce = false;
  bool _busyDevice = false;
  int _deviceFlowSeq = 0;
  String? _error;
  DeviceAuthorizationResponse? _deviceAuth;

  @override
  void dispose() {
    _deviceFlowSeq++;
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitPasswordLogin() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入河畔档案馆账号名和密码。');
      return;
    }
    ref.read(authSessionProvider.notifier).clearOAuthCallbackError();
    setState(() {
      _busyPassword = true;
      _error = null;
    });
    try {
      await ref.read(authSessionProvider.notifier).loginWithPassword(
            username: username,
            password: password,
            savePasswordLocally: _savePasswordLocally,
          );
      _passwordController.clear();
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            _savePasswordLocally
                ? '登录成功，已在本机加密保存密码（支持自动重登）'
                : '登录清水河畔成功',
            kind: XToastKind.success,
          );
      context.go('/');
    } on OAuthException catch (err) {
      if (!mounted) return;
      setState(() {
        _busyPassword = false;
        _error = err.code == 'INVALID_GRANT'
            ? '账号或密码错误，请核对后重试。'
            : err.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busyPassword = false;
        _error = '登录失败，请检查网络连接或改用浏览器登录。';
      });
    }
  }

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  Future<void> _startPkceLogin() async {
    ref.read(authSessionProvider.notifier).clearOAuthCallbackError();
    setState(() {
      _busyPkce = true;
      _error = null;
    });

    final oauth = ref.read(oauthServiceProvider);

    if (_isAndroid) {
      try {
        final pkce = generatePkcePair();
        final state = generateOAuthState();
        final redirectUri = ref.read(appConfigProvider).oauthRedirectUri;
        // Persist PKCE handshake state in OS secure vault BEFORE opening
        // Custom Tabs so Activity recreation / deep-link resume never loses it.
        await ref.read(secureVaultProvider).writePendingOAuthPkce(
              PendingOAuthPkce(
                codeVerifier: pkce.codeVerifier,
                state: state,
                redirectUri: redirectUri,
                createdAt: DateTime.now().toUtc(),
              ),
            );
        final uri = oauth.buildAuthorizeUri(
          redirectUri: redirectUri,
          pkce: pkce,
          state: state,
        );
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.inAppBrowserView,
        );
        if (!launched && mounted) {
          await ref.read(secureVaultProvider).clearPendingOAuthPkce();
          setState(() {
            _busyPkce = false;
            _error = '未能呼起浏览器，请尝试下方的设备登录码方式。';
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _busyPkce = false;
            _error = '启动浏览器登录失败，请尝试设备码登录。';
          });
        }
      }
      return;
    }

    // Desktop RFC 8252 Loopback + PKCE (S256)
    try {
      await oauth.loginWithLoopback(
        openBrowser: (authUri) async {
          final ok = await launchUrl(
            authUri,
            mode: LaunchMode.externalApplication,
          );
          if (!ok) {
            throw const OAuthException(
              'BROWSER_LAUNCH_FAILED',
              '无法打开系统默认浏览器，请改用设备登录码。',
            );
          }
        },
      );
      await ref.read(authSessionProvider.notifier).onOAuthCompleted();
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '登录清水河畔成功',
              kind: XToastKind.success,
            );
        context.go('/');
      }
    } on OAuthException catch (err) {
      if (mounted) {
        setState(() {
          _busyPkce = false;
          _error = err.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _busyPkce = false;
          _error = '浏览器登录未完成，请重试或改用设备码登录。';
        });
      }
    }
  }

  Future<void> _startDeviceCodeFlow() async {
    final flowSeq = ++_deviceFlowSeq;
    setState(() {
      _busyDevice = true;
      _error = null;
      _deviceAuth = null;
    });

    final oauth = ref.read(oauthServiceProvider);
    try {
      final auth = await oauth.startDeviceAuthorization();
      if (!mounted || _deviceFlowSeq != flowSeq) return;
      setState(() => _deviceAuth = auth);

      await oauth.pollDeviceToken(
        auth,
        isCancelled: () => _deviceFlowSeq != flowSeq || !mounted,
      );
      if (!mounted || _deviceFlowSeq != flowSeq) return;
      await ref.read(authSessionProvider.notifier).onOAuthCompleted();
      if (mounted && _deviceFlowSeq == flowSeq) {
        ref.read(xToastProvider.notifier).show(
              '设备码登录成功',
              kind: XToastKind.success,
            );
        context.go('/');
      }
    } on OAuthException catch (err) {
      if (!mounted || _deviceFlowSeq != flowSeq) return;
      setState(() {
        _busyDevice = false;
        if (err.code != 'CANCELLED') {
          _error = err.message;
        }
      });
    } catch (_) {
      if (!mounted || _deviceFlowSeq != flowSeq) return;
      setState(() {
        _busyDevice = false;
        _error = '设备码登录失败，请检查网络或代理设置。';
      });
    }
  }

  void _enterDemoMode() {
    ref.read(authSessionProvider.notifier).enterDemoMode();
    ref.read(xToastProvider.notifier).show('已进入离线只读演示预览');
    context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final authState = ref.watch(authSessionProvider);
    final deviceAuth = _deviceAuth;

    ref.listen<AuthSessionState>(authSessionProvider, (prev, next) {
      if (prev?.isAuthenticated != true && next.isAuthenticated && mounted) {
        context.go('/');
      }
      if (next.oauthCallbackError != null &&
          next.oauthCallbackError != prev?.oauthCallbackError &&
          mounted) {
        setState(() {
          _busyPkce = false;
          _error = next.oauthCallbackError;
        });
      }
    });

    final effectiveBusyPkce = _busyPkce || authState.oauthCallbackBusy;
    final effectiveError = _error ?? authState.oauthCallbackError;

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: XBrandIcon(size: 52, withSurfaceBadge: true),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '登录清水河畔',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '归档检索走 bbs.fuckuestc.com；点赞、点踩与回复优先由你的设备 IP 直连清水河畔原站。',
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.5,
                      color: palette.inkSecondary,
                    ),
                  ),

                  if (effectiveError != null) ...<Widget>[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: palette.statusError.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: palette.statusError.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        effectiveError,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.statusError,
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 22),

                  // Native Account + Password Login (with local encrypted auto-login)
                  TextField(
                    key: const Key('x_main_username_field'),
                    controller: _usernameController,
                    textInputAction: TextInputAction.next,
                    autofillHints: const <String>[AutofillHints.username],
                    decoration: const InputDecoration(
                      labelText: '河畔档案馆账号名',
                      hintText: '输入 account.fuckuestc.com 用户名',
                      prefixIcon: Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('x_main_password_field'),
                    controller: _passwordController,
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    autofillHints: const <String>[AutofillHints.password],
                    onSubmitted: (_) => _submitPasswordLogin(),
                    decoration: InputDecoration(
                      labelText: '密码',
                      hintText: '输入主账号登录密码',
                      prefixIcon: const Icon(Icons.lock_outline_rounded),
                      suffixIcon: IconButton(
                        onPressed: () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile.adaptive(
                    key: const Key('x_main_save_password_switch'),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      '本机加密保存密码（自动登录）',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: palette.inkPrimary,
                      ),
                    ),
                    subtitle: Text(
                      !kIsWeb && Platform.isLinux
                          ? '按本机设备特征加密并仅存于当前用户 0600 私有凭据文件，令牌过期自动续登'
                          : '仅存于系统安全保险库，令牌过期时自动无感续登',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.inkSecondary,
                      ),
                    ),
                    value: _savePasswordLocally,
                    onChanged: _busyPassword
                        ? null
                        : (v) => setState(() => _savePasswordLocally = v),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 48,
                    child: FilledButton(
                      key: const Key('x_main_password_login_btn'),
                      onPressed:
                          (_busyPassword || effectiveBusyPkce || _busyDevice)
                              ? null
                              : _submitPasswordLogin,
                      child: _busyPassword
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onAccent,
                              ),
                            )
                          : const Text('账号密码登录'),
                    ),
                  ),

                  const SizedBox(height: 18),
                  Row(
                    children: <Widget>[
                      Expanded(child: Divider(color: palette.divider, height: 1)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          '或使用 OAuth 浏览器 / 设备码',
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.inkTertiary,
                          ),
                        ),
                      ),
                      Expanded(child: Divider(color: palette.divider, height: 1)),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // OAuth PKCE Login Button
                  SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed:
                          (effectiveBusyPkce || _busyPassword) ? null : _startPkceLogin,
                      icon: effectiveBusyPkce
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.accent,
                              ),
                            )
                          : const Icon(Icons.open_in_browser_rounded, size: 19),
                      label: Text(
                        authState.oauthCallbackBusy
                            ? '正在完成安全授权…'
                            : (_isAndroid
                                ? '使用浏览器安全登录（Custom Tabs PKCE）'
                                : '使用系统浏览器登录（OAuth 2.0 PKCE）'),
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Secondary Device Code Flow Button
                  SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: (_busyDevice || _busyPassword)
                          ? null
                          : _startDeviceCodeFlow,
                      icon: const Icon(Icons.devices_rounded, size: 19),
                      label: const Text('使用 8 位设备码登录'),
                    ),
                  ),

                  // Device Code 8-char Card
                  if (deviceAuth != null) ...<Widget>[
                    const SizedBox(height: 16),
                    Container(
                      key: const Key('x_device_code_card'),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: palette.accent),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            '请在浏览器打开验证页并输入设备码',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: palette.inkPrimary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: palette.divider),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                SelectableText(
                                  deviceAuth.userCode,
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 3,
                                    color: palette.accent,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                IconButton(
                                  tooltip: '复制设备码',
                                  onPressed: () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: deviceAuth.userCode),
                                    );
                                    ref.read(xToastProvider.notifier).show(
                                          '已复制设备码 ${deviceAuth.userCode}',
                                          kind: XToastKind.success,
                                        );
                                  },
                                  icon: const Icon(Icons.copy_rounded, size: 18),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: FilledButton(
                                  onPressed: () async {
                                    final target =
                                        deviceAuth.verificationUriComplete ??
                                            deviceAuth.verificationUri;
                                    final uri = Uri.tryParse(target);
                                    if (uri != null) {
                                      await launchUrl(
                                        uri,
                                        mode: LaunchMode.externalApplication,
                                      );
                                    }
                                  },
                                  child: const Text('打开验证页'),
                                ),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: () {
                                  _deviceFlowSeq++;
                                  setState(() {
                                    _busyDevice = false;
                                    _deviceAuth = null;
                                  });
                                },
                                child: const Text('取消'),
                              ),
                            ],
                          ),
                          if (_busyDevice) ...<Widget>[
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '正在等待浏览器确认授权…',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),
                  Divider(color: palette.divider, height: 1),
                  const SizedBox(height: 18),

                  // Demo / Offline Preview Guard
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.visibility_outlined,
                              size: 18,
                              color: palette.inkSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '离线演示预览（只读样例）',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: palette.inkPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '暂不登录即可预览完整 X 三栏界面、三态主题与手势交互；不会写入凭据或发起写操作。',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.inkSecondary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed: _enterDemoMode,
                            child: const Text('进入离线演示预览'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
