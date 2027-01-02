part of 'hepan_tools_screen.dart';

mixin _WaterTabPanelViewMixin on _WaterTabPanelStateBase {
  Widget _buildWaterPanel(BuildContext context) {
    final palette = context.xPalette;
    if (widget.loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.2));
    }
    if (widget.loadError != null && widget.status == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                widget.loadError!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  color: palette.inkSecondary,
                ),
              ),
              if (widget.onRetry != null) ...<Widget>[
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: widget.onRetry,
                  child: const Text('重试'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final st = widget.status;
    if (st == null || !st.bbsBound) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '尚未绑定清水河畔账号',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: palette.inkPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '绑定河畔账号后，白名单用户可在指定大红楼开启服务端自动水水。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: palette.inkSecondary,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: widget.onOpenConnect,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.inkPrimary,
                  foregroundColor: palette.surface,
                  shape: const StadiumBorder(),
                ),
                child: const Text('前往绑定河畔账号'),
              ),
            ],
          ),
        ),
      );
    }

    final effectiveTid = _resolveEffectiveTid(st);
    final hasDailyCap = st.maxDailyLimit != null && st.maxDailyLimit! > 0;
    final isDailyZero =
        _dailyMinCtrl.text.trim() == '0' && _dailyMaxCtrl.text.trim() == '0';
    final effectiveDaily = st.effectiveDailyLimit;
    final hasDailyRange =
        st.dailyLimitMax > 0 && st.dailyLimitMin != st.dailyLimitMax;

    return ListView(
      key: const Key('tools_water_panel'),
      padding: EdgeInsets.zero,
      children: <Widget>[
        // Hero toggle row
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '开启服务端自动水水',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${st.statusLabel} · 下次 ${_fmtNext(st.nextRunAt)}'
                      '${hasDailyRange ? ' · 今日随机上限 $effectiveDaily (${st.dailyLimitMin}–${st.dailyLimitMax})' : ''}',
                      style: TextStyle(
                        fontSize: 13,
                        color: st.isWarningStatus
                            ? _kXRed
                            : palette.inkSecondary,
                        fontFeatures: XTheme.tabularFigures,
                      ),
                    ),
                  ],
                ),
              ),
              if (st.whitelisted &&
                  st.featureEnabled &&
                  st.allowedThreads.isNotEmpty)
                Switch.adaptive(
                  key: const Key('notif_water_enable_switch'),
                  value: st.enabled,
                  activeTrackColor: _kXBlue,
                  onChanged: (widget.busy ||
                          (!st.enabled && !st.hasUsableSession))
                      ? null
                      : (val) {
                          if (!val) {
                            setState(() => _validationError = null);
                            unawaited(widget.onDisable());
                          } else {
                            _submit(enabledOverride: true);
                          }
                        },
                )
              else
                Text(
                  !st.featureEnabled || st.allowedThreads.isEmpty
                      ? '暂未开放'
                      : '仅白名单',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkTertiary,
                  ),
                ),
            ],
          ),
        ),

        // 4-column tabular stat strip
        _MetricStrip(
          items: <(String, String)>[
            (
              '今日',
              effectiveDaily == 0
                  ? '${st.todaySentCount} 条 · 不限'
                  : '${st.todaySentCount}/$effectiveDaily 条',
            ),
            ('累计', '${st.totalSentCount}'),
            ('连楼', '${st.lastStreakSeen}/${st.hardStreakLimit}'),
            ('楼层', st.lastPostPosition > 0 ? '#${st.lastPostPosition}' : '—'),
          ],
        ),

        if (!st.featureEnabled || st.allowedThreads.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '服务端大红楼自动水水暂未开启或尚未配置指定帖子。',
              style: TextStyle(fontSize: 13.5, color: palette.inkSecondary),
            ),
          )
        else if (!st.whitelisted)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '大红楼自动水水仅对白名单账号与指定水楼开放，如需开通请联系管理员。',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.5,
                color: palette.inkSecondary,
              ),
            ),
          )
        else ...<Widget>[
          // Clean X hairline settings rows
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // Row 1: Allowed thread selector
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            '指定水楼',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: palette.inkPrimary,
                            ),
                          ),
                          GestureDetector(
                            onTap: effectiveTid > 0
                                ? () async {
                                    final uri = Uri.tryParse(
                                      'https://bbs.uestc.edu.cn/thread/$effectiveTid',
                                    );
                                    if (uri != null) {
                                      await launchUrl(
                                        uri,
                                        mode: LaunchMode.externalApplication,
                                      );
                                    }
                                  }
                                : null,
                            child: Text(
                              '#$effectiveTid ↗',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _kXBlue,
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      DropdownButtonFormField<int>(
                        value: effectiveTid,
                        isExpanded: true,
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.divider),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: palette.divider),
                          ),
                        ),
                        items: <DropdownMenuItem<int>>[
                          for (final t in st.allowedThreads)
                            DropdownMenuItem<int>(
                              value: t.threadId,
                              child: Text(
                                '#${t.threadId} ${t.label}',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                        ],
                        onChanged: widget.busy
                            ? null
                            : (v) {
                                if (v != null) setState(() => _selectedTid = v);
                              },
                      ),
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 2: Burst count range (min – max, 1–9 hard limit)
                _SettingRow(
                  title: '每轮条数',
                  hint: '随机范围 · 9 连硬限',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_burst_min_input'),
                        controller: _burstMinCtrl,
                        width: 44,
                        palette: palette,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: Text(
                          '–',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_burst_max_input'),
                        controller: _burstMaxCtrl,
                        width: 44,
                        palette: palette,
                      ),
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 3: Interval range (min – max) + segmented unit (秒 / 分 / 时)
                _SettingRow(
                  title: '发帖周期',
                  hint: '随机范围',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_intv_min_input'),
                        controller: _intvMinCtrl,
                        width: 46,
                        palette: palette,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '–',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_intv_max_input'),
                        controller: _intvMaxCtrl,
                        width: 46,
                        palette: palette,
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (final pair in const <(String, String)>[
                              ('s', '秒'),
                              ('m', '分'),
                              ('h', '时'),
                            ])
                              GestureDetector(
                                onTap: widget.busy
                                    ? null
                                    : () => setState(() => _unit = pair.$1),
                                child: Container(
                                  height: 30,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: _unit == pair.$1
                                        ? palette.surface
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Text(
                                    pair.$2,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: _unit == pair.$1
                                          ? palette.inkPrimary
                                          : palette.inkSecondary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 4: Daily limit range (min – max) + one-tap 不限 toggle pill
                _SettingRow(
                  title: '单日上限',
                  hint: hasDailyCap ? '上限 ${st.maxDailyLimit}' : '0 为不限',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_daily_input'),
                        controller: _dailyMinCtrl,
                        width: 54,
                        palette: palette,
                        onChanged: (v) {
                          final parsed = int.tryParse(v.trim());
                          if (parsed != null && parsed > 0) {
                            _lastPositiveDailyMin = parsed;
                          }
                          setState(() {});
                        },
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '–',
                          style: TextStyle(color: palette.inkSecondary),
                        ),
                      ),
                      _buildRangeInput(
                        fieldKey: const Key('notif_water_daily_max_input'),
                        controller: _dailyMaxCtrl,
                        width: 54,
                        palette: palette,
                        onChanged: (v) {
                          final parsed = int.tryParse(v.trim());
                          if (parsed != null && parsed > 0) {
                            _lastPositiveDailyMax = parsed;
                          }
                          setState(() {});
                        },
                      ),
                      if (!hasDailyCap) ...<Widget>[
                        const SizedBox(width: 6),
                        GestureDetector(
                          key: const Key('tools_water_unlim_toggle'),
                          onTap: widget.busy
                              ? null
                              : () {
                                  setState(() {
                                    if (isDailyZero) {
                                      final lo = _lastPositiveDailyMin > 0
                                          ? _lastPositiveDailyMin
                                          : 50;
                                      final hi = _lastPositiveDailyMax >= lo
                                          ? _lastPositiveDailyMax
                                          : lo;
                                      _dailyMinCtrl.text = '$lo';
                                      _dailyMaxCtrl.text = '$hi';
                                    } else {
                                      final curMin = int.tryParse(
                                        _dailyMinCtrl.text.trim(),
                                      );
                                      final curMax = int.tryParse(
                                        _dailyMaxCtrl.text.trim(),
                                      );
                                      if (curMin != null && curMin > 0) {
                                        _lastPositiveDailyMin = curMin;
                                      }
                                      if (curMax != null && curMax > 0) {
                                        _lastPositiveDailyMax = curMax;
                                      }
                                      _dailyMinCtrl.text = '0';
                                      _dailyMaxCtrl.text = '0';
                                    }
                                  });
                                },
                          child: Container(
                            height: 34,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: isDailyZero
                                  ? _kXBlue.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isDailyZero ? _kXBlue : palette.divider,
                              ),
                            ),
                            child: Text(
                              '不限',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDailyZero
                                    ? _kXBlue
                                    : palette.inkSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 5: Message template
                _SettingRow(
                  title: '水贴文案',
                  trailing: SizedBox(
                    width: 170,
                    height: 34,
                    child: TextField(
                      controller: _msgCtrl,
                      enabled: !widget.busy,
                      maxLength: 120,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.inkPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: '水水',
                        counterText: '',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: palette.divider),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: palette.divider),
                        ),
                      ),
                    ),
                  ),
                ),
                Divider(color: palette.divider, height: 1),

                // Row 6: Random Hepan smiley switch
                _SettingRow(
                  title: '随机河畔表情',
                  hint: '防原站重复拦截',
                  trailing: Switch.adaptive(
                    value: _randomize,
                    activeTrackColor: _kXBlue,
                    onChanged: widget.busy
                        ? null
                        : (v) => setState(() => _randomize = v),
                  ),
                ),
              ],
            ),
          ),

          if (!st.hasUsableSession)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                '河畔登录态已过期，请先在「河畔直连管理」重新验证。',
                style: TextStyle(fontSize: 12.5, color: _kXRed),
              ),
            ),
          if (_validationError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _validationError!,
                style: const TextStyle(fontSize: 12.5, color: _kXRed),
              ),
            )
          else if (st.lastError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                st.lastError,
                style: const TextStyle(fontSize: 12.5, color: _kXRed),
              ),
            ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Text(
              '每轮发前实时查原站倒序尾楼严守 9 连硬规 · 条数、周期与单日上限均在所设范围内随机取值 · 连发条间自动冷却 18–24s',
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: palette.inkTertiary,
              ),
            ),
          ),

          Divider(color: palette.divider, height: 1),

          // Clean X action footer: ghost test button + high-contrast primary save pill
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                OutlinedButton(
                  onPressed: (widget.busy || !st.hasUsableSession)
                      ? null
                      : () => unawaited(widget.onRunOnce(effectiveTid)),
                  style: OutlinedButton.styleFrom(
                    shape: const StadiumBorder(),
                    side: BorderSide(color: palette.divider),
                    foregroundColor: palette.inkPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                  ),
                  child: Text(
                    widget.busy ? '执行中…' : '试水 1 条',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                FilledButton(
                  onPressed: (widget.busy || !st.hasUsableSession)
                      ? null
                      : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor: palette.inkPrimary,
                    foregroundColor: palette.surface,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 10,
                    ),
                  ),
                  child: const Text(
                    '保存设置',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
