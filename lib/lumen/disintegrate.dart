import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lumen_settings.dart';

/// Particle disintegration: the wrapped widget is snapshotted and blown
/// away as glowing dust, swept from left to right. Callers dissolve by id
/// before removing the item, e.g.
/// `await Disintegrate.dissolve(['book:$slug']);` then delete it.
class Disintegrate extends ConsumerStatefulWidget {
  const Disintegrate({super.key, required this.id, required this.child});
  final String id;
  final Widget child;

  static final _live = <String, _DisintegrateState>{};

  /// Dissolves every mounted widget with one of [ids]. Unknown ids are
  /// ignored, so this is safe to call when Lumen is off.
  static Future<void> dissolve(Iterable<String> ids) async {
    await Future.wait(
        ids.map((id) => _live[id]?._run() ?? Future<void>.value()));
  }

  /// Brings back items whose removal failed.
  static void restore(Iterable<String> ids) {
    for (final id in ids) {
      _live[id]?._reset();
    }
  }

  @override
  ConsumerState<Disintegrate> createState() => _DisintegrateState();
}

class _DisintegrateState extends ConsumerState<Disintegrate>
    with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final AnimationController _c;
  ui.Image? _img;
  double _ratio = 1;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1100));
    Disintegrate._live[widget.id] = this;
  }

  @override
  void didUpdateWidget(Disintegrate old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      if (Disintegrate._live[old.id] == this) Disintegrate._live.remove(old.id);
      Disintegrate._live[widget.id] = this;
    }
  }

  @override
  void dispose() {
    if (Disintegrate._live[widget.id] == this) {
      Disintegrate._live.remove(widget.id);
    }
    _c.dispose();
    _img?.dispose();
    super.dispose();
  }

  void _reset() {
    if (!mounted) return;
    _c.reset();
    _img?.dispose();
    setState(() {
      _img = null;
      _gone = false;
    });
  }

  Future<void> _run() async {
    if (!mounted || _gone) return;
    final still = lumenTierOf(context, ref) == LumenTier.still;
    final box = _boundary.currentContext?.findRenderObject();
    if (still || box is! RenderRepaintBoundary || !box.hasSize) {
      setState(() => _gone = true);
      return;
    }
    // Half resolution is plenty for dust and keeps the snapshot cheap.
    _ratio = MediaQuery.devicePixelRatioOf(context) * 0.5;
    final img = await box.toImage(pixelRatio: _ratio);
    if (!mounted) {
      img.dispose();
      return;
    }
    setState(() => _img = img);
    await _c.forward(from: 0);
    if (mounted) setState(() => _gone = true);
  }

  @override
  Widget build(BuildContext context) {
    final img = _img;
    final live = Visibility(
      visible: img == null && !_gone,
      maintainSize: true,
      maintainAnimation: true,
      maintainState: true,
      child: RepaintBoundary(key: _boundary, child: widget.child),
    );
    if (img == null || _gone) return live;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        live,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: _c,
              builder: (_, _) => CustomPaint(
                painter: _DustPainter(image: img, ratio: _ratio, t: _c.value),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DustPainter extends CustomPainter {
  _DustPainter({required this.image, required this.ratio, required this.t}) {
    _build();
  }
  final ui.Image image;
  final double ratio;
  final double t;

  static final _cache = Expando<_Cells>();

  late _Cells _cells;

  void _build() {
    _cells = _cache[image] ??= _Cells(image);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cells = _cells;
    final n = cells.count;
    final xf = Float32List(n * 4);
    final colors = Int32List(n);
    final inv = 1 / ratio;
    var k = 0;
    for (var i = 0; i < n; i++) {
      final sx = cells.rects[i * 4], sy = cells.rects[i * 4 + 1];
      final delay = (sx / image.width) * 0.5 + cells.r1[i] * 0.15;
      final p = ((t - delay) / 0.45).clamp(0.0, 1.0);
      if (p >= 1) continue;
      final e = p * p;
      final dx = e * (60 + cells.r2[i] * 120) +
          math.sin(p * 6 + cells.r1[i] * 9) * 6 * p;
      final dy = -e * (30 + cells.r3[i] * 90) + p * 8;
      final rot = p * (cells.r2[i] - 0.5) * 2;
      final scale = inv * (1 - 0.5 * p);
      final cos = math.cos(rot) * scale, sin = math.sin(rot) * scale;
      xf[k * 4] = cos;
      xf[k * 4 + 1] = sin;
      xf[k * 4 + 2] = sx * inv + dx;
      xf[k * 4 + 3] = sy * inv + dy;
      final alpha = ((1 - p) * 255).round();
      colors[k] = (alpha << 24) | 0xFFFFFF;
      cells.outRects.setRange(k * 4, k * 4 + 4, cells.rects, i * 4);
      k++;
    }
    if (k == 0) return;
    canvas.drawRawAtlas(
      image,
      Float32List.sublistView(xf, 0, k * 4),
      Float32List.sublistView(cells.outRects, 0, k * 4),
      Int32List.sublistView(colors, 0, k),
      BlendMode.modulate,
      null,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_DustPainter old) => old.t != t || old.image != image;
}

class _Cells {
  _Cells(ui.Image img) {
    final w = img.width, h = img.height;
    final cell = math.max(2.0, math.sqrt(w * h / 3200)).floorToDouble();
    final cols = (w / cell).ceil(), rows = (h / cell).ceil();
    count = cols * rows;
    rects = Float32List(count * 4);
    outRects = Float32List(count * 4);
    r1 = Float32List(count);
    r2 = Float32List(count);
    r3 = Float32List(count);
    final rnd = math.Random(w * 31 + h);
    var i = 0;
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        rects[i * 4] = x * cell;
        rects[i * 4 + 1] = y * cell;
        rects[i * 4 + 2] = math.min((x + 1) * cell, w.toDouble());
        rects[i * 4 + 3] = math.min((y + 1) * cell, h.toDouble());
        r1[i] = rnd.nextDouble();
        r2[i] = rnd.nextDouble();
        r3[i] = rnd.nextDouble();
        i++;
      }
    }
  }
  late final int count;
  late final Float32List rects, outRects, r1, r2, r3;
}
