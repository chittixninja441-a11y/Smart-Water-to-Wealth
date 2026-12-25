import 'package:material_ui/material_ui.dart';

/// Eco-scientific palette aligned with the Smart Waste-to-Wealth emblem:
/// deep forest emerald surfaces, leaf green, aqua teal, and wealth gold.
class AppColors {
  AppColors._();

  // Dark palette (default) — deep forest emerald
  static const Color darkBg = Color(0xFF071410);
  static const Color darkSurface = Color(0xFF0D1F19);
  static const Color darkCard = Color(0xFF132B22);
  static const Color darkCardElevated = Color(0xFF1A382D);
  static const Color darkBorder = Color(0xFF254D3E);
  static const Color darkText = Color(0xFFECFDF5);
  static const Color darkTextMuted = Color(0xFF94B8AB);

  // Accents & semantic states (emerald / aqua / gold)
  static const Color teal = Color(0xFF16A34A);
  static const Color cyan = Color(0xFF2DD4BF);
  static const Color gold = Color(0xFFFACC15);
  static const Color running = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
  static const Color emergency = Color(0xFFEF4444);
  static const Color emergencyDark = Color(0xFFDC2626);
  static const Color info = Color(0xFF38BDF8);

  // Light palette — fresh botanical mint-white
  static const Color lightBg = Color(0xFFF0F9F4);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightCard = Color(0xFFFFFFFF);
  static const Color lightCardSubtle = Color(0xFFF4FBF7);
  static const Color lightBorder = Color(0xFFCBDED5);
  static const Color lightText = Color(0xFF062C1E);
  static const Color lightTextMuted = Color(0xFF3D6656);
  static const Color tealDark = Color(0xFF065F46);
  static const Color cyanDark = Color(0xFF0F766E);
}

class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double radius = 16;
  static const double radiusSm = 12;
  static const double radiusXs = 8;
}

class AppTheme {
  AppTheme._();

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: AppColors.running,
      onPrimary: Color(0xFF052E16),
      secondary: AppColors.cyan,
      onSecondary: Color(0xFF042F2E),
      tertiary: AppColors.gold,
      onTertiary: Color(0xFF422006),
      surface: AppColors.darkSurface,
      onSurface: AppColors.darkText,
      surfaceContainerHighest: AppColors.darkCardElevated,
      outline: AppColors.darkBorder,
      error: AppColors.emergency,
      onError: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.darkBg,
      dividerColor: AppColors.darkBorder,
      cardTheme: CardThemeData(
        color: AppColors.darkCard,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          side: const BorderSide(color: AppColors.darkBorder, width: 1),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.darkSurface,
        foregroundColor: AppColors.darkText,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: AppColors.darkSurface,
        indicatorColor: AppColors.running.withValues(alpha: 0.22),
        selectedIconTheme: const IconThemeData(color: AppColors.cyan),
        selectedLabelTextStyle: const TextStyle(
          color: AppColors.darkText,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
        unselectedIconTheme: const IconThemeData(
          color: AppColors.darkTextMuted,
        ),
        unselectedLabelTextStyle: const TextStyle(
          color: AppColors.darkTextMuted,
          fontWeight: FontWeight.w500,
          fontSize: 13,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.darkSurface,
        indicatorColor: AppColors.running.withValues(alpha: 0.24),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppColors.cyan : AppColors.darkTextMuted,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.darkBg,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.cyan, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.emergency),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.running,
        thumbColor: AppColors.gold,
        inactiveTrackColor: AppColors.darkBorder,
        overlayColor: AppColors.gold.withValues(alpha: 0.16),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.darkCardElevated,
        contentTextStyle: const TextStyle(color: AppColors.darkText),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.darkCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          side: const BorderSide(color: AppColors.darkBorder),
        ),
      ),
    );
  }

  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: AppColors.tealDark,
      onPrimary: Colors.white,
      secondary: AppColors.cyanDark,
      onSecondary: Colors.white,
      tertiary: Color(0xFFCA8A04),
      onTertiary: Colors.white,
      surface: AppColors.lightSurface,
      onSurface: AppColors.lightText,
      surfaceContainerHighest: AppColors.lightBg,
      outline: AppColors.lightBorder,
      error: AppColors.emergencyDark,
      onError: Colors.white,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.lightBg,
      dividerColor: AppColors.lightBorder,
      cardTheme: CardThemeData(
        color: AppColors.lightCard,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          side: const BorderSide(color: AppColors.lightBorder, width: 1),
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.lightSurface,
        foregroundColor: AppColors.lightText,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: AppColors.lightSurface,
        indicatorColor: AppColors.tealDark.withValues(alpha: 0.14),
        selectedIconTheme: const IconThemeData(color: AppColors.tealDark),
        selectedLabelTextStyle: const TextStyle(
          color: AppColors.lightText,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
        unselectedIconTheme: const IconThemeData(
          color: AppColors.lightTextMuted,
        ),
        unselectedLabelTextStyle: const TextStyle(
          color: AppColors.lightTextMuted,
          fontWeight: FontWeight.w500,
          fontSize: 13,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.lightSurface,
        indicatorColor: AppColors.tealDark.withValues(alpha: 0.14),
        elevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.lightCardSubtle,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.lightBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
          borderSide: const BorderSide(color: AppColors.tealDark, width: 1.5),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: AppColors.tealDark,
        thumbColor: AppColors.cyanDark,
        inactiveTrackColor: AppColors.lightBorder,
        overlayColor: AppColors.cyanDark.withValues(alpha: 0.16),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          side: const BorderSide(color: AppColors.lightBorder),
        ),
      ),
    );
  }
}
