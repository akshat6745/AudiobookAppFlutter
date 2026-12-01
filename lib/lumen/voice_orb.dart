import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/sleep_timer_provider.dart';
import 'aura_palette.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';

/// The orb's look, driven by the [PlaybackPulse]. Paints a still frame when
/// paused (no ticking).
class OrbVisual extends ConsumerStatefulWidget {
  const OrbVisual({super.key, required this.size, this.preview});

  final double size;

  /// Lab only: drive the orb from (playing, level) instead of playback.
  final ValueNotifier<(bool, double)>? preview;

  @override
  ConsumerState<OrbVisual> createState() => _OrbVisualState();
}

class _OrbVisualState extends ConsumerState<OrbVisual> {
  final _clock = Stopwatch()..start();
  double _active = 0;

  @override
  void initState() {
    super.initState();
    LumenShaders.ensureLoaded().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final pulse = ref.watch(playbackPulseProvider);
    final aura = ref.watch(currentAuraProvider);
    final tier = lumenTierOf(context, ref);
    final Listenable source = widget.preview ?? pulse;
    if (ref.watch(lumenSettingsProvider.select((s) => s.particleOrb))) {
      final still = tier == LumenTier.still;
      return RepaintBoundary(
        child: SizedBox.square(
          dimension: widget.size,
          child: CustomPaint(
            painter: _ParticleOrbPainter(
              repaint: source,
              aura: aura,
              count: widget.size >= 80 ? 320 : 120,
              frame: () {
                final p = widget.preview?.value;
                final playing = p?.$1 ?? pulse.playing;
                _active += ((playing ? 1.0 : 0.0) - _active) * 0.15;
                return (
                  // Still: no spin or ripple, only the glow follows the voice.
                  time: still ? 0.0 : _clock.elapsedMilliseconds / 1000,
                  level: (p?.$2 ?? pulse.level) * (still ? 0.4 : 1.0),
                  active: _active,
                  loading: p == null && pulse.loading ? 1.0 : 0.0,
                );
              },
            ),
          ),
        ),
      );
    }
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(
          painter: _OrbPainter(
            repaint: source,
            frame: () {
              final p = widget.preview?.value;
              final playing = p?.$1 ?? pulse.playing;
              final level = p?.$2 ?? pulse.level;
              _active += ((playing ? 1.0 : 0.0) - _active) * 0.15;
              return (
                time: tier == LumenTier.full ? _clock.elapsedMilliseconds / 1000 : 3.0,
                level: tier == LumenTier.full ? level : level * 0.5,
                active: _active,
                loading: p == null && pulse.loading ? 1.0 : 0.0,
              );
            },
            aura: aura,
            noise: tier == LumenTier.full,
          ),
        ),
      ),
    );
  }
}

typedef _OrbFrame = ({double time, double level, double active, double loading});

class _OrbPainter extends CustomPainter {
  _OrbPainter({
    required Listenable repaint,
    required this.frame,
    required this.aura,
    required this.noise,
  }) : super(repaint: repaint);

  final _OrbFrame Function() frame;
  final AuraColors aura;
  final bool noise;
  ui.FragmentShader? _shared;

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame();
    final program = LumenShaders.orb;
    if (program == null || !noise) {
      _fallback(canvas, size, f);
      return;
    }
    final s = _shared ??= program.fragmentShader();
    var i = 0;
    void v(double x) => s.setFloat(i++, x);
    v(size.width);
    v(size.height);
    v(f.time);
    v(f.level);
    v(f.active);
    v(f.loading);
    for (final c in [aura.vibrant, aura.dominant]) {
      v(c.r);
      v(c.g);
      v(c.b);
    }
    canvas.drawRect(Offset.zero & size, Paint()..shader = s);
  }

  /// No shader (or Lite): layered radial light; still breathes with level.
  void _fallback(Canvas canvas, Size size, _OrbFrame f) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * (0.36 + 0.03 * f.level * f.active);
    final glow = 0.25 + 0.5 * f.level * f.active;
    canvas.drawCircle(
      c,
      r * 1.45,
      Paint()
        ..shader = RadialGradient(colors: [
          aura.dominant.withValues(alpha: glow * 0.5),
          Colors.transparent,
        ]).createShader(Rect.fromCircle(center: c, radius: r * 1.45)),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.35),
          colors: [
            Color.lerp(Colors.white, aura.vibrant, 0.4)!
                .withValues(alpha: 0.55 + 0.4 * f.active),
            aura.dominant.withValues(alpha: 0.6 + 0.3 * f.active),
            aura.muted.withValues(alpha: 0.9),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(
      c,
      r - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.35),
    );
  }

  @override
  bool shouldRepaint(_OrbPainter old) =>
      old.aura != aura || old.noise != noise;
}

