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
  final _frame = ValueNotifier(0);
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
    _frame.dispose();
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
    _frame.value++;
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
            clipper: _BlobClipper(_drops, h, _frame),
            child: ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (r) => LinearGradient(
                colors: [aura.vibrant, aura.dominant, Colors.white],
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
  _BlobClipper(this.drops, this.r, Listenable frame) : super(reclip: frame);
  final List<Offset> drops;
  final double r;

  // Overlapping circles with one winding direction fill as a single gooey
  // shape: no path boolean operations needed.
  @override
  Path getClip(Size size) {
    final path = Path();
    for (var i = 0; i < drops.length; i++) {
      path.addOval(Rect.fromCircle(center: drops[i], radius: r * (1.0 - 0.22 * i)));
      if (i > 0) {
        final mid = Offset.lerp(drops[i - 1], drops[i], 0.5)!;
        path.addOval(Rect.fromCircle(center: mid, radius: r * (0.8 - 0.2 * i)));
      }
    }
    return path;
  }

  @override
  bool shouldReclip(_BlobClipper old) => false;
}
