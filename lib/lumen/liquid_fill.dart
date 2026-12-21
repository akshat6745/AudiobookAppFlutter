import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aura_palette.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';

/// Downloads tile fill (§4.5): liquid light rising to the downloaded share.
/// The surface waves only while chapters are landing (and only on Full).
class LiquidFill extends ConsumerStatefulWidget {
  const LiquidFill({
    super.key,
    required this.fill,
    required this.flowing,
    required this.child,
  });

  /// 0..1 share of the book on the phone.
  final double fill;
  final bool flowing;
  final Widget child;

  @override
  ConsumerState<LiquidFill> createState() => _LiquidFillState();
}

class _LiquidFillState extends ConsumerState<LiquidFill> {
  /// 0..1 through one wave (3 s), on the shared 30 fps clock rather than
  /// every display frame.
  final _wave = ValueNotifier<double>(0);
  late final FramePacer _pacer = FramePacer(
      (t) => _wave.value = (t.inMilliseconds % 3000) / 3000);

  @override
  void dispose() {
    _pacer.dispose();
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aura = ref.watch(currentAuraProvider);
    final animate =
        widget.flowing && lumenTierOf(context, ref) == LumenTier.full;
    animate ? _pacer.start() : _pacer.stop();
    return Semantics(
      value: '${(widget.fill * 100).round()}% downloaded',
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: widget.fill.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (_, fill, child) => CustomPaint(
          painter: _LiquidPainter(
            repaint: _wave,
            fill: fill,
            phase: () => _wave.value,
            waving: animate,
            color: aura.dominant,
          ),
          child: child,
        ),
        child: widget.child,
      ),
    );
  }
}

class _LiquidPainter extends CustomPainter {
  _LiquidPainter({
    required Listenable repaint,
    required this.fill,
    required this.phase,
    required this.waving,
    required this.color,
  }) : super(repaint: repaint);

  final double fill;
  final double Function() phase;
  final bool waving;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (fill <= 0) return;
    final top = size.height * (1 - fill);
    final amp = waving ? 3.0 : 0.0;
    final ph = phase() * 2 * math.pi;
    final path = Path()..moveTo(0, size.height);
    for (double x = 0; x <= size.width; x += 6) {
      path.lineTo(x, top + math.sin(x / size.width * 4 * math.pi + ph) * amp);
    }
    path
      ..lineTo(size.width,
          top + math.sin(4 * math.pi + ph) * amp) // square right edge
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.22), color.withValues(alpha: 0.06)],
        ).createShader(Rect.fromLTRB(0, top, size.width, size.height)),
    );
    // The bright meniscus.
    final surface = Path();
    for (double x = 0; x <= size.width; x += 6) {
      final y = top + math.sin(x / size.width * 4 * math.pi + ph) * amp;
      x == 0 ? surface.moveTo(x, y) : surface.lineTo(x, y);
    }
    canvas.drawPath(
      surface,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = color.withValues(alpha: 0.6)
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 2),
    );
  }

  @override
  bool shouldRepaint(_LiquidPainter old) =>
      old.fill != fill || old.waving != waving || old.color != color;
}
