import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../theme/app_theme.dart';

/// Lumen design tokens (docs/design/CALM_DIRECTION.md): near-black, warm
/// white, and one quiet colour from the cover of the book that is playing.
class LumenColors {
  static const base = Color(0xFF0C0C0E);

  /// Mini player, sheets, fields: solid, never see-through.
  static const raised = Color(0xFF17171A);
  static const line = Color(0xFF242428);
  static const ink = Color(0xFFF3F0EA);

  /// Reading text that is neither being spoken nor stepped back.
  static const text = Color(0xFFC4C1BB);
  static const muted = Color(0xFF9D9A94);

  /// Words still to be spoken.
  static const dim = Color(0xFF85827D);

  /// Covers without a usable colour (Lamplight amber, ember, violet).
  static const auraAmber = Color(0xFFE8B66B);
  static const auraEmber = Color(0xFFE09A6E);
  static const auraViolet = Color(0xFF3B2A5C);
}

class LumenRadius {
  static const sm = 12.0;
  static const md = 18.0;
  static const lg = 28.0;
}

/// The four springs. All motion goes through these; under "reduce motion"
/// [LumenMotion.run] degrades to a 150 ms fade-style tween.
enum LumenSpring { snap, glide, float, morph }

class LumenMotion {
  static SpringDescription spring(LumenSpring s) => switch (s) {
        LumenSpring.snap =>
          const SpringDescription(mass: 1, stiffness: 700, damping: 38),
        LumenSpring.glide =>
          const SpringDescription(mass: 1, stiffness: 300, damping: 30),
        LumenSpring.float =>
          const SpringDescription(mass: 1, stiffness: 120, damping: 18),
        LumenSpring.morph =>
          const SpringDescription(mass: 1, stiffness: 400, damping: 34),
      };

  static const reducedDuration = Duration(milliseconds: 150);

  /// Drive [c] to [target] on spring [s], carrying the gesture [velocity]
  /// (units of the controller value per second).
  static TickerFuture run(
    AnimationController c,
    double target,
    LumenSpring s, {
    double velocity = 0,
    bool reduced = false,
  }) {
    if (reduced) {
      return c.animateTo(target,
          duration: reducedDuration, curve: Curves.easeOut);
    }
    final sim = SpringSimulation(spring(s), c.value, target, velocity,
        tolerance: const Tolerance(distance: 0.001, velocity: 0.01));
    // Going down must run "backward", or the controller ends as
    // `completed` at 0 instead of `dismissed` and listeners waiting for
    // dismissal (e.g. the dock closing its player layer) never fire.
    return target < c.value ? c.animateBackWith(sim) : c.animateWith(sim);
  }
}

class LumenText {
  static const page = TextStyle(
    fontSize: 32,
    height: 1.15,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.9,
    color: LumenColors.ink,
  );
  static const section = TextStyle(
      fontSize: 19,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
      color: LumenColors.ink);
  static const small = TextStyle(fontSize: 13, color: LumenColors.muted);

  /// Book titles and anything quoted from a book.
  static const book = TextStyle(
    fontFamily: AppText.serifFamily,
    fontFamilyFallback: AppText.serifFallback,
    fontSize: 23,
    height: 1.18,
    fontWeight: FontWeight.w500,
    color: LumenColors.ink,
  );
}

/// The book's colour as a dark surface: [lightness] 0.1 (barely) to 0.3.
Color lumenTint(Color accent, double lightness) {
  final c = HSLColor.fromColor(accent);
  return c
      .withSaturation(c.saturation.clamp(0.0, 0.34))
      .withLightness(lightness)
      .toColor();
}

/// The one main action of a screen: a pill in the book's colour.
ButtonStyle lumenPill(double height, Color color) => FilledButton.styleFrom(
      backgroundColor: color,
      foregroundColor: LumenColors.base,
      minimumSize: Size(0, height),
      padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    );