/// The interactive player orb (§3.1).
/// Tap: play/pause. Drag around the rim: scrub the chapter (haptic tick per
/// paragraph). Pinch: speed 0.75–3× with a detent at 1×. Long-press: cycle
/// the sleep timer. Swipe across the centre: previous / next paragraph.
/// Every gesture has a semantics action (TalkBack) and a visible button in
/// the full player.
class VoiceOrb extends ConsumerStatefulWidget {
  const VoiceOrb({super.key, required this.size, this.onSwipeDown});
  final double size;

  /// A clear downward swipe on the centre (e.g. close the player).
  final VoidCallback? onSwipeDown;

  @override
  ConsumerState<VoiceOrb> createState() => _VoiceOrbState();
}

enum _Drag { none, scrub, swipe, pinch }

class _VoiceOrbState extends ConsumerState<VoiceOrb> {
  _Drag _mode = _Drag.none;
  int? _scrubIndex;
  double? _pinchSpeed;
  double _startSpeed = 1;
  Offset _swipe = Offset.zero;
  String? _flash;

  bool get _haptics => ref.read(lumenSettingsProvider).haptics;

  void _toast(String s) {
    setState(() => _flash = s);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted && _flash == s) setState(() => _flash = null);
    });
  }

  int? _indexAt(Offset local) {
    final content = ref.read(audioStateProvider).content;
    if (content.length < 2) return null;
    final c = Offset(widget.size / 2, widget.size / 2);
    final v = local - c;
    // 0 at 12 o'clock, clockwise.
    var a = math.atan2(v.dx, -v.dy);
    if (a < 0) a += 2 * math.pi;
    final frac = a / (2 * math.pi);
    return (frac * (content.length - 1)).round().clamp(0, content.length - 1);
  }

  void _onStart(ScaleStartDetails d) {
    if (d.pointerCount >= 2) {
      _mode = _Drag.pinch;
      _startSpeed = ref.read(audioStateProvider).playbackSpeed;
      _pinchSpeed = _startSpeed;
      return;
    }
    final r = (d.localFocalPoint - Offset(widget.size / 2, widget.size / 2))
            .distance /
        (widget.size / 2);
    if (r > 0.62) {
      _mode = _Drag.scrub;
      _scrubIndex = _indexAt(d.localFocalPoint);
      setState(() {});
    } else {
      _mode = _Drag.swipe;
      _swipe = Offset.zero;
    }
  }

  void _onUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount >= 2 && _mode != _Drag.pinch) {
      _mode = _Drag.pinch;
      _startSpeed = ref.read(audioStateProvider).playbackSpeed;
    }
    switch (_mode) {
      case _Drag.pinch:
        var s = (_startSpeed * d.scale).clamp(0.75, 3.0);
        if ((s - 1).abs() < 0.06) s = 1.0; // detent
        s = (s * 20).round() / 20;
        if (s != _pinchSpeed) {
          if (_haptics) (s == 1.0 ? LumenHaptics.detent : LumenHaptics.tick)();
          setState(() => _pinchSpeed = s);
        }
      case _Drag.scrub:
        final i = _indexAt(d.localFocalPoint);
        if (i != _scrubIndex) {
          if (_haptics) LumenHaptics.tick();
          setState(() => _scrubIndex = i);
        }
      case _Drag.swipe:
        _swipe += d.focalPointDelta;
      case _Drag.none:
        break;
    }
  }

  void _onEnd(ScaleEndDetails d) {
    final coord = ref.read(playbackCoordinatorProvider);
    switch (_mode) {
      case _Drag.pinch:
        final s = _pinchSpeed;
        if (s != null) coord.setSpeed(s);
        _pinchSpeed = null;
      case _Drag.scrub:
        final i = _scrubIndex;
        if (i != null && i != ref.read(audioStateProvider).currentIndex) {
          if (_haptics) LumenHaptics.land();
          coord.playParagraph(i);
        }
        _scrubIndex = null;
      case _Drag.swipe:
        final vx = d.velocity.pixelsPerSecond.dx;
        final vy = d.velocity.pixelsPerSecond.dy;
        final sideways = _swipe.dx.abs() > 1.5 * _swipe.dy.abs();
        final down = _swipe.dy > 50 && _swipe.dy > 1.5 * _swipe.dx.abs();
        if (down || (!sideways && vy > 900)) {
          widget.onSwipeDown?.call();
        } else if (sideways && (_swipe.dx.abs() > 40 || vx.abs() > 600)) {
          final next = (_swipe.dx + vx * 0.05) < 0;
          if (_haptics) LumenHaptics.tick();
          next ? coord.playNext() : coord.playPrevious();
          _toast(next ? 'Next paragraph' : 'Previous paragraph');
        }
      case _Drag.none:
        break;
    }
    _mode = _Drag.none;
    setState(() {});
  }

  void _cycleSleep() {
    if (_haptics) LumenHaptics.detent();
    _toast(cycleSleepTimer(ref));
  }

  void _setSpeed(double delta) {
    final s = (ref.read(audioStateProvider).playbackSpeed + delta).clamp(0.75, 3.0);
    ref.read(playbackCoordinatorProvider).setSpeed(s);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioStateProvider);
    final sleepOn = ref.watch(sleepTimerProvider.select((t) => t.isActive));
    final coord = ref.read(playbackCoordinatorProvider);
    final total = state.content.length;
    final idx = _scrubIndex ?? state.currentIndex ?? 0;
    final progress = total > 1 ? idx / (total - 1) : 0.0;
    final aura = ref.watch(currentAuraProvider);
    final label = _pinchSpeed != null
        ? '${_pinchSpeed!.toStringAsFixed(2)}×'
        : _scrubIndex != null
            ? (_scrubIndex == 0 ? 'Title' : '¶ $_scrubIndex')
            : _flash;

    return Semantics(
      label: 'Voice orb',
      value: ref.watch(steadyNarratingProvider) ? 'Playing' : 'Paused',
      button: true,
      onTap: () => lumenToggle(ref),
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Next paragraph'): coord.playNext,
        const CustomSemanticsAction(label: 'Previous paragraph'):
            coord.playPrevious,
        const CustomSemanticsAction(label: 'Faster'): () => _setSpeed(0.25),
        const CustomSemanticsAction(label: 'Slower'): () => _setSpeed(-0.25),
        const CustomSemanticsAction(label: 'Sleep timer'): _cycleSleep,
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_haptics) LumenHaptics.land();
          lumenToggle(ref);
        },
        onLongPress: _cycleSleep,
        onScaleStart: _onStart,
        onScaleUpdate: _onUpdate,
        onScaleEnd: _onEnd,
        child: SizedBox.square(
          dimension: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Light trail: where you are in the chapter.
              CustomPaint(
                size: Size.square(widget.size),
                painter: _TrailPainter(
                  progress: progress,
                  color: aura.dominant,
                  scrubbing: _scrubIndex != null,
                  sleep: sleepOn,
                ),
              ),
              OrbVisual(size: widget.size * 0.84),
              if (label != null)
                IgnorePointer(
                  child: Text(label,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w300,
                        color: Colors.white,
                        shadows: [Shadow(blurRadius: 12, color: Colors.black)],
                      )),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrailPainter extends CustomPainter {
  _TrailPainter({
    required this.progress,
    required this.color,
    required this.scrubbing,
    required this.sleep,
  });
  final double progress;
  final Color color;
  final bool scrubbing;
  final bool sleep;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 3;
    final rect = Rect.fromCircle(center: c, radius: r);
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = Colors.white.withValues(alpha: 0.08));
    final sweep = 2 * math.pi * progress;
    // Glow = a wide faint stroke under a crisp one (a blur filter here
    // would be re-run on every frame the player draws).
    final w = scrubbing ? 4.0 : 2.0;
    for (final (width, alpha) in [(w + 6, 0.12), (w + 3, 0.22), (w, 0.9)]) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = width
          ..color = color.withValues(alpha: alpha),
      );
    }
    final head = c + Offset(math.sin(sweep), -math.cos(sweep)) * r;
    canvas.drawCircle(head, scrubbing ? 6 : 3.5, Paint()..color = Colors.white);
    if (sleep) {
      canvas.drawCircle(
          c,
          r + 0.5 - 7,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = LumenColors.auraViolet.withValues(alpha: 0.9));
    }
  }

  @override
  bool shouldRepaint(_TrailPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.scrubbing != scrubbing ||
      old.sleep != sleep;
}

