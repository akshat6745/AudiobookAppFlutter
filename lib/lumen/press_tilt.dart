import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lumen_settings.dart';

/// Click momentum: the surface tips toward your finger like a physical
/// plate, then springs back past level and settles (underdamped), so every
/// tap has weight. Purely visual; gestures pass straight through.
class PressTilt extends ConsumerStatefulWidget {
  const PressTilt({super.key, required this.child, this.maxAngle = 0.22});
  final Widget child;
  final double maxAngle;

  @override
  ConsumerState<PressTilt> createState() => _PressTiltState();
}

class _PressTiltState extends ConsumerState<PressTilt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  Offset _dir = Offset.zero; // -1..1 from the centre

  static const _release =
      SpringDescription(mass: 1, stiffness: 380, damping: 11);
  static const _press = SpringDescription(mass: 1, stiffness: 900, damping: 50);

  @override
  void initState() {
    super.initState();
    _c = AnimationController.unbounded(vsync: this);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final s = box.size;
    _dir = Offset(
      (e.localPosition.dx / s.width * 2 - 1).clamp(-1.0, 1.0),
      (e.localPosition.dy / s.height * 2 - 1).clamp(-1.0, 1.0),
    );
    _c.animateWith(SpringSimulation(_press, _c.value, 1, _c.velocity));
  }

  void _up([PointerEvent? _]) {
    _c.animateWith(SpringSimulation(_release, _c.value, 0, _c.velocity));
  }

  @override
  Widget build(BuildContext context) {
    if (lumenTierOf(context, ref) == LumenTier.still) return widget.child;
    return Listener(
      onPointerDown: _down,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (_, child) {
          // Always wrap in the Transform (identity at rest): swapping the
          // tree shape on press remounts the child mid-gesture, which drops
          // its tap — the "needs two taps" bug.
          final v = _c.value.abs() < 0.001 ? 0.0 : _c.value;
          final a = widget.maxAngle * v;
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.0018)
              ..rotateX(_dir.dy * a)
              ..rotateY(-_dir.dx * a)
              ..scaleByDouble(1 - 0.05 * v, 1 - 0.05 * v, 1.0, 1.0),
            child: child,
          );
        },
      ),
    );
  }
}
