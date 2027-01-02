part of 'settings_screen.dart';

mixin _SettingsPreferencesSectionsMixin on _SettingsScreenStateBase {
  Widget _buildTagAndGuardSection(XPalette palette) {
    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  '标签过滤（勾选即隐藏）',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    unawaited(_updateTagMask(_userPrefs.defaultHideMask)),
                child: const Text('默认净流'),
              ),
              TextButton(
                onPressed: () => unawaited(_updateTagMask(0)),
                child: const Text('全部显示'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final spec in kTagFilterSpecs)
                FilterChip(
                  label: Text(spec.label),
                  selected: (_userPrefs.hideMask & spec.bit) != 0,
                  visualDensity: VisualDensity.compact,
                  onSelected: (hidden) {
                    final next = hidden
                        ? (_userPrefs.hideMask | spec.bit)
                        : (_userPrefs.hideMask & ~spec.bit);
                    unawaited(_updateTagMask(next));
                  },
                ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Text(
                '内容护栏（5 项）',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: palette.inkPrimary,
                ),
              ),
              const Spacer(),
              if (_userPrefs.styleGuardMask != 0)
                TextButton(
                  onPressed: () => unawaited(_updateGuardMask(0)),
                  child: const Text('关闭全部'),
                ),
            ],
          ),
          for (final guard in kStyleGuardSpecs)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                guard.label,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                guard.description,
                style: TextStyle(fontSize: 12, color: palette.inkSecondary),
              ),
              value: (_userPrefs.styleGuardMask & guard.bit) != 0,
              onChanged: (enabled) {
                final next = enabled
                    ? (_userPrefs.styleGuardMask | guard.bit)
                    : (_userPrefs.styleGuardMask & ~guard.bit);
                unawaited(_updateGuardMask(next));
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInterestsAndRankingSection(
    BuildContext context,
    XPalette palette,
  ) {
    final profile = _userPrefs.implicitProfile;
    final betaWeight = _userPrefs.rankingDouble('beta_weight', 0.5);
    final styleWeight = _userPrefs.rankingDouble('style_weight', 1.0);
    final exploreRatio = _userPrefs.rankingDouble('explore_ratio', 0.15);
    final qualityBoost = _userPrefs.rankingDouble('quality_boost_weight', 0.0);
    final enableImplicit = _userPrefs.rankingBool(
      'enable_implicit_learning',
    );
    final hideRead = _userPrefs.rankingBool(
      'hide_read_in_recommended',
    );
    final skipDemotion = _userPrefs.rankingBool(
      'enable_skip_demotion',
    );
    final autoExpand = _userPrefs.rankingBool(
      'auto_expand_exhausted',
    );

    return Material(
      color: palette.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Topic & Style quick launchers
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    if (!ref.read(authSessionProvider).isAuthenticated) {
                      ref.read(xToastProvider.notifier).show(
                            '请先登录正式账号以设置话题偏好',
                            kind: XToastKind.warning,
                          );
                      return;
                    }
                    unawaited(
                      showTopicsPreferencesSheet(
                        context,
                        initialTopics: _userPrefs.topics,
                        onUpdate: (topic, state) async {
                          try {
                            final updated = await ref
                                .read(fuckUestcClientProvider)
                                .updateTopicPreference(
                                  topic: topic,
                                  state: state,
                                );
                            if (mounted) {
                              setState(
                                () => _userPrefs =
                                    _userPrefs.copyWith(topics: updated),
                              );
                            }
                            return updated;
                          } catch (_) {
                            ref.read(xToastProvider.notifier).show(
                                  '保存话题偏好失败',
                                  kind: XToastKind.error,
                                );
                            return null;
                          }
                        },
                      ),
                    );
                  },
                  icon: const Icon(Icons.tag_rounded, size: 16),
                  label: Text('话题偏好 (${_userPrefs.topics.length})'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    if (!ref.read(authSessionProvider).isAuthenticated) {
                      ref.read(xToastProvider.notifier).show(
                            '请先登录正式账号以设置画风偏好',
                            kind: XToastKind.warning,
                          );
                      return;
                    }
                    unawaited(
                      showStylesPreferencesSheet(
                        context,
                        initialStyles: _userPrefs.styles,
                        onUpdate: (style, state) async {
                          try {
                            final updated = await ref
                                .read(fuckUestcClientProvider)
                                .updateStylePreference(
                                  style: style,
                                  state: state,
                                );
                            if (mounted) {
                              setState(
                                () => _userPrefs =
                                    _userPrefs.copyWith(styles: updated),
                              );
                            }
                            return updated;
                          } catch (_) {
                            ref.read(xToastProvider.notifier).show(
                                  '保存画风偏好失败',
                                  kind: XToastKind.error,
                                );
                            return null;
                          }
                        },
                      ),
                    );
                  },
                  icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text('10 维画风 (${_userPrefs.styles.length})'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),

          // Feed basics
          Text(
            '信息流基础开关',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('推荐与精选默认隐藏已读'),
            value: hideRead,
            onChanged: _prefsBusy
                ? null
                : (v) => unawaited(
                      _applyRankingUpdate(
                        overrides: <String, dynamic>{
                          'hide_read_in_recommended': v,
                        },
                        scope: 'feed',
                      ),
                    ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('视口划过自动降权'),
            value: skipDemotion,
            onChanged: _prefsBusy
                ? null
                : (v) => unawaited(
                      _applyRankingUpdate(
                        overrides: <String, dynamic>{
                          'enable_skip_demotion': v,
                        },
                        scope: 'feed',
                      ),
                    ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: const Text('刷完近期未读后自动扩窗'),
            value: autoExpand,
            onChanged: _prefsBusy
                ? null
                : (v) => unawaited(
                      _applyRankingUpdate(
                        overrides: <String, dynamic>{
                          'auto_expand_exhausted': v,
                        },
                        scope: 'feed',
                      ),
                    ),
          ),

          const SizedBox(height: 8),
          Divider(color: palette.divider, height: 1),
          const SizedBox(height: 12),

          // Ranking Presets
          Text(
            '推荐算法模式预设',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: palette.inkPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final preset in _userPrefs.rankingPresets)
                ActionChip(
                  label: Text(preset.label),
                  tooltip: preset.summary,
                  onPressed: _prefsBusy
                      ? null
                      : () => unawaited(
                            _applyRankingUpdate(
                              preset: preset.slug,
                              toastMessage: '已切换推荐模式：${preset.label}',
                            ),
                          ),
                ),
            ],
          ),

          // Expandable Core Knobs
          const SizedBox(height: 8),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(
              () => _showCoreRankingKnobs = !_showCoreRankingKnobs,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: <Widget>[
                  Text(
                    '核心排序参数调优',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: palette.accent,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    _showCoreRankingKnobs
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: palette.accent,
                  ),
                ],
              ),
            ),
          ),
          if (_showCoreRankingKnobs) ...<Widget>[
            _RankingSliderRow(
              label: '话题兴趣权重',
              value: betaWeight,
              min: 0.0,
              max: 2.0,
              divisions: 20,
              valueLabel: betaWeight.toStringAsFixed(1),
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'beta_weight': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            _RankingSliderRow(
              label: '内容调性权重',
              value: styleWeight,
              min: 0.0,
              max: 2.5,
              divisions: 25,
              valueLabel: styleWeight.toStringAsFixed(1),
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'style_weight': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            _RankingSliderRow(
              label: '破茧探索比例',
              value: exploreRatio,
              min: 0.0,
              max: 0.50,
              divisions: 10,
              valueLabel: '${(exploreRatio * 100).round()}%',
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'explore_ratio': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            _RankingSliderRow(
              label: '干货质量偏好',
              value: qualityBoost,
              min: -0.5,
              max: 1.0,
              divisions: 15,
              valueLabel: qualityBoost.toStringAsFixed(1),
              onChangeEnd: (v) => unawaited(
                _applyRankingUpdate(
                  overrides: <String, dynamic>{
                    'quality_boost_weight': double.parse(v.toStringAsFixed(2)),
                  },
                  scope: 'ranking',
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('根据阅读历史自动学习'),
              value: enableImplicit,
              onChanged: _prefsBusy
                  ? null
                  : (v) => unawaited(
                        _applyRankingUpdate(
                          overrides: <String, dynamic>{
                            'enable_implicit_learning': v,
                          },
                          scope: 'ranking',
                        ),
                      ),
            ),
          ],

          // Implicit Interest Profile Summary
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '当前隐式兴趣画像概要',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.inkPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  profile.enabled
                      ? '累计有效兴趣权重：${profile.totalClicks.toStringAsFixed(1)}'
                      : '已关闭自动隐式学习（仅使用显式偏好）',
                  style: TextStyle(
                    fontSize: 12,
                    color: palette.inkSecondary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
                if (profile.topTopics.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final e in profile.topTopics.entries.take(5))
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${topicLabelForKey(e.key)} ${e.value.toStringAsFixed(2)}×',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: palette.accent,
                              fontFeatures: XTheme.tabularFigures,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (profile.topStyles.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final e in profile.topStyles.entries.take(4))
                        Text(
                          '${styleLabelForSlug(e.key)} ${e.value >= 0 ? '+' : ''}${e.value.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: palette.inkSecondary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              OutlinedButton(
                onPressed: _prefsBusy
                    ? null
                    : () => unawaited(
                          _applyRankingUpdate(
                            resetImplicitOnly: true,
                            toastMessage: '已重置隐式阅读画像',
                          ),
                        ),
                child: const Text('重置隐式画像'),
              ),
              OutlinedButton(
                onPressed: _prefsBusy
                    ? null
                    : () => unawaited(
                          _applyRankingUpdate(
                            reset: true,
                            scope: 'ranking',
                            toastMessage: '已恢复默认推荐参数',
                          ),
                        ),
                child: const Text('恢复默认参数'),
              ),
            ],
          ),
          ],
        ),
      ),
    );
  }
}