const _sleepCycle = <Duration?>[
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(minutes: 45),
  Duration(minutes: 60),
  null, // end of chapter
];

/// Off → 15 → 30 → 45 → 60 min → end of chapter → off. Returns a label.
String cycleSleepTimer(WidgetRef ref) {
  final timer = ref.read(sleepTimerProvider.notifier);
  final st = ref.read(sleepTimerProvider);
  var at = -1;
  if (st.mode == SleepTimerMode.endOfChapter) {
    at = _sleepCycle.length - 1;
  } else if (st.mode == SleepTimerMode.duration) {
    final left = st.remaining()?.inMinutes ?? 0;
    at = _sleepCycle.indexWhere((d) => d != null && d.inMinutes >= left);
  }
  final next = at + 1;
  if (next >= _sleepCycle.length) {
    timer.cancel();
    return 'Sleep timer off';
  }
  final d = _sleepCycle[next];
  if (d == null) {
    timer.setEndOfChapter();
    return 'Sleep at end of chapter';
  }
  timer.setDuration(d);
  return 'Sleep in ${d.inMinutes} min';
}

/// Short label for the sleep chip.
String sleepLabel(SleepTimerState st) => switch (st.mode) {
      SleepTimerMode.off => 'Sleep',
      SleepTimerMode.endOfChapter => 'End of chapter',
      SleepTimerMode.duration => formatCountdown(st.remaining() ?? Duration.zero),
    };

