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
import '../../shared/widgets/x_toast.dart';

/// Clean X-styled OAuth 2.0 login screen:
/// - Desktop (Linux / Windows / macOS): RFC 8252 Loopback + PKCE (S256)
/// - Android: Chrome Custom Tabs + PKCE (`com.fuckuestc.app://oauth/callback`)
/// - Universal fallback: Device Code 8-char user code card + polling
/// - Demo / offline preview guard (explicitly read-only fixtures)
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  static const MethodChannel _oauthLinksChannel =
      MethodChannel('com.fuckuestc.app/oauth_links');

  bool _busyPkce = false;
  bool _busyDevice = false;
  bool _deviceCancelled = false;
  String? _error;
  DeviceAuthorizationResponse? _deviceAuth;

  PkcePair? _pendingAndroidPkce;
  String? _pendingAndroidState;

  @override
  void initState() {
    super.initState();
    _oauthLinksChannel.setMethodCallHandler(_handleAndroidOAuthCall);
  }

  @override
  void dispose() {
    _deviceCancelled = true;
    _oauthLinksChannel.setMethodCallHandler(null);
    super.dispose();
  }

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  Future<dynamic> _handleAndroidOAuthCall(MethodCall call) async {
    if (call.method == 'onCallbackUri' && call.arguments is String) {
      final raw = call.arguments as String;
      await _completeAndroidCallback(raw);
    }
  }

  Future<void> _completeAndroidCallback(String rawUri) async {
    final pkce = _pendingAndroidPkce;
    final expectedState = _pendingAndroidState;
    if (pkce == null || expectedState == null) return;
    final uri = Uri.tryParse(rawUri);
    if (uri == null) return;

    setState(() {
      _busyPkce = true;
      _error = null;
    });
    try {
      final oauth = ref.read(oauthServiceProvider);
      final parsed = oauth.parseAuthorizationCallback(
        uri,
        expectedState: expectedState,
      );
      await oauth.exchangeAuthorizationCode(
        code: parsed.code,
        redirectUri: ref.read(appConfigProvider).oauthRedirectUri,
        codeVerifier: pkce.codeVerifier,
      );
      await ref.read(authSessionProvider.notifier).onOAuthCompleted();
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '登录 FuckUESTC 成功',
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
          _error = '处理 OAuth 回调失败，请重试或改用设备码登录。';
        });
      }
    }
  }

  Future<void> _startPkceLogin() async {
    setState(() {
      _busyPkce = true;
      _error = null;
    });

    final oauth = ref.read(oauthServiceProvider);

    if (_isAndroid) {
      try {
        final pkce = generatePkcePair();
        final state = generateOAuthState();
        _pendingAndroidPkce = pkce;
        _pendingAndroidState = state;
        final uri = oauth.buildAuthorizeUri(
          redirectUri: ref.read(appConfigProvider).oauthRedirectUri,
          pkce: pkce,
          state: state,
        );
        final launched = await launchUrl(
          uri,
          mode: LaunchMode.inAppBrowserView,
        );
        if (!launched && mounted) {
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
              '登录 FuckUESTC 成功',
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
    setState(() {
      _busyDevice = true;
      _deviceCancelled = false;
      _error = null;
      _deviceAuth = null;
    });

    final oauth = ref.read(oauthServiceProvider);
    try {
      final auth = await oauth.startDeviceAuthorization();
      if (!mounted) return;
      setState(() => _deviceAuth = auth);

      await oauth.pollDeviceToken(
        auth,
        isCancelled: () => _deviceCancelled || !mounted,
      );
      await ref.read(authSessionProvider.notifier).onOAuthCompleted();
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '设备码登录成功',
              kind: XToastKind.success,
            );
        context.go('/');
      }
    } on OAuthException catch (err) {
      if (!mounted) return;
      setState(() {
        _busyDevice = false;
        if (err.code != 'CANCELLED') {
          _error = err.message;
        }
      });
    } catch (_) {
      if (!mounted) return;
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
    final deviceAuth = _deviceAuth;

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
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '畔',
                        style: TextStyle(
                          color: palette.onAccent,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '登录 FuckUESTC',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '归档检索走 bbs.fuckuestc.com；点赞、点踩与回复全部由你的设备 IP 直连清水河畔原站。',
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.5,
                      color: palette.inkSecondary,
                    ),
                  ),

                  if (_error != null) ...<Widget>[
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
                        _error!,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.statusError,
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 24),

                  // Primary OAuth PKCE Login Button
                  SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      onPressed: _busyPkce ? null : _startPkceLogin,
                      icon: _busyPkce
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.onAccent,
                              ),
                            )
                          : const Icon(Icons.open_in_browser_rounded, size: 20),
                      label: Text(
                        _isAndroid
                            ? '使用浏览器安全登录（Custom Tabs PKCE）'
                            : '使用系统浏览器登录（OAuth 2.0 PKCE）',
                      ),
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Secondary Device Code Flow Button
                  SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: _busyDevice ? null : _startDeviceCodeFlow,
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
                                  setState(() {
                                    _deviceCancelled = true;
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
