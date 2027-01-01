import 'package:flutter/material.dart';

/// X (Twitter) appearance system: Follow System (Light `#FFFFFF` / Pure Black
/// `#000000`), Light (`#FFFFFF`), Dim (`#15202B`), and Lights Out (`#000000`),
/// inspired by `ccrsxx/twitter-clone` (MIT) and Bluesky ALF contrast tokens.
enum XThemeMode {
  system('system', '跟随系统'),
  light('light', '浅色'),
  dim('dim', '暗蓝 Dim'),
  lightsOut('lights_out', '纯黑 Lights Out');

  const XThemeMode(this.storageKey, this.label);

  final String storageKey;
  final String label;

  /// Resolves [XThemeMode.system] into a concrete light/pure-black palette
  /// matching the user's OS setting.
  XThemeMode resolveForBrightness(Brightness platformBrightness) {
    if (this != XThemeMode.system) return this;
    return platformBrightness == Brightness.dark
        ? XThemeMode.lightsOut
        : XThemeMode.light;
  }

  Brightness get brightness =>
      (this == XThemeMode.light || this == XThemeMode.system)
          ? Brightness.light
          : Brightness.dark;

  static XThemeMode fromStorageKey(String? raw) {
    for (final mode in XThemeMode.values) {
      if (mode.storageKey == raw) return mode;
    }
    return XThemeMode.system;
  }
}

/// X (Twitter) 6 customizable accent colors.
enum XAccentColor {
  blue('blue', '天空蓝', Color(0xFF1D9BF0), Color(0xFF1A8CD8), Colors.white),
  yellow(
    'yellow',
    '明黄',
    Color(0xFFFFD400),
    Color(0xFFE6BF00),
    Color(0xFF0F1419),
  ),
  pink('pink', '洋红', Color(0xFFF91880), Color(0xFFE01472), Colors.white),
  purple('purple', '星云紫', Color(0xFF7856FF), Color(0xFF6745EB), Colors.white),
  orange('orange', '活力橙', Color(0xFFFF7A00), Color(0xFFE66E00), Colors.white),
  green('green', '翡翠绿', Color(0xFF00BA7C), Color(0xFF00A36C), Colors.white);

  const XAccentColor(
    this.storageKey,
    this.label,
    this.color,
    this.pressedColor,
    this.onColor,
  );

  final String storageKey;
  final String label;
  final Color color;
  final Color pressedColor;
  final Color onColor;

  static XAccentColor fromStorageKey(String? raw) {
    for (final item in XAccentColor.values) {
      if (item.storageKey == raw) return item;
    }
    return XAccentColor.blue;
  }
}

/// All 9 official Qingshuihepan site icon styles matching `bbs.fuckuestc.com`.
enum XSiteIcon {
  google('google', '彩虹波浪'),
  waveBlue('wave-blue', '河畔蓝波'),
  obsidian('obsidian', '黑曜波浪'),
  ink('ink', '水墨波浪'),
  boatGoogle('boat-google', '彩虹纸船'),
  boatBlue('boat-blue', '河畔蓝船'),
  boatObsidian('boat-obsidian', '黑曜纸船'),
  boatInk('boat-ink', '水墨纸船'),
  portrait('portrait', '线稿人像');

  const XSiteIcon(this.slug, this.label);

  static const XSiteIcon defaultIcon = XSiteIcon.boatInk;

  final String slug;
  final String label;

  String get assetPath => 'assets/site_icons/$slug.png';

  /// Dark-background icon variants that already draw their own opaque backdrop.
  bool get hasDarkBackdrop =>
      this == XSiteIcon.obsidian || this == XSiteIcon.boatObsidian;

  static XSiteIcon fromSlug(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase().replaceAll('_', '-');
    for (final item in XSiteIcon.values) {
      if (item.slug == norm) return item;
    }
    return XSiteIcon.defaultIcon;
  }
}

/// Full semantic palette exposed as a Flutter [ThemeExtension].
@immutable
class XPalette extends ThemeExtension<XPalette> {
  const XPalette({
    required this.themeMode,
    required this.accentColor,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceHover,
    required this.surfaceSubtle,
    required this.scrim,
    required this.divider,
    required this.borderStrong,
    required this.threadLine,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.accent,
    required this.accentPressed,
    required this.accentSoft,
    required this.onAccent,
    required this.actionLike,
    required this.actionDislike,
    required this.actionReply,
    required this.actionShare,
    required this.actionBookmark,
    required this.statusConnected,
    required this.statusWarning,
    required this.statusError,
  });

  final XThemeMode themeMode;
  final XAccentColor accentColor;