/// Particle Voice Orb: a living cloud of light. Points fill the sphere's
/// volume (denser near the surface) with mixed sizes, drift on a slow flow
/// field so the edge never reads as a grid, and the voice pushes them
/// outward with a ripple. Sparks lift off the surface, curl and fade.
/// About a dozen batched point/line draws per frame; repaints only while the pulse
/// ticks (narration playing), otherwise it holds still and costs nothing.
class _ParticleOrbPainter extends CustomPainter {
  _ParticleOrbPainter({
    required Listenable repaint,
    required this.frame,
    required this.aura,
    required this.count,
  }) : super(repaint: repaint);

  final _OrbFrame Function() frame;
  final AuraColors aura;
  final int count;

  // Per particle: dir x, y, z, phase, radius factor, size class (0 or 1).
  static const _stride = 6;
  static final _clouds = <int, Float32List>{};
  static final _bufs = <int, List<Float32List>>{};
  static const _sparks = 18;

  static Float32List _cloud(int n) => _clouds.putIfAbsent(n, () {
        final out = Float32List(n * _stride);
        final rnd = math.Random(11);
        for (var i = 0; i < n; i++) {
          // Uniform random direction (no lattice).
          final u = rnd.nextDouble() * 2 - 1;
          final a = rnd.nextDouble() * 2 * math.pi;
          final r = math.sqrt(1 - u * u);
          out[i * _stride] = math.cos(a) * r;
          out[i * _stride + 1] = u;
          out[i * _stride + 2] = math.sin(a) * r;
          out[i * _stride + 3] = rnd.nextDouble();
          // Mostly near the shell, some deep inside for volume.
          out[i * _stride + 4] = 1 - 0.45 * math.pow(rnd.nextDouble(), 2.2);
          out[i * _stride + 5] = rnd.nextDouble() < 0.18 ? 1 : 0;
        }
        return out;
      });

