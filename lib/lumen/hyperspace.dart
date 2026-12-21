import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aura_palette.dart';
import 'lumen_settings.dart';

/// Hyperspace tunnel page transition: the old page flies past the camera,
/// light streaks radiate from the centre, and the new page arrives out of
/// the depth. Popping runs it backwards (you fall back out of the tunnel).
class HyperspacePageTransitionsBuilder extends PageTransitionsBuilder {
  const HyperspacePageTransitionsBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 280);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _Hyperspace(
        animation: animation, secondary: secondaryAnimation, child: child);
  }
}

class _Hyperspace extends ConsumerWidget {
  const _Hyperspace(
      {required this.animation, required this.secondary, required this.child});
  final Animation<double> animation;
  final Animation<double> secondary;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final still = lumenTierOf(context, ref) == LumenTier.still;
    if (still) {
      return FadeTransition(
          opacity: animation,
          child: FadeTransition(
              opacity: ReverseAnimation(secondary), child: child));
    }
    final aura = ref.watch(currentAuraProvider);
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondary]),
      // Its own layer: the page is drawn once and then only scaled/faded,
      // instead of being re-recorded on every frame of the transition.
      child: RepaintBoundary(child: child),
      builder: (context, child) {
        final a = animation.value;
        final s = secondary.value;
        // Arriving: from deep (small) to the glass plane.
        // Starts on the first frame, so the tap is answered at once.
        final inT = Curves.easeOutCubic.transform(a.clamp(0.0, 1.0));
        // Leaving: past the camera (big, fading).
        final outT = Curves.easeInCubic.transform(s);
        final scale = (0.7 + 0.3 * inT) * (1 + 0.35 * outT);
        final opacity = inT * (1 - outT);
        final streak = math.sin(math.pi * a.clamp(0.0, 1.0));
        return Stack(
          fit: StackFit.expand,
          children: [
            Opacity(
              opacity: opacity.clamp(0.0, 1.0),
              child: Transform.scale(scale: scale, child: child),
            ),
            if (streak > 0.02 && a < 1)
              IgnorePointer(
                child: CustomPaint(
                  painter: _StreakPainter(
                      t: a, strength: streak, color: aura.dominant, accent: aura.vibrant),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _StreakPainter extends CustomPainter {
  _StreakPainter(
      {required this.t, required this.strength, required this.color, required this.accent});
  final double t;
  final double strength;
  final Color color;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final maxR = size.longestSide * 0.75;
    final rnd = math.Random(7);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    // Tunnel glow at the vanishing point.
    canvas.drawCircle(
        c,
        maxR * 0.35,
        Paint()
          ..shader = RadialGradient(colors: [
            color.withValues(alpha: 0.35 * strength),
            Colors.transparent,
          ]).createShader(Rect.fromCircle(center: c, radius: maxR * 0.35)));
    for (var i = 0; i < 56; i++) {
      final ang = rnd.nextDouble() * 2 * math.pi;
      final speed = 0.6 + rnd.nextDouble() * 0.9;
      final phase = rnd.nextDouble();
      final d = ((phase + t * speed) % 1.0);
      final r0 = maxR * d * d;
      final len = maxR * (0.06 + 0.35 * d) * strength;
      final dir = Offset(math.cos(ang), math.sin(ang));
      final p0 = c + dir * r0;
      final p1 = c + dir * (r0 + len);
      final col = i.isEven ? Colors.white : (i % 3 == 0 ? accent : color);
      paint
        ..strokeWidth = 0.6 + 1.6 * d
        ..color = col.withValues(alpha: 0.7 * strength * d);
      canvas.drawLine(p0, p1, paint);
    }
  }

  @override
  bool shouldRepaint(_StreakPainter old) => old.t != t || old.color != color;
}
