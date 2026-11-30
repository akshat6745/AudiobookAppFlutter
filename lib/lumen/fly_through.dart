import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// 3D flythrough for list items: as the list scrolls, rows near the top tip
/// back and recede into the distance, and rows entering at the bottom rise
/// toward you, so scrolling feels like flying along the list. Paint-only:
/// layout, scroll positions and hit targets stay exact.
class FlyThrough extends SingleChildRenderObjectWidget {
  // The child gets its own layer, so a scroll frame only moves a transform
  // layer; the row itself is never re-recorded.
  FlyThrough({super.key, Widget? child, this.enabled = true})
      : super(child: RepaintBoundary(child: child));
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

  set position(ScrollPosition? p) {
    if (p == _position) return;
    if (attached) _position?.removeListener(_onScroll);
    _position = p;
    if (attached) _position?.addListener(_onScroll);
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
    _position?.addListener(_onScroll);
  }

  // Only rows in (or just leaving) the 3D zones repaint on scroll; rows in
  // the flat middle cost nothing.
  bool _inZone = false;
  void _onScroll() {
    final f = _fraction();
    final inZone = f != null && (f < 0.32 || f > 0.8);
    if (inZone || _inZone) markNeedsPaint();
    _inZone = inZone;
  }

  double? _fraction() {
    if (!hasSize || !attached) return null;
    final viewport = RenderAbstractViewport.maybeOf(this);
    if (viewport is! RenderBox) return null;
    final vb = viewport as RenderBox;
    if (!vb.hasSize || vb.size.height <= 0) return null;
    final top = localToGlobal(Offset.zero, ancestor: vb).dy;
    return (top + size.height / 2) / vb.size.height;
  }

  @override
  void detach() {
    _position?.removeListener(_onScroll);
    super.detach();
  }

  void _compute() {
    _xf = null;
    if (!_enabled) return;
    final f = _fraction(); // 0 top .. 1 bottom
    if (f == null) return;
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
    layer = context.pushTransform(
        needsCompositing, offset, xf, (ctx, o) => ctx.paintChild(child!, o),
        oldLayer: layer is TransformLayer ? layer as TransformLayer : null);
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
