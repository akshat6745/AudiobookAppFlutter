import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/audio_providers.dart';
import '../theme/app_theme.dart';
import 'aura_field.dart';
import 'hyperspace.dart';
import 'liquid_reveal.dart';
import 'lumen_dock.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';

/// Wraps the whole app when Lumen is on: black base, the aura field behind
/// every screen, touch ripples, and the chapter-finished "bloom".
class LumenRoot extends ConsumerWidget {
  const LumenRoot({super.key, required this.child, this.router});
  final Widget child;

  /// The app router, for the global dock (which lives above it).
  final GoRouter? router;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(lumenEnabledProvider)) return child;
    PlaybackPulse.fps = switch (lumenTierOf(context, ref)) {
      LumenTier.full => 30,
      LumenTier.lite => 15,
      LumenTier.still => 0,
    };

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
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          LumenAuraField.ripple(e.position);
          lumenPointer.value = e.position;
        },
        onPointerMove: (e) => lumenPointer.value = e.position,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Under a fully open player nothing shows: stop painting and
            // animating the app (and the aura) until it starts closing.
            ValueListenableBuilder<bool>(
              valueListenable: lumenPlayerCovering,
              child: Stack(
                fit: StackFit.expand,
                children: [const LumenAuraField(), child],
              ),
              builder: (_, covered, app) => Offstage(
                offstage: covered,
                child: TickerMode(enabled: !covered, child: app!),
              ),
            ),
            if (router != null) LumenDockHost(router: router!),
          ],
        ),
      ),
    );
  }
}

/// Lumen variant of the Lamplight theme: screens become transparent so the
/// aura shows through; sheets and dialogs become dark glass.
ThemeData buildLumenTheme() {
  final base = buildTheme();
  // Nearly solid: a sheet over the reader must never let text bleed through.
  const glassFill = Color(0xF50B0B10);
  const ink = LumenColors.ink;
  final rim = Colors.white.withValues(alpha: 0.12);
  final soft = Colors.white.withValues(alpha: 0.06);
  final lit = Colors.white.withValues(alpha: 0.14);
  // Lumen's own palette: soft white light on dark glass. No Lamplight amber
  // (the book's aura is the only colour in the app).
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
    surface: const Color(0xFF0B0B10),
    onSurface: ink,
    onSurfaceVariant: LumenColors.inkMid,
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
            s.contains(WidgetState.selected) ? ink : LumenColors.inkMid),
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
          s.contains(WidgetState.selected) ? Colors.black : LumenColors.inkMid),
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
    scaffoldBackgroundColor: Colors.transparent,
    canvasColor: Colors.transparent,
    appBarTheme: base.appBarTheme.copyWith(backgroundColor: Colors.transparent),
    cardTheme: base.cardTheme.copyWith(
      color: Colors.white.withValues(alpha: 0.05),
      shape: RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(LumenRadius.md),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      backgroundColor: glassFill,
      modalBackgroundColor: glassFill,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: Colors.white24,
      // Glass edge: a hairline of light along the top.
      shape: RoundedSuperellipseBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        side: BorderSide(color: rim),
      ),
    ),
    dialogTheme: base.dialogTheme.copyWith(backgroundColor: glassFill),
    popupMenuTheme: const PopupMenuThemeData(color: glassFill),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      fillColor: Colors.white.withValues(alpha: 0.06),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      // Hyperspace tunnel: pages fly in from depth (fades on Still).
      TargetPlatform.android: HyperspacePageTransitionsBuilder(),
      // iOS keeps its edge swipe-back.
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
  );
}
