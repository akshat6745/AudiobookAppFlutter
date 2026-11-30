import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import 'aura_palette.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// Full-screen ambient light (§3.3). Rendered at 1/4 resolution and scaled
/// up, ≤ 30 fps, and it stops entirely after 4 s without narration, touch or
/// a colour change. Lite = one still frame; Still = a still frame, never
/// animated.
class LumenAuraField extends ConsumerStatefulWidget {
  const LumenAuraField({super.key});

  /// Global touch ripple (fed by the app root's pointer listener).
  static void ripple(Offset globalPosition) =>
      _AuraFieldState._ripple.value = (globalPosition, DateTime.now());

  @override
  ConsumerState<LumenAuraField> createState() => _AuraFieldState();
}

class _AuraFieldState extends ConsumerState<LumenAuraField>
    with SingleTickerProviderStateMixin {
  static final _ripple = ValueNotifier<(Offset, DateTime)?>(null);

  late final Ticker _ticker;
  final _repaint = ValueNotifier<int>(0);
  final _clock = Stopwatch()..start();
  Duration _lastFrame = Duration.zero;
  DateTime _lastActivity = DateTime.now();

  AuraColors _from = AuraColors.fallback;
  AuraColors _to = AuraColors.fallback;
  DateTime _colorStart = DateTime.now();
  double _energy = 0;
  bool _tiltHeld = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    LumenShaders.ensureLoaded().then((_) {
      if (mounted) _wake();
    });
    _ripple.addListener(_wake);
  }

  @override
  void dispose() {
    _ripple.removeListener(_wake);
    _ticker.dispose();
    if (_tiltHeld) LumenTilt.release();
    LumenTilt.value.removeListener(_onTilt);
    super.dispose();
  }

  LumenTier _tier = LumenTier.lite;

  void _wake() {
    _lastActivity = DateTime.now();
    if (_tier == LumenTier.full) {
      if (!_ticker.isActive) _ticker.start();
    } else {
      _repaint.value++;
    }
  }

  // Only a real tilt counts as activity: hand tremor must not keep the
  // field awake.
  Offset _tiltSeen = Offset.zero;
  void _onTilt() {
    final v = LumenTilt.value.value;
    if ((v - _tiltSeen).distance < 0.06) return;
    _tiltSeen = v;
    _wake();
  }

  void _tick(Duration elapsed) {
    if (elapsed - _lastFrame < const Duration(milliseconds: 33)) return;
    _lastFrame = elapsed;
    final playing = ref.read(audioStateProvider).isPlaying;
    _energy += ((playing ? 1.0 : 0.0) - _energy) * 0.05;
    _repaint.value++;
    final idleFor = DateTime.now().difference(_lastActivity);
    final colorDone = DateTime.now().difference(_colorStart) >
        const Duration(milliseconds: 1400);
    final settled = (_energy - (playing ? 1.0 : 0.0)).abs() < 0.02;
    if (settled && colorDone && idleFor > const Duration(seconds: 4)) {
      _ticker.stop();
      _lastFrame = Duration.zero;
    }
  }

  AuraColors _colors() {
    final t = (DateTime.now().difference(_colorStart).inMilliseconds / 1200)
        .clamp(0.0, 1.0);
    return AuraColors.lerp(_from, _to, Curves.easeInOut.transform(t));
  }

  @override
  Widget build(BuildContext context) {
    final aura = ref.watch(currentAuraProvider);
    final tier = _tier = lumenTierOf(context, ref);
    if (aura != _to) {
      _from = _colors();
      _to = aura;
      _colorStart = DateTime.now();
      WidgetsBinding.instance.addPostFrameCallback((_) => _wake());
    }
    ref.listen(audioStateProvider.select((s) => s.isPlaying), (_, playing) {
      if (playing) _wake();
    });

    final wantTilt = tier == LumenTier.full &&
        ref.watch(lumenSettingsProvider.select((s) => s.tilt));
    if (wantTilt != _tiltHeld) {
      _tiltHeld = wantTilt;
      if (wantTilt) {
        LumenTilt.acquire();
        LumenTilt.value.addListener(_onTilt);
      } else {
        LumenTilt.release();
        LumenTilt.value.removeListener(_onTilt);
      }
    }
    if (tier != LumenTier.full && _ticker.isActive) _ticker.stop();

    return IgnorePointer(
      child: RepaintBoundary(
        child: LayoutBuilder(builder: (context, box) {
          const scale = 4.0;
          final small = Size(box.maxWidth / scale, box.maxHeight / scale);
          return ClipRect(
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topLeft,
              filterQuality: FilterQuality.medium,
              child: SizedBox.fromSize(
                size: small,
                child: CustomPaint(
                  painter: _AuraPainter(
                    repaint: _repaint,
                    colors: _colors,
                    time: () => tier == LumenTier.full
                        ? _clock.elapsedMilliseconds / 1000
                        : 12.0,
                    energy: () => _energy,
                    tilt: () =>
                        wantTilt ? LumenTilt.value.value : Offset.zero,
                    ripple: () {
                      final r = _ripple.value;
                      if (r == null || tier != LumenTier.full) return null;
                      final age = DateTime.now().difference(r.$2).inMilliseconds / 1000;
                      return (
                        Offset(r.$1.dx / box.maxWidth, r.$1.dy / box.maxHeight),
                        age
                      );
                    },
                  ),
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _AuraPainter extends CustomPainter {
  _AuraPainter({
    required Listenable repaint,
    required this.colors,
    required this.time,
    required this.energy,
    required this.tilt,
    required this.ripple,
  }) : super(repaint: repaint);

  final AuraColors Function() colors;
  final double Function() time;
  final double Function() energy;
  final Offset Function() tilt;
  final (Offset, double)? Function() ripple;

  ui.FragmentShader? _shader;

  @override
  void paint(Canvas canvas, Size size) {
    final c = colors();
    final dim = c.safeIntensity;
    final program = LumenShaders.aura;
    if (program == null) {
      _paintFallback(canvas, size, c, dim);
      return;
    }
    final s = _shader ??= program.fragmentShader();
    final t = tilt();
    final r = ripple();
    var i = 0;
    void f(double v) => s.setFloat(i++, v);
    void col(Color k) {
      f(k.r * dim);
      f(k.g * dim);
      f(k.b * dim);
    }

    f(size.width);
    f(size.height);
    f(time());
    f(energy());
    f(t.dx);
    f(t.dy);
    f(r?.$1.dx ?? 0);
    f(r?.$1.dy ?? 0);
    f(r?.$2 ?? 9);
    col(c.dominant);
    col(c.vibrant);
    col(c.muted);
    canvas.drawRect(Offset.zero & size, Paint()..shader = s);
  }

  void _paintFallback(Canvas canvas, Size size, AuraColors c, double dim) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = LumenColors.base);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.4, 0.9),
          radius: 1.1,
          colors: [
            c.dominant.withValues(alpha: 0.30 * dim),
            c.muted.withValues(alpha: 0.18 * dim),
            Colors.transparent,
          ],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.8, 0.4),
          radius: 0.8,
          colors: [c.vibrant.withValues(alpha: 0.14 * dim), Colors.transparent],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_AuraPainter old) => true;
}
