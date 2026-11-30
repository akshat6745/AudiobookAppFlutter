import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aura_palette.dart';
import 'lumen_settings.dart';

/// Login first impression (§4.6): drifting light gathers into the app's
/// mark (a ring with a voice wave), then condenses into the sign-in card.
/// About 1.7 s, once per screen visit; skipped entirely on the Still tier.
class LumenLoginIntro extends ConsumerStatefulWidget {
  const LumenLoginIntro({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<LumenLoginIntro> createState() => _LumenLoginIntroState();
}

class _LumenLoginIntroState extends ConsumerState<LumenLoginIntro>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1700));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = lumenTierOf(context, ref) == LumenTier.still;
    if (still) return widget.child;
    if (!_started) {
      _started = true;
      _c.forward();
    }
    final aura = ref.watch(currentAuraProvider);
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        final card = Curves.easeOutCubic.transform(((t - 0.62) / 0.38).clamp(0.0, 1.0));
        return Stack(
          fit: StackFit.expand,
          children: [
            if (t < 1)
              IgnorePointer(
                child: CustomPaint(
                  painter: _GatherPainter(t: t, color: aura.dominant, accent: aura.vibrant),
                ),
              ),
            Opacity(
              opacity: card,
              child: Transform.translate(
                offset: Offset(0, 24 * (1 - card)),
                child: Transform.scale(scale: 0.96 + 0.04 * card, child: child),
              ),
            ),
          ],
        );
      },
      child: widget.child,
    );
  }
}

class _GatherPainter extends CustomPainter {
  _GatherPainter({required this.t, required this.color, required this.accent});
  final double t;
  final Color color;
  final Color accent;

  static const _n = 90;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(42);
    final c = Offset(size.width / 2, size.height * 0.42);
    const ring = 46.0;
    // Phase 1 (0–0.6): particles drift in to the mark. Phase 2 (0.6–1): the
    // mark condenses and fades as the card arrives.
    final gather = Curves.easeOutCubic.transform((t / 0.6).clamp(0.0, 1.0));
    final fade = 1 - ((t - 0.6) / 0.4).clamp(0.0, 1.0);
    final shrink = 1 - 0.5 * (1 - fade);

    for (var i = 0; i < _n; i++) {
      final start = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      final Offset target;
      if (i < 64) {
        final a = i / 64 * 2 * math.pi;
        target = c + Offset(math.cos(a), math.sin(a)) * ring * shrink;
      } else {
        // A small voice wave across the ring's middle.
        final k = (i - 64) / 25;
        final x = (k - 0.5) * ring * 1.3;
        final y = math.sin(k * math.pi * 3) * 10 * (1 - (2 * k - 1).abs());
        target = c + Offset(x, y) * shrink;
      }
      final stagger = (gather * 1.15 - rnd.nextDouble() * 0.15).clamp(0.0, 1.0);
      final p = Offset.lerp(start, target, stagger)!;
      final alpha = (0.25 + 0.75 * stagger) * fade;
      final col = i < 64 ? color : accent;
      canvas.drawCircle(
          p,
          3.5,
          Paint()
            ..color = col.withValues(alpha: 0.35 * alpha)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3));
      canvas.drawCircle(p, 1.3, Paint()..color = Colors.white.withValues(alpha: alpha));
    }
    if (gather > 0.9) {
      canvas.drawCircle(
          c,
          ring * shrink * 1.6,
          Paint()
            ..shader = RadialGradient(colors: [
              color.withValues(alpha: 0.28 * fade * (gather - 0.9) * 10),
              Colors.transparent,
            ]).createShader(Rect.fromCircle(center: c, radius: ring * 1.6)));
    }
  }

  @override
  bool shouldRepaint(_GatherPainter old) => old.t != t || old.color != color;
}
