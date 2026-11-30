import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 3D flythrough for list items: as the list scrolls, rows near the top tip
/// back and recede into the distance, and rows entering at the bottom rise
/// toward you, so scrolling feels like flying along the list. Paint-only:
/// layout, scroll positions and hit targets stay exact.
class FlyThrough extends SingleChildRenderObjectWidget {
  const FlyThrough({super.key, super.child, this.enabled = true});
  final bool enabled;

  @override
  RenderFlyThrough createRenderObject(BuildContext context) => RenderFlyThrough(
      Scrollable.maybeOf(context)?.position, enabled);

  @override
  void updateRenderObject(
      BuildContext context, RenderFlyThrough renderObject) {
    renderObject
      ..position = Scrollable.maybeOf(context)?.position
      ..enabled = enabled;
  }
}

class RenderFlyThrough extends RenderProxyBox {
  RenderFlyThrough(this._position, this._enabled);

  ScrollPosition? _position;
  bool _enabled;
  Matrix4? _xf;
  double _opacity = 1;

  set position(ScrollPosition? p) {
    if (p == _position) return;
    if (attached) _position?.removeListener(markNeedsPaint);
    _position = p;
    if (attached) _position?.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  set enabled(bool v) {
    if (v == _enabled) return;
    _enabled = v;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _position?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _position?.removeListener(markNeedsPaint);
    super.detach();
  }

  void _compute() {
    _xf = null;
    _opacity = 1;
    if (!_enabled || !hasSize) return;
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport is! RenderBox) return;
    final vb = viewport as RenderBox;
    if (!vb.hasSize) return;
    final top = localToGlobal(Offset.zero, ancestor: vb).dy;
    final h = vb.size.height;
    if (h <= 0) return;
    final f = (top + size.height / 2) / h; // 0 top .. 1 bottom
    // Recede: the top 30 % of the viewport.
    final back = ((0.3 - f) / 0.3).clamp(0.0, 1.2);
    // Rise: the bottom 18 %.
    final rise = ((f - 0.82) / 0.18).clamp(0.0, 1.0);
    if (back == 0 && rise == 0) return;
    final eb = back * back;
    final m = Matrix4.identity()
      ..translateByDouble(size.width / 2, size.height, 0, 1)
      ..setEntry(3, 2, 0.0015)
      ..rotateX(0.95 * eb - 0.35 * rise)
      ..scaleByDouble(1 - 0.22 * eb + 0.06 * rise, 1 - 0.22 * eb + 0.06 * rise, 1, 1)
      ..translateByDouble(-size.width / 2, -size.height, 0, 1);
    _xf = m;
    _opacity = (1 - 0.75 * math.min(eb, 1.0)) * (1 - 0.5 * rise);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _compute();
    final xf = _xf;
    if (child == null) return;
    if (xf == null) {
      layer = null;
      context.paintChild(child!, offset);
      return;
    }
    final alpha = (_opacity * 255).round().clamp(0, 255);
    layer = context.pushTransform(needsCompositing, offset, xf, (ctx, o) {
      ctx.pushOpacity(o, alpha, (c2, o2) => c2.paintChild(child!, o2));
    }, oldLayer: layer is TransformLayer ? layer as TransformLayer : null);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final xf = _xf;
    if (xf == null) return super.hitTestChildren(result, position: position);
    return result.addWithPaintTransform(
      transform: xf,
      position: position,
      hitTest: (r, p) => super.hitTestChildren(r, position: p),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final xf = _xf;
    if (xf != null) transform.multiply(xf);
  }
}