  final Color surface;
  final Color surfaceElevated;
  final Color surfaceHover;
  final Color surfaceSubtle;
  final Color scrim;
  final Color divider;
  final Color borderStrong;
  final Color threadLine;

  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkTertiary;

  final Color accent;
  final Color accentPressed;
  final Color accentSoft;
  final Color onAccent;

  final Color actionLike;
  final Color actionDislike;
  final Color actionReply;
  final Color actionShare;
  final Color actionBookmark;

  final Color statusConnected;
  final Color statusWarning;
  final Color statusError;

  bool get isDark =>
      themeMode == XThemeMode.dim || themeMode == XThemeMode.lightsOut;

  factory XPalette.of(
    XThemeMode mode, [
    XAccentColor accentChoice = XAccentColor.blue,
  ]) {
    final accent = accentChoice.color;
    final accentPressed = accentChoice.pressedColor;
    final onAccent = accentChoice.onColor;

    switch (mode) {
      case XThemeMode.system:
      case XThemeMode.light:
        return XPalette(
          themeMode: XThemeMode.light,
          accentColor: accentChoice,
          surface: const Color(0xFFFFFFFF),
          surfaceElevated: const Color(0xFFF7F9F9),
          surfaceHover: const Color(0xFFEFF3F4),
          surfaceSubtle: const Color(0xFFF7F9F9),
          scrim: const Color(0x66000000),
          divider: const Color(0xFFEFF3F4),
          borderStrong: const Color(0xFFCFD9DE),
          threadLine: const Color(0xFFCFD9DE),
          inkPrimary: const Color(0xFF0F1419),
          inkSecondary: const Color(0xFF536471),
          inkTertiary: const Color(0xFF657786),
          accent: accent,
          accentPressed: accentPressed,
          accentSoft: accent.withValues(alpha: 0.12),
          onAccent: onAccent,
          actionLike: const Color(0xFFF91880),
          actionDislike: const Color(0xFFD97706),
          actionReply: const Color(0xFF1D9BF0),
          actionShare: const Color(0xFF00BA7C),
          actionBookmark: const Color(0xFF1D9BF0),
          statusConnected: const Color(0xFF00BA7C),
          statusWarning: const Color(0xFFD97706),
          statusError: const Color(0xFFF4212E),
        );
      case XThemeMode.dim:
        // Classic X Dim (#15202B) paired with ccrsxx/twitter-clone Dim surfaces
        // and Bluesky ALF dim contrast ratios.
        return XPalette(
          themeMode: mode,
          accentColor: accentChoice,
          surface: const Color(0xFF15202B),
          surfaceElevated: const Color(0xFF1E2732),
          surfaceHover: const Color(0xFF22303C),
          surfaceSubtle: const Color(0xFF253341),
          scrim: const Color(0x805B7083),
          divider: const Color(0xFF38444D),
          borderStrong: const Color(0xFF536471),
          threadLine: const Color(0xFF38444D),
          inkPrimary: const Color(0xFFF7F9F9),
          inkSecondary: const Color(0xFF8B98A5),
          inkTertiary: const Color(0xFF6E7F8D),
          accent: accent,
          accentPressed: accentPressed,
          accentSoft: accent.withValues(alpha: 0.16),
          onAccent: onAccent,
          actionLike: const Color(0xFFF91880),
          actionDislike: const Color(0xFFF59E0B),
          actionReply: const Color(0xFF1D9BF0),
          actionShare: const Color(0xFF00BA7C),
          actionBookmark: const Color(0xFF1D9BF0),
          statusConnected: const Color(0xFF00BA7C),
          statusWarning: const Color(0xFFF59E0B),
          statusError: const Color(0xFFF4212E),
        );
      case XThemeMode.lightsOut:
        return XPalette(
          themeMode: mode,
          accentColor: accentChoice,
          surface: const Color(0xFF000000),
          surfaceElevated: const Color(0xFF16181C),
          surfaceHover: const Color(0xFF202327),
          surfaceSubtle: const Color(0xFF16181C),
          scrim: const Color(0x8C5B7083),
          divider: const Color(0xFF2F3336),
          borderStrong: const Color(0xFF3E4144),
          threadLine: const Color(0xFF333639),
          inkPrimary: const Color(0xFFE7E9EA),
          inkSecondary: const Color(0xFF71767B),
          inkTertiary: const Color(0xFF5B6166),
          accent: accent,
          accentPressed: accentPressed,
          accentSoft: accent.withValues(alpha: 0.18),
          onAccent: onAccent,
          actionLike: const Color(0xFFF91880),
          actionDislike: const Color(0xFFF59E0B),
          actionReply: const Color(0xFF1D9BF0),
          actionShare: const Color(0xFF00BA7C),
          actionBookmark: const Color(0xFF1D9BF0),
          statusConnected: const Color(0xFF00BA7C),
          statusWarning: const Color(0xFFF59E0B),
          statusError: const Color(0xFFF4212E),
        );
    }
  }