  @override
  void paint(Canvas canvas, Size size) {
    final f = frame();
    final pts = _cloud(count);
    final c = size.center(Offset.zero);
    final base = size.shortestSide * 0.36;
    final t = f.time;
    final level = f.level.clamp(0.0, 1.0);
    final active = f.active;
    final spin = t * (0.1 + 0.14 * active + 0.9 * f.loading);
    final cy = math.cos(spin), sy = math.sin(spin);
    const tilt = 0.38;
    final ct = math.cos(tilt), st = math.sin(tilt);
    final flow = 0.08 + 0.06 * active;

    // Buffers: 0..2 small dots by depth, 3..5 large dots by depth.
    final buf = _bufs.putIfAbsent(
        count, () => List.generate(6, (_) => Float32List(count * 2)));
    final n = List.filled(6, 0);
    for (var i = 0; i < count; i++) {
      final o = i * _stride;
      var x = pts[o], y = pts[o + 1], z = pts[o + 2];
      final ph = pts[o + 3];
      // Slow flow field: neighbours drift together, like smoke.
      x += flow * math.sin(y * 2.3 + t * 0.7 + ph * 2);
      y += flow * math.sin(z * 2.1 + t * 0.55 + ph * 3);
      z += flow * math.sin(x * 2.7 + t * 0.8);
      final x1 = x * cy + z * sy;
      final z1 = -x * sy + z * cy;
      final y2 = y * ct - z1 * st;
      final z2 = y * st + z1 * ct;
      final ripple = math.sin(t * 4.2 + ph * 6.283 + y2 * 3);
      final r = base *
          pts[o + 4] *
          (0.9 + 0.03 * math.sin(t * 1.1 + ph * 9) +
              active * (0.04 + 0.24 * level * (0.6 + 0.4 * ripple)) +
              f.loading * 0.08 * ripple);
      final depth = z2 > 0.3 ? 2 : (z2 > -0.35 ? 1 : 0);
      final b = depth + 3 * pts[o + 5].toInt();
      buf[b][n[b]++] = c.dx + x1 * r;
      buf[b][n[b]++] = c.dy + y2 * r;
    }

    // Core glow: the voice's heat.
    final glowR = base * (0.9 + 0.15 * level * active);
    canvas.drawCircle(
        c,
        glowR,
        Paint()
          ..shader = RadialGradient(colors: [
            aura.dominant.withValues(alpha: 0.12 + 0.35 * active * level),
            aura.dominant.withValues(alpha: 0.0),
          ]).createShader(Rect.fromCircle(center: c, radius: glowR)));

    final dot = size.shortestSide / 120;
    final glow = 0.55 + 0.45 * active;
    final cols = [
      aura.vibrant.withValues(alpha: 0.3 * glow),
      Color.lerp(aura.dominant, Colors.white, 0.25)!.withValues(alpha: 0.65 * glow),
      Color.lerp(aura.dominant, Colors.white, 0.65)!.withValues(alpha: 0.95 * glow),
    ];
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..blendMode = BlendMode.plus;
    for (var b = 0; b < 6; b++) {
      if (n[b] == 0) continue;
      final depth = b % 3;
      final big = b >= 3;
      canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.sublistView(buf[b], 0, n[b]),
          paint
            ..color = cols[depth]
            ..strokeWidth = dot * (0.9 + 0.6 * depth) * (big ? 1.9 : 1.0));
    }

    // Sparks (big orb only): lift off the surface, curl sideways and fade
    // in and out over their life. Farther-flung when the voice is loud.
    if (size.shortestSide < 80) return;
    final lines = List.generate(3, (_) => Float32List(_sparks * 4));
    final heads = List.generate(3, (_) => Float32List(_sparks * 2));
    final ln = [0, 0, 0], hn = [0, 0, 0];
    final reach = 0.22 + 0.34 * active * (0.4 + level);
    for (var i = 0; i < _sparks; i++) {
      final seed = (i * 0.6180339887) % 1.0;
      final life = 2.2 + 1.6 * ((i * 0.37) % 1.0);
      final age = (t / life + seed) % 1.0;
      Offset pos(double a) {
        final ang = seed * 2 * math.pi + spin * 0.6 + a * (0.9 + seed);
        final rr = base * (0.95 + a * reach);
        return c + Offset(math.cos(ang) * rr, math.sin(ang) * rr * 0.92);
      }

      final b = (math.sin(math.pi * age) * 3).floor().clamp(0, 2);
      final head = pos(age);
      final tail = pos(math.max(0.0, age - 0.06));
      lines[b]
        ..[ln[b]++] = tail.dx
        ..[ln[b]++] = tail.dy
        ..[ln[b]++] = head.dx
        ..[ln[b]++] = head.dy;
      heads[b]
        ..[hn[b]++] = head.dx
        ..[hn[b]++] = head.dy;
    }
    final fade = 0.25 + 0.75 * active;
    const alphas = [0.2, 0.55, 1.0];
    final trail = Color.lerp(aura.vibrant, Colors.white, 0.4)!;
    for (var b = 0; b < 3; b++) {
      if (hn[b] == 0) continue;
      canvas.drawRawPoints(
          ui.PointMode.lines,
          Float32List.sublistView(lines[b], 0, ln[b]),
          paint
            ..color = trail.withValues(alpha: 0.4 * fade * alphas[b])
            ..strokeWidth = dot * 0.9);
      canvas.drawRawPoints(
          ui.PointMode.points,
          Float32List.sublistView(heads[b], 0, hn[b]),
          paint
            ..color = Colors.white.withValues(alpha: 0.85 * fade * alphas[b])
            ..strokeWidth = dot * 1.8);
    }
  }

  @override
  bool shouldRepaint(_ParticleOrbPainter old) =>
      old.aura != aura || old.count != count;
}
