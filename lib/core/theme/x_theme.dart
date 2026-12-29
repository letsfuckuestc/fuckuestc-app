import 'package:flutter/material.dart';

import 'x_colors.dart';

export 'x_colors.dart';
export 'x_motion.dart';

/// Builds a complete Material 3 [ThemeData] configured with [XPalette] for any
/// `(XThemeMode, XAccentColor)` pair.
abstract final class XTheme {
  /// Tabular figures feature setting for flicker-free counters (likes/replies).
  static const List<FontFeature> tabularFigures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static ThemeData build(
    XThemeMode mode, {
    XAccentColor accent = XAccentColor.blue,
  }) {
    final palette = XPalette.of(mode, accent);
    final isDark = palette.isDark;
    final brightness = mode.brightness;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: palette.accent,
      onPrimary: palette.onAccent,
      primaryContainer: palette.accentSoft,
      onPrimaryContainer: palette.inkPrimary,
      secondary: palette.actionShare,
      onSecondary: Colors.white,
      secondaryContainer: palette.surfaceElevated,
      onSecondaryContainer: palette.inkPrimary,
      tertiary: palette.actionLike,
      onTertiary: Colors.white,
      error: palette.statusError,
      onError: Colors.white,
      surface: palette.surface,
      onSurface: palette.inkPrimary,
      surfaceContainerLowest: palette.surface,
      surfaceContainerLow: palette.surfaceElevated,
      surfaceContainer: palette.surfaceElevated,
      surfaceContainerHigh: palette.surfaceHover,
      surfaceContainerHighest: palette.surfaceSubtle,
      onSurfaceVariant: palette.inkSecondary,
      outline: palette.borderStrong,
      outlineVariant: palette.divider,
      shadow: Colors.black,
      scrim: palette.scrim,
      inverseSurface:
          isDark ? const Color(0xFFFFFFFF) : const Color(0xFF0F1419),
      onInverseSurface:
          isDark ? const Color(0xFF0F1419) : const Color(0xFFFFFFFF),
      inversePrimary: palette.accentPressed,
    );

    final baseTextTheme =
        (isDark ? Typography.whiteMountainView : Typography.blackMountainView)
            .apply(
      bodyColor: palette.inkPrimary,
      displayColor: palette.inkPrimary,
    );

    final textTheme = baseTextTheme.copyWith(
      headlineSmall: baseTextTheme.headlineSmall?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w800,
        height: 1.25,
        letterSpacing: -0.2,
      ),
      titleLarge: baseTextTheme.titleLarge?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        height: 1.3,
      ),
      titleMedium: baseTextTheme.titleMedium?.copyWith(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        height: 1.35,
      ),
      titleSmall: baseTextTheme.titleSmall?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.35,
      ),
      bodyLarge: baseTextTheme.bodyLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        height: 1.48,
      ),
      bodyMedium: baseTextTheme.bodyMedium?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.45,
      ),
      bodySmall: baseTextTheme.bodySmall?.copyWith(
        fontSize: 13,
        color: palette.inkSecondary,
        height: 1.35,
      ),
      labelLarge: baseTextTheme.labelLarge?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        fontFeatures: tabularFigures,
      ),
      labelMedium: baseTextTheme.labelMedium?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: palette.inkSecondary,
        fontFeatures: tabularFigures,
      ),
      labelSmall: baseTextTheme.labelSmall?.copyWith(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: palette.inkSecondary,
        fontFeatures: tabularFigures,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: palette.surface,
      canvasColor: palette.surface,
      cardColor: palette.surfaceElevated,
      dividerColor: palette.divider,
      splashFactory: InkRipple.splashFactory,
      highlightColor: palette.surfaceHover.withValues(alpha: 0.55),
      hoverColor: palette.surfaceHover,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      textTheme: textTheme,
      iconTheme: IconThemeData(
        color: palette.inkSecondary,
        size: 20,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: palette.surface.withValues(alpha: 0.92),
        foregroundColor: palette.inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: palette.inkPrimary,
        ),
        iconTheme: IconThemeData(color: palette.inkPrimary, size: 22),
      ),
      dividerTheme: DividerThemeData(
        color: palette.divider,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: palette.surfaceElevated,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.divider),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: palette.divider),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        elevation: 2,
        shape: const CircleBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.onAccent,
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.inkPrimary,
          side: BorderSide(color: palette.borderStrong),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceElevated,
        hintStyle: TextStyle(color: palette.inkSecondary, fontSize: 14),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: palette.divider),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: palette.divider),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(color: palette.accent, width: 1.5),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: palette.inkPrimary,
        unselectedLabelColor: palette.inkSecondary,
        indicatorColor: palette.accent,
        indicatorSize: TabBarIndicatorSize.label,
        indicator: UnderlineTabIndicator(
          borderRadius: const BorderRadius.all(Radius.circular(2)),
          borderSide: BorderSide(color: palette.accent, width: 3),
        ),
        overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
          if (states.contains(WidgetState.pressed)) {
            return palette.accent.withValues(alpha: 0.10);
          }
          if (states.contains(WidgetState.hovered)) {
            return palette.surfaceHover;
          }
          return null;
        }),
        dividerColor: palette.divider,
        labelStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        unselectedLabelStyle:
            const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.accent,
        contentTextStyle: TextStyle(
          color: palette.onAccent,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[palette],
    );
  }
}