  @override
  XPalette copyWith({
    XThemeMode? themeMode,
    XAccentColor? accentColor,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceHover,
    Color? surfaceSubtle,
    Color? scrim,
    Color? divider,
    Color? borderStrong,
    Color? threadLine,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkTertiary,
    Color? accent,
    Color? accentPressed,
    Color? accentSoft,
    Color? onAccent,
    Color? actionLike,
    Color? actionDislike,
    Color? actionReply,
    Color? actionShare,
    Color? actionBookmark,
    Color? statusConnected,
    Color? statusWarning,
    Color? statusError,
  }) {
    return XPalette(
      themeMode: themeMode ?? this.themeMode,
      accentColor: accentColor ?? this.accentColor,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceHover: surfaceHover ?? this.surfaceHover,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      scrim: scrim ?? this.scrim,
      divider: divider ?? this.divider,
      borderStrong: borderStrong ?? this.borderStrong,
      threadLine: threadLine ?? this.threadLine,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkTertiary: inkTertiary ?? this.inkTertiary,
      accent: accent ?? this.accent,
      accentPressed: accentPressed ?? this.accentPressed,
      accentSoft: accentSoft ?? this.accentSoft,
      onAccent: onAccent ?? this.onAccent,
      actionLike: actionLike ?? this.actionLike,
      actionDislike: actionDislike ?? this.actionDislike,
      actionReply: actionReply ?? this.actionReply,
      actionShare: actionShare ?? this.actionShare,
      actionBookmark: actionBookmark ?? this.actionBookmark,
      statusConnected: statusConnected ?? this.statusConnected,
      statusWarning: statusWarning ?? this.statusWarning,
      statusError: statusError ?? this.statusError,
    );
  }

  @override
  XPalette lerp(ThemeExtension<XPalette>? other, double t) {
    if (other is! XPalette) return this;
    return XPalette(
      themeMode: t < 0.5 ? themeMode : other.themeMode,
      accentColor: t < 0.5 ? accentColor : other.accentColor,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      surfaceElevated:
          Color.lerp(surfaceElevated, other.surfaceElevated, t) ??
              surfaceElevated,
      surfaceHover:
          Color.lerp(surfaceHover, other.surfaceHover, t) ?? surfaceHover,
      surfaceSubtle:
          Color.lerp(surfaceSubtle, other.surfaceSubtle, t) ?? surfaceSubtle,
      scrim: Color.lerp(scrim, other.scrim, t) ?? scrim,
      divider: Color.lerp(divider, other.divider, t) ?? divider,
      borderStrong:
          Color.lerp(borderStrong, other.borderStrong, t) ?? borderStrong,
      threadLine: Color.lerp(threadLine, other.threadLine, t) ?? threadLine,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t) ?? inkPrimary,
      inkSecondary:
          Color.lerp(inkSecondary, other.inkSecondary, t) ?? inkSecondary,
      inkTertiary: Color.lerp(inkTertiary, other.inkTertiary, t) ?? inkTertiary,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentPressed:
          Color.lerp(accentPressed, other.accentPressed, t) ?? accentPressed,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t) ?? accentSoft,
      onAccent: Color.lerp(onAccent, other.onAccent, t) ?? onAccent,
      actionLike: Color.lerp(actionLike, other.actionLike, t) ?? actionLike,
      actionDislike:
          Color.lerp(actionDislike, other.actionDislike, t) ?? actionDislike,
      actionReply: Color.lerp(actionReply, other.actionReply, t) ?? actionReply,
      actionShare: Color.lerp(actionShare, other.actionShare, t) ?? actionShare,
      actionBookmark:
          Color.lerp(actionBookmark, other.actionBookmark, t) ?? actionBookmark,
      statusConnected:
          Color.lerp(statusConnected, other.statusConnected, t) ??
              statusConnected,
      statusWarning:
          Color.lerp(statusWarning, other.statusWarning, t) ?? statusWarning,
      statusError: Color.lerp(statusError, other.statusError, t) ?? statusError,
    );
  }
}

extension XPaletteBuildContext on BuildContext {
  XPalette get xPalette {
    final ext = Theme.of(this).extension<XPalette>();
    if (ext != null) return ext;
    return Theme.of(this).brightness == Brightness.dark
        ? XPalette.of(XThemeMode.lightsOut)
        : XPalette.of(XThemeMode.light);
  }
}
