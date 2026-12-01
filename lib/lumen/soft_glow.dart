import 'package:flutter/material.dart';

/// A soft coloured light behind [child], like a blurred shadow but drawn
/// as one radial gradient: looks the same, costs almost nothing (a blurred
/// BoxShadow is re-blurred on every frame the screen redraws).
class SoftGlow extends StatelessWidget {
  const SoftGlow({
    super.key,
    required this.child,
    required this.color,
    this.spread = 40,
    this.offset = Offset.zero,
  });

  final Widget child;
  final Color color;

  /// How far the light reaches past the child's edges.
  final double spread;
  final Offset offset;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _GlowPainter(color, spread, offset),
      child: child,
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.color, this.spread, this.offset);
  final Color color;
  final double spread;
  final Offset offset;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).shift(offset).inflate(spread);
    final c = rect.center;
    final rx = rect.width / 2, ry = rect.height / 2;
    canvas.save();
    // An ellipse fitted to the child: scale a circle vertically.
    canvas.translate(c.dx, c.dy);
    canvas.scale(1, ry / rx);
    canvas.drawCircle(
      Offset.zero,
      rx,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: color.a * 0.45), color.withValues(alpha: 0)],
          stops: const [0.35, 0.65, 1],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: rx)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlowPainter old) =>
      old.color != color || old.spread != spread || old.offset != offset;
}
