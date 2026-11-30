import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aura_palette.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// The last pointer position anywhere in the app (set by LumenRoot).
final lumenPointer = ValueNotifier<Offset?>(null);

/// Liquid reveal: [text] is drawn as a hollow outline; a gooey blob of
/// light (three chained, lagging drops) follows your finger, or drifts on
/// its own when idle, and fills the letters with the book's colours where
/// it passes.
class LiquidRevealText extends ConsumerStatefulWidget {
  const LiquidRevealText(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  ConsumerState<LiquidRevealText> createState() => _LiquidRevealTextState();
}

class _LiquidRevealTextState extends ConsumerState<LiquidRevealText>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _drops = List.filled(3, const Offset(-200, -200));
  Duration _last = Duration.zero;
  double _time = 0;
  Duration _pointerAt = Duration.zero;
  Offset? _lastPointer;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    lumenPointer.addListener(_wake);
  }

  // Drifts for a while after the screen opens or a touch, then sleeps so an
  // idle screen draws nothing.
  void _wake() {
    _awakeUntil = _last + const Duration(seconds: 8);
    if (!_ticker.isActive && !_still) _ticker.start();
  }

  Duration _awakeUntil = const Duration(seconds: 8);
  bool _still = false;

  @override
  void dispose() {
    lumenPointer.removeListener(_wake);
    _ticker.dispose();
    super.dispose();
  }

  void _tick(Duration now) {
    if (now < _last) _awakeUntil = now + const Duration(seconds: 8);
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    if (now > _awakeUntil) {
      _ticker.stop();
      return;
    }
    _time += dt;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final size = box.size;
    Offset target;
    final p = lumenPointer.value;
    if (p != null && p != _lastPointer) {
      _lastPointer = p;
      _pointerAt = now;
    }
    final local = p == null ? null : box.globalToLocal(p);
    final fresh = local != null &&
        (now - _pointerAt).inMilliseconds < 2500 &&
        local.dy > -size.height && local.dy < size.height * 2;
    if (fresh) {
      target = local;
    } else {
      // Idle drift: a slow figure-eight across the word.
      target = Offset(
        size.width * (0.5 + 0.45 * math.sin(_time * 0.55)),
        size.height * (0.5 + 0.35 * math.sin(_time * 1.1)),
      );
    }
    var lead = target;
    for (var i = 0; i < _drops.length; i++) {
      final k = (1 - math.pow(0.0008 + 0.004 * i, dt)).toDouble();
      _drops[i] = Offset.lerp(_drops[i], lead, k.clamp(0.0, 1.0))!;
      lead = _drops[i];
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final still = _still = lumenTierOf(context, ref) == LumenTier.still;
    if (still && _ticker.isActive) _ticker.stop();
    final aura = ref.watch(currentAuraProvider);
    final outline = widget.style.copyWith(
      foreground: Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = LumenColors.ink.withValues(alpha: 0.85),
    );
    final filled = widget.style.copyWith(color: Colors.white);
    if (still) return Text(widget.text, style: widget.style);
    final h = (widget.style.fontSize ?? 28) * 1.1;
    return Semantics(
      label: widget.text,
      excludeSemantics: true,
      child: Stack(
        children: [
          Text(widget.text, style: outline),
          ClipPath(
            clipper: _BlobClipper(List.of(_drops), h),
            child: ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (r) => LinearGradient(
                colors: [aura.vibrant, aura.dominant, Colors.white],
                transform: GradientRotation(_time * 0.6),
              ).createShader(r),
              child: Text(widget.text, style: filled),
            ),
          ),
        ],
      ),
    );
  }
}

class _BlobClipper extends CustomClipper<Path> {
  _BlobClipper(this.drops, this.r);
  final List<Offset> drops;
  final double r;

  @override
  Path getClip(Size size) {
    var path = Path();
    for (var i = 0; i < drops.length; i++) {
      final rad = r * (1.0 - 0.22 * i);
      path = Path.combine(PathOperation.union, path,
          Path()..addOval(Rect.fromCircle(center: drops[i], radius: rad)));
      if (i > 0) {
        // A neck between neighbouring drops makes them read as liquid.
        final a = drops[i - 1], b = drops[i];
        final d = b - a;
        if (d.distance > 1) {
          final n = Offset(-d.dy, d.dx) / d.distance;
          final w = rad * 0.55;
          path = Path.combine(
              PathOperation.union,
              path,
              Path()
                ..moveTo(a.dx + n.dx * w, a.dy + n.dy * w)
                ..quadraticBezierTo((a.dx + b.dx) / 2, (a.dy + b.dy) / 2,
                    b.dx + n.dx * w, b.dy + n.dy * w)
                ..lineTo(b.dx - n.dx * w, b.dy - n.dy * w)
                ..quadraticBezierTo((a.dx + b.dx) / 2, (a.dy + b.dy) / 2,
                    a.dx - n.dx * w, a.dy - n.dy * w)
                ..close());
        }
      }
    }
    return path;
  }

  @override
  bool shouldReclip(_BlobClipper old) => true;
}
