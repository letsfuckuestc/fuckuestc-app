import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../state/app_state.dart';
import 'x_brand_icon.dart';

/// Reusable X Display picker (3 background themes: Light `#FFFFFF`,
/// Dim `#15202B`, Lights Out `#000000` + 6 X accent colors + live preview card).
///
/// Used inline inside Settings AND in a modal dialog launched from the Drawer.
class XDisplayPicker extends ConsumerWidget {
  const XDisplayPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final currentMode = ref.watch(xThemeModeProvider);
    final currentAccent = ref.watch(xAccentColorProvider);
    final currentSiteIcon = ref.watch(siteIconProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        // Live mini X post preview
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.divider),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const XBrandIcon(size: 40, withSurfaceBadge: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          '清水河畔',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: palette.inkPrimary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.verified_rounded,
                          size: 16,
                          color: palette.accent,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '@qingshuihepan · 刚刚',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: palette.inkSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    RichText(
                      text: TextSpan(
                        style: TextStyle(
                          fontSize: 14,
                          height: 1.45,
                          color: palette.inkPrimary,
                        ),
                        children: <InlineSpan>[
                          const TextSpan(text: '在 '),
                          TextSpan(
                            text: '#清水河畔',
                            style: TextStyle(
                              color: palette.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const TextSpan(
                            text: ' 享受原生直连体验，实时切换三态背景与主题色。',
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 18),
        Text(
          '主题强调色',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: palette.inkSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: palette.surfaceElevated,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceAround,
            spacing: 10,
            runSpacing: 10,
            children: <Widget>[
              for (final accent in XAccentColor.values)
                _AccentSwatch(
                  accent: accent,
                  selected: accent == currentAccent,
                  onTap: () => ref
                      .read(xAccentColorProvider.notifier)
                      .setAccent(accent),
                ),
            ],
          ),
        ),

        const SizedBox(height: 18),
        Text(
          '背景模式',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: palette.inkSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _ThemeModeChip(
                    mode: XThemeMode.system,
                    selected: currentMode == XThemeMode.system,
                    accentColor: palette.accent,
                    onTap: () => ref
                        .read(xThemeModeProvider.notifier)
                        .setMode(XThemeMode.system),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ThemeModeChip(
                    mode: XThemeMode.light,
                    selected: currentMode == XThemeMode.light,
                    accentColor: palette.accent,
                    onTap: () => ref
                        .read(xThemeModeProvider.notifier)
                        .setMode(XThemeMode.light),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: _ThemeModeChip(
                    mode: XThemeMode.dim,
                    selected: currentMode == XThemeMode.dim,
                    accentColor: palette.accent,
                    onTap: () => ref
                        .read(xThemeModeProvider.notifier)
                        .setMode(XThemeMode.dim),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ThemeModeChip(
                    mode: XThemeMode.lightsOut,
                    selected: currentMode == XThemeMode.lightsOut,
                    accentColor: palette.accent,
                    onTap: () => ref
                        .read(xThemeModeProvider.notifier)
                        .setMode(XThemeMode.lightsOut),
                  ),
                ),
              ],
            ),
          ],
        ),

        const SizedBox(height: 18),
        Row(
          children: <Widget>[
            Text(
              '站点图标',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: palette.inkSecondary,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              currentSiteIcon.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: palette.accent,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '同步切换应用内与系统桌面/任务栏图标（Android 部分桌面约 1–2 秒刷新）',
          style: TextStyle(
            fontSize: 11.5,
            color: palette.inkSecondary,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final icon in XSiteIcon.values)
              _SiteIconTile(
                icon: icon,
                selected: icon == currentSiteIcon,
                onTap: () => ref
                    .read(readingPreferencesProvider.notifier)
                    .setSiteIcon(icon),
              ),
          ],
        ),
      ],
    );
  }
}

class _SiteIconTile extends StatelessWidget {
  const _SiteIconTile({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final XSiteIcon icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Tooltip(
      message: icon.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: Key('x_site_icon_${icon.slug}'),
          onTap: onTap,
          child: Container(
            width: 84,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? palette.accentSoft : palette.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? palette.accent : palette.divider,
                width: selected ? 1.8 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                XBrandIcon(
                  size: 36,
                  withSurfaceBadge: true,
                  overrideIcon: icon,
                ),
                const SizedBox(height: 5),
                Text(
                  icon.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? palette.accent : palette.inkSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final XAccentColor accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: accent.label,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: Semantics(
          button: true,
          selected: selected,
          label: accent.label,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: accent.color,
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(color: Colors.white, width: 2.5)
                  : null,
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: accent.color.withValues(alpha: 0.45),
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
            alignment: Alignment.center,
            child: selected
                ? Icon(Icons.check_rounded, size: 20, color: accent.onColor)
                : null,
          ),
        ),
      ),
    );
  }
}

class _ThemeModeChip extends StatelessWidget {
  const _ThemeModeChip({
    required this.mode,
    required this.selected,
    required this.accentColor,
    required this.onTap,
  });

  final XThemeMode mode;
  final bool selected;
  final Color accentColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    final previewPalette = XPalette.of(
      mode.resolveForBrightness(platformBrightness),
    );
    final label = switch (mode) {
      XThemeMode.system => '跟随系统 (浅/纯黑)',
      XThemeMode.light => '浅色',
      XThemeMode.dim => '暗蓝 Dim',
      XThemeMode.lightsOut => '纯黑',
    };

    return Semantics(
      button: true,
      selected: selected,
      label: mode.label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
          decoration: BoxDecoration(
            color: previewPalette.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? accentColor : previewPalette.borderStrong,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 16,
                color: selected ? accentColor : previewPalette.inkSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: previewPalette.inkPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the X Display customization modal with `scale(0.95) + opacity: 0`
/// entrance (`kStandardDuration`, `kEaseOut`, NEVER `scale(0)`).
Future<void> showXDisplayDialog(BuildContext context) {
  final reduced = kReducedMotionGate(context);
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '外观显示',
    barrierColor: context.xPalette.scrim,
    transitionDuration: reduced ? Duration.zero : kStandardDuration,
    pageBuilder: (ctx, _, __) {
      final palette = ctx.xPalette;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500),
            child: Material(
              color: palette.surface,
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: palette.divider),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '自定义外观',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: palette.inkPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '切换背景与强调色会立即生效并持久化。',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: palette.inkSecondary,
                        ),
                      ),
                      const SizedBox(height: 16),
                      const XDisplayPicker(),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('完成'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      if (reduced) return child;
      final curved = CurvedAnimation(parent: animation, curve: kEaseOut);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: kModalEntryScale, end: 1.0)
              .animate(curved),
          child: child,
        ),
      );
    },
  );
}
