part of 'hepan_connect_screen.dart';

mixin _HepanConnectTabsMixin
    on
        _HepanConnectScreenStateBase,
        _HepanConnectActionsMixin,
        _HepanConnectStatusCardsMixin {
  Widget _buildConnectScaffold(BuildContext context) {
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
