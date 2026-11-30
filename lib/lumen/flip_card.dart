import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// 3D card flip: [front] turns over in space to reveal [back]. Flipping is
/// driven by the parent through [flipped]; it springs with a small
/// overshoot so it feels like a physical card.
class FlipCard extends ConsumerStatefulWidget {
  const FlipCard(
      {super.key, required this.front, required this.back, required this.flipped});
  final Widget front;
  final Widget back;
  final bool flipped;

  @override
  ConsumerState<FlipCard> createState() => _FlipCardState();
}

class _FlipCardState extends ConsumerState<FlipCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, value: widget.flipped ? 1 : 0);
  }

  @override
  void didUpdateWidget(FlipCard old) {
    super.didUpdateWidget(old);
    if (old.flipped != widget.flipped) {
      final reduced = lumenTierOf(context, ref) == LumenTier.still;
      LumenMotion.run(_c, widget.flipped ? 1 : 0, LumenSpring.glide,
          reduced: reduced);
      if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.detent();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, _) {
        final v = _c.value;
        final showBack = v > 0.5;
        final angle = v * math.pi;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0014)
            ..rotateY(angle),
          child: showBack
              ? Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.rotationY(math.pi),
                  child: widget.back,
                )
              : widget.front,
        );
      },
    );
  }
}
