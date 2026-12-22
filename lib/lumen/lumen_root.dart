import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/audio_providers.dart';
import '../theme/app_theme.dart';
import 'lumen_dock.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// Wraps the whole app when Lumen is on: the player and tabs above every
/// screen, and a soft haptic when a chapter finishes.
class LumenRoot extends ConsumerWidget {
  const LumenRoot({super.key, required this.child, this.router});
  final Widget child;

  /// The app router, for the global dock (which lives above it).
  final GoRouter? router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(lumenEnabledProvider)) return child;
    // Chapter finished while narrating → bloom haptic + optional swell.
    ref.listen(audioStateProvider.select((s) => (s.novel?.slug, s.chapter?.chapterNumber)),
        (prev, next) {
      final sameBook = prev?.$1 != null && prev!.$1 == next.$1;
      final advanced = (prev?.$2 ?? 0) > 0 && (next.$2 ?? 0) == prev!.$2! + 1;
      if (!sameBook || !advanced) return;
      final st = ref.read(lumenSettingsProvider);
      if (st.haptics) LumenHaptics.bloom();
      // The next chapter's first paragraph is still loading: not narrating.
      if (st.sound) LumenSounds.swell(narrating: false);
    });

    return ColoredBox(
      color: LumenColors.base,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Under a fully open player nothing shows: stop painting and
          // animating the app until it starts closing.
          ValueListenableBuilder<bool>(
            valueListenable: lumenPlayerCovering,
            child: child,
            builder: (_, covered, app) => Offstage(
              offstage: covered,
              child: TickerMode(enabled: !covered, child: app!),
            ),
          ),
          if (router != null) LumenDockHost(router: router!),
        ],
      ),
    );
  }
}

/// Lumen variant of the Lamplight theme: solid near-black surfaces, warm
/// white controls, no amber.
ThemeData buildLumenTheme() {
  final base = buildTheme();
  const raised = LumenColors.raised;
  const ink = LumenColors.ink;
  const rim = Color(0xFF34343A);
  const soft = LumenColors.line;
  const lit = Color(0xFF38383E);
  final scheme = base.colorScheme.copyWith(
    primary: ink,
    onPrimary: Colors.black,
    primaryContainer: lit,
    onPrimaryContainer: ink,
    secondary: ink,
    onSecondary: Colors.black,
    secondaryContainer: lit,
    onSecondaryContainer: ink,
    tertiary: ink,
    surface: raised,
    surfaceContainerLowest: LumenColors.base,
    surfaceContainerLow: raised,
    surfaceContainer: raised,
    surfaceContainerHigh: soft,
    surfaceContainerHighest: soft,
    onSurface: ink,
    onSurfaceVariant: LumenColors.muted,
    outline: rim,
    outlineVariant: soft,
    surfaceTint: Colors.transparent,
  );
  return base.copyWith(
    colorScheme: scheme,
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        side: WidgetStatePropertyAll(BorderSide(color: rim)),
        backgroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? lit : soft),
        foregroundColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? ink : LumenColors.muted),
        iconColor: const WidgetStatePropertyAll(ink),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: soft,
      selectedColor: lit,
      side: BorderSide(color: rim),
      checkmarkColor: ink,
      labelStyle: const TextStyle(fontSize: 13, color: ink),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        backgroundColor: soft,
        side: BorderSide(color: rim),
        shape: const StadiumBorder(),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          backgroundColor: ink, foregroundColor: Colors.black),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? Colors.black : LumenColors.muted),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? ink.withValues(alpha: 0.9)
              : soft),
      trackOutlineColor: WidgetStatePropertyAll(rim),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      activeTrackColor: ink,
      thumbColor: ink,
      inactiveTrackColor: rim,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: ink,
      linearTrackColor: rim,
    ),
    scaffoldBackgroundColor: LumenColors.base,
    canvasColor: LumenColors.base,
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: LumenColors.base,
      actionsIconTheme: const IconThemeData(color: ink),
    ),
    dividerTheme: base.dividerTheme.copyWith(color: soft),
    snackBarTheme: base.snackBarTheme.copyWith(backgroundColor: lit),
    tabBarTheme: const TabBarThemeData(
      indicatorColor: ink,
      labelColor: ink,
      unselectedLabelColor: LumenColors.muted,
      dividerColor: soft,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: raised,
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(LumenRadius.md),
      ),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: raised,
      modalBackgroundColor: raised,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: rim,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    dialogTheme: base.dialogTheme.copyWith(backgroundColor: raised),
    popupMenuTheme: const PopupMenuThemeData(color: soft),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      fillColor: raised,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(
          backgroundColor: LumenColors.base),
      // iOS keeps its edge swipe-back.
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
  );
}
