import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Cream, Ink Black & Orange editorial palette supporting both Dark and Light themes.
class SpotifyColors {
  SpotifyColors._();

  static bool _isDark = true;
  static bool get isDark => _isDark;

  static void setDarkMode(bool dark) {
    _isDark = dark;
  }

  // Core Brand Palette: Cream, Ink Black & Orange
  static const Color inkBlack = Color(0xFF101010);
  static const Color inkSurface = Color(0xFF1C1B1A);
  static const Color inkElevated = Color(0xFF272421);
  static const Color cream = Color(0xFFFAF7F0);
  static const Color creamSurface = Color(0xFFFFFFFF);
  static const Color creamElevated = Color(0xFFF0E9DC);
  static const Color orangeDark = Color(0xFFFF803D);
  static const Color orangeLight = Color(0xFFAD4318);

  static Color get scaffoldBackground => _isDark ? inkBlack : cream;
  static Color get surface => _isDark ? inkSurface : creamSurface;
  static Color get elevated => _isDark ? inkElevated : creamElevated;
  static Color get spotifyGreen => _isDark ? orangeDark : orangeLight;
  static Color get orangeAccent => spotifyGreen;
  static Color get accentFill => _isDark ? orangeDark : const Color(0xFFF98245);
  static Color get accentSurface =>
      _isDark ? const Color(0xFF38251C) : const Color(0xFFFCE6D7);
  static Color get textPrimary =>
      _isDark ? const Color(0xFFF8F5EF) : const Color(0xFF191815);
  static Color get textSecondary =>
      _isDark ? const Color(0xFFB6ADA4) : const Color(0xFF68645D);
  static Color get divider =>
      _isDark ? const Color(0xFF34302C) : const Color(0xFFE8E1D5);
  static Color get navBarBackground =>
      _isDark ? const Color(0xFF171615) : const Color(0xFFF4EFE5);
  static Color get onAccent => _isDark ? inkBlack : cream;
  static const Color onFill = Color(0xFF191815);

  // Mood Accents harmonized with Cream / Ink Black / Orange
  static const Color happy = Color(0xFFF59E0B);
  static const Color lonely = Color(0xFF6366F1);
  static const Color enjoyment = Color(0xFFFF6B2C);
}

Color moodColor(String category) {
  switch (category.trim().toLowerCase()) {
    case 'happy':
      return SpotifyColors.happy;
    case 'lonely':
      return SpotifyColors.lonely;
    case 'enjoyment':
      return SpotifyColors.enjoyment;
    default:
      return SpotifyColors.orangeAccent;
  }
}

LinearGradient moodGradient(String category) {
  final accent = moodColor(category);
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      accent.withValues(alpha: SpotifyColors.isDark ? 0.55 : 0.35),
      SpotifyColors.surface,
      SpotifyColors.scaffoldBackground,
    ],
    stops: const [0.0, 0.45, 1.0],
  );
}

ThemeData buildSpotifyTheme({bool isDark = true}) {
  SpotifyColors.setDarkMode(isDark);
  final typography = Typography.material2021(platform: defaultTargetPlatform);
  final labelFamily =
      (isDark ? typography.white : typography.black).labelLarge?.fontFamily;

  final colorScheme = isDark
      ? ColorScheme.dark(
          primary: SpotifyColors.orangeAccent,
          onPrimary: SpotifyColors.onAccent,
          secondary: SpotifyColors.orangeAccent,
          onSecondary: SpotifyColors.onAccent,
          surface: SpotifyColors.surface,
          onSurface: SpotifyColors.textPrimary,
          surfaceContainerHighest: SpotifyColors.elevated,
        )
      : ColorScheme.light(
          primary: SpotifyColors.orangeAccent,
          onPrimary: SpotifyColors.onAccent,
          secondary: SpotifyColors.orangeAccent,
          onSecondary: SpotifyColors.onAccent,
          surface: SpotifyColors.surface,
          onSurface: SpotifyColors.textPrimary,
          surfaceContainerHighest: SpotifyColors.elevated,
        );

  return ThemeData(
    useMaterial3: true,
    typography: typography,
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: SpotifyColors.scaffoldBackground,
    canvasColor: SpotifyColors.scaffoldBackground,
    cardColor: SpotifyColors.surface,
    dividerColor: SpotifyColors.divider,
    textTheme:
        const TextTheme(
          headlineSmall: TextStyle(
            fontSize: 29,
            height: 1.1,
            fontWeight: FontWeight.w700,
          ),
          titleLarge: TextStyle(
            fontSize: 22,
            height: 1.16,
            fontWeight: FontWeight.w700,
          ),
          titleMedium: TextStyle(
            fontSize: 17,
            height: 1.22,
            fontWeight: FontWeight.w600,
          ),
          bodyLarge: TextStyle(fontSize: 16, height: 1.35),
          bodyMedium: TextStyle(fontSize: 14, height: 1.35),
          bodySmall: TextStyle(fontSize: 12, height: 1.3),
        ).apply(
          bodyColor: SpotifyColors.textPrimary,
          displayColor: SpotifyColors.textPrimary,
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: SpotifyColors.textPrimary,
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: SpotifyColors.navBarBackground,
      selectedItemColor: SpotifyColors.orangeAccent,
      unselectedItemColor: SpotifyColors.textSecondary,
      type: BottomNavigationBarType.fixed,
      elevation: 0,
      selectedLabelStyle: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelStyle: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: SpotifyColors.elevated,
      contentTextStyle: TextStyle(color: SpotifyColors.textPrimary),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: SpotifyColors.surface,
      dragHandleColor: SpotifyColors.divider,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: SpotifyColors.orangeAccent,
      inactiveTrackColor: SpotifyColors.textSecondary.withValues(alpha: 0.3),
      thumbColor: SpotifyColors.orangeAccent,
      overlayColor: SpotifyColors.orangeAccent.withValues(alpha: 0.16),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: SpotifyColors.elevated,
      selectedColor: SpotifyColors.orangeAccent,
      labelStyle: TextStyle(
        fontFamily: labelFamily,
        color: SpotifyColors.textPrimary,
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: TextStyle(
        fontFamily: labelFamily,
        color: SpotifyColors.onAccent,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
  );
}
