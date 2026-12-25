import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Shared color tokens for the app, including native player controls.
class SpotifyColors {
  SpotifyColors._();

  static bool _isDark = true;
  static bool get isDark => _isDark;
  static void setDarkMode(bool dark) => _isDark = dark;

  static Color get scaffoldBackground =>
      _isDark ? const Color(0xFF0B0E17) : const Color(0xFFF4F6FA);
  static Color get surface => _isDark ? const Color(0xFF171C29) : Colors.white;
  static Color get elevated =>
      _isDark ? const Color(0xFF242B3B) : const Color(0xFFE6EAF3);
  static Color get accent => _isDark ? mint : const Color(0xFF006B57);
  static Color get accentFill => mint;
  static Color get accentSurface =>
      _isDark ? const Color(0xFF15362F) : const Color(0xFFCCF6E9);
  static Color get textPrimary =>
      _isDark ? const Color(0xFFF5F7FF) : const Color(0xFF101629);
  static Color get textSecondary =>
      _isDark ? const Color(0xFFABB4C9) : const Color(0xFF535E76);
  static Color get divider =>
      _isDark ? const Color(0xFF2C3447) : const Color(0xFFDCE2EE);
  static Color get navBarBackground => scaffoldBackground;
  static Color get onAccent => _isDark ? onFill : Colors.white;
  static const Color onFill = Color(0xFF032C27);
  static const Color mint = Color(0xFF70F2CD);
  static const Color happy = Color(0xFFFFCD74);
  static const Color lonely = Color(0xFFB7A6FF);
  static const Color enjoyment = Color(0xFFFF8E9A);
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
      return SpotifyColors.accent;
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

  final colorScheme = ColorScheme.fromSeed(
    seedColor: SpotifyColors.mint,
    brightness: isDark ? Brightness.dark : Brightness.light,
    primary: SpotifyColors.accent,
    onPrimary: SpotifyColors.onAccent,
    secondary: SpotifyColors.accent,
    onSecondary: SpotifyColors.onAccent,
    surface: SpotifyColors.surface,
    onSurface: SpotifyColors.textPrimary,
    onSurfaceVariant: SpotifyColors.textSecondary,
    surfaceContainerHighest: SpotifyColors.elevated,
    outlineVariant: SpotifyColors.divider,
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(18),
    borderSide: BorderSide.none,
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
            fontSize: 32,
            letterSpacing: -1.1,
            height: 1.1,
            fontWeight: FontWeight.w700,
          ),
          titleLarge: TextStyle(
            fontSize: 21,
            letterSpacing: -.55,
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
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: SpotifyColors.elevated.withValues(alpha: .7),
      hintStyle: TextStyle(
        color: SpotifyColors.textSecondary,
        fontWeight: FontWeight.w400,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: SpotifyColors.accent, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        textStyle: TextStyle(
          fontFamily: labelFamily,
          fontSize: 15,
          fontWeight: FontWeight.w700,
        ),
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: SpotifyColors.divider),
        foregroundColor: SpotifyColors.textPrimary,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: SpotifyColors.elevated,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: SpotifyColors.textPrimary,
    ),
    bottomNavigationBarTheme: BottomNavigationBarThemeData(
      backgroundColor: SpotifyColors.navBarBackground,
      selectedItemColor: SpotifyColors.accent,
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
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: SpotifyColors.accent,
      inactiveTrackColor: SpotifyColors.textSecondary.withValues(alpha: 0.3),
      thumbColor: SpotifyColors.accent,
      overlayColor: SpotifyColors.accent.withValues(alpha: 0.16),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: SpotifyColors.surface,
      selectedColor: SpotifyColors.accent,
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
