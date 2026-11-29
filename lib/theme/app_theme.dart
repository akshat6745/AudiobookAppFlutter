import 'package:flutter/material.dart';

/// "Lamplight" palette — warm, dark, quiet. Covers and text are the
/// brightest things on screen; amber is the single accent (play, progress,
/// active paragraph). See docs/PRODUCT_AUDIT.md §6.
///
/// Field names are kept from the original palette so every screen picks up
/// the new look without per-file edits.
class AppColors {
  static const primary = Color(0xFFE8B66B); // lamplight amber
  static const onPrimary = Color(0xFF2B1D08);
  static const primaryDark = Color(0xFFB98A42);
  static const accent = Color(0xFFE09A6E); // terracotta: in-progress / attention
  static const success = Color(0xFF86B98B); // sage: downloaded / done
  static const error = Color(0xFFE2736B);

  static const bgDark = Color(0xFF121013);
  static const surfaceDark = Color(0xFF1B191D);
  static const cardDark = Color(0xFF252228);
  static const outline = Color(0xFF332F36);
  static const textDark = Color(0xFFF2EDE4);
  static const textMuted = Color(0xFFA29C94);
}

/// 4-pt spacing scale. Screen gutter is [gutter].
class AppSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const gutter = 20.0;
}

class AppRadius {
  /// Books have near-square corners; heavy rounding reads as an app tile.
  static const cover = 6.0;
  static const card = 14.0;
  static const sheet = 24.0;
}

class AppText {
  /// Long-form reading face: Noto Serif on Android, Georgia on iOS. Platform
  /// fonts, so no bundled font assets.
  static const serifFamily = 'serif';
  static const serifFallback = ['Georgia', 'Noto Serif'];

  /// Small uppercase section labels ("CONTINUE LISTENING").
  static const overline = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.0,
    color: AppColors.textMuted,
  );
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.primary,
    brightness: Brightness.dark,
  ).copyWith(
    primary: AppColors.primary,
    onPrimary: AppColors.onPrimary,
    secondary: AppColors.accent,
    error: AppColors.error,
    surface: AppColors.surfaceDark,
    onSurface: AppColors.textDark,
    onSurfaceVariant: AppColors.textMuted,
    surfaceContainerLowest: AppColors.bgDark,
    surfaceContainerLow: AppColors.surfaceDark,
    surfaceContainer: AppColors.surfaceDark,
    surfaceContainerHigh: AppColors.cardDark,
    surfaceContainerHighest: AppColors.cardDark,
    outline: AppColors.outline,
    outlineVariant: AppColors.outline,
  );

  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme
      .apply(bodyColor: AppColors.textDark, displayColor: AppColors.textDark)
      .copyWith(
        headlineMedium: const TextStyle(
            fontSize: 28, fontWeight: FontWeight.w700, letterSpacing: -0.3),
        titleLarge:
            const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        titleMedium:
            const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        bodyMedium: const TextStyle(fontSize: 15, height: 1.4),
        bodySmall: const TextStyle(
            fontSize: 13, height: 1.4, color: AppColors.textMuted),
      );

  return base.copyWith(
    scaffoldBackgroundColor: AppColors.bgDark,
    textTheme: text,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.bgDark,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: CardThemeData(
      color: AppColors.cardDark,
      elevation: 0,
      margin: const EdgeInsets.all(AppSpace.sm),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surfaceDark,
      surfaceTintColor: Colors.transparent,
      indicatorColor: AppColors.primary.withValues(alpha: 0.16),
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: s.contains(WidgetState.selected)
              ? AppColors.textDark
              : AppColors.textMuted,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? AppColors.primary
              : AppColors.textMuted,
        ),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surfaceDark,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: AppColors.outline,
      shape: RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: AppColors.surfaceDark,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card + 6),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: AppColors.cardDark,
      selectedColor: AppColors.primary.withValues(alpha: 0.18),
      side: const BorderSide(color: AppColors.outline),
      shape: const StadiumBorder(),
      labelStyle: const TextStyle(fontSize: 13, color: AppColors.textDark),
      checkmarkColor: AppColors.primary,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.cardDark,
      contentTextStyle: const TextStyle(color: AppColors.textDark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: AppColors.primary,
      thumbColor: AppColors.primary,
      inactiveTrackColor: AppColors.outline,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.primary,
      linearTrackColor: AppColors.outline,
    ),
    dividerTheme: const DividerThemeData(
      color: AppColors.outline,
      thickness: 1,
      space: 1,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.textMuted,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.cardDark,
      hintStyle: const TextStyle(color: AppColors.textMuted),
      prefixIconColor: AppColors.textMuted,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        borderSide: BorderSide.none,
      ),
    ),
  );
}
