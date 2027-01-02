part of 'hepan_connect_screen.dart';

mixin _HepanConnectActionsMixin on _HepanConnectScreenStateBase {
  @override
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
}
