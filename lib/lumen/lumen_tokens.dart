import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Lumen design tokens (docs/DESIGN_2100.md §2). Lamplight's [AppColors]
/// still drive the Material theme; Lumen adds a black base, ink opacities,
/// the aura fallback and the four motion springs.
class LumenColors {
  static const base = Color(0xFF000000);
  static const ink = Color(0xFFF4F1EA);
  static Color inkHigh = ink.withValues(alpha: 0.92);
  static Color inkMid = ink.withValues(alpha: 0.64);
  static Color inkLow = ink.withValues(alpha: 0.38);

  /// Fallback aura when a book has no cover (Lamplight amber, ember, violet).
  static const auraAmber = Color(0xFFE8B66B);
  static const auraEmber = Color(0xFFE09A6E);
  static const auraViolet = Color(0xFF3B2A5C);
}

class LumenRadius {
  static const sm = 12.0;
  static const md = 20.0;
  static const lg = 32.0;
  static const pill = 999.0;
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

/// Section labels: small caps, wide tracking.
class LumenText {
  static TextStyle label([Color? c]) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 2.2,
        color: c ?? LumenColors.inkMid,
      );

  static const display = TextStyle(
    fontSize: 34,
    fontWeight: FontWeight.w300,
    letterSpacing: -0.8,
    height: 1.05,
    color: LumenColors.ink,
  );
}
