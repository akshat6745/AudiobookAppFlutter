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
            const LumenAuraField(),
            child,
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
  const glassFill = Color(0xE6101014);
  return base.copyWith(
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
