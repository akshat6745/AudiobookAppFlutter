import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/library_provider.dart';
import '../providers/progress_providers.dart';
import 'aura_palette.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// Books whose last-read chapter reached the final chapter.
final finishedBooksProvider = Provider<int>((ref) {
  final novels = ref.watch(libraryNovelsProvider).valueOrNull ?? const [];
  final progress = ref.watch(progressProvider);
  var n = 0;
  for (final b in novels) {
    final total = b.chapterCount;
    final at = progress[b.slug]?.chapter;
    if (total != null && total > 0 && at != null && at >= total) n++;
  }
  return n;
});

/// Profile avatar ringed by a "listening constellation" (§4.5): one star per
/// finished book, plus faint dust so an empty sky still looks intentional.
/// Twinkles only on the Full tier.
class ConstellationAvatar extends ConsumerStatefulWidget {
  const ConstellationAvatar({super.key, required this.initial});
  final String initial;

  @override
  ConsumerState<ConstellationAvatar> createState() =>
      _ConstellationAvatarState();
}

class _ConstellationAvatarState extends ConsumerState<ConstellationAvatar> {
  /// 0..1 through one twinkle (6 s), on the shared clock at 15 fps.
  final _twinkle = ValueNotifier<double>(0);
  bool _played = false;
  late final FramePacer _pacer = FramePacer((t) {
    _twinkle.value = (t.inMilliseconds % 6000) / 6000;
    if (t > const Duration(seconds: 18)) _pacer.stop();
  }, fps: 15);

  @override
  void dispose() {
    _pacer.dispose();
    _twinkle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stars = ref.watch(finishedBooksProvider);
    final aura = ref.watch(currentAuraProvider);
    final animate = lumenTierOf(context, ref) == LumenTier.full;
    if (animate && !_played) {
      // A few cycles after opening, then still (idle = no work). Once: a
      // rebuild must not start it again.
      _played = true;
      _pacer.start();
    } else if (!animate) {
      _pacer.stop();
    }
    return Semantics(
      label: stars == 1 ? '1 book finished' : '$stars books finished',
      child: SizedBox.square(
        dimension: 112,
        child: CustomPaint(
          painter: _SkyPainter(
              repaint: _twinkle, stars: stars, color: aura.dominant, t: () => _twinkle.value),
          child: Center(
            child: Container(
              width: 60,
              height: 60,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black,
                border: Border.all(color: aura.dominant.withValues(alpha: 0.6)),
                boxShadow: [
                  BoxShadow(
                      color: aura.dominant.withValues(alpha: 0.35),
                      blurRadius: 18),
                ],
              ),
              child: Text(widget.initial,
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w300,
                      color: LumenColors.ink,
                      shadows: [Shadow(color: aura.dominant, blurRadius: 10)])),
            ),
          ),
        ),
      ),
    );
  }
}

class _SkyPainter extends CustomPainter {
  _SkyPainter({
    required Listenable repaint,
    required this.stars,
    required this.color,
    required this.t,
  }) : super(repaint: repaint);
  final int stars;
  final Color color;
  final double Function() t;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final rnd = math.Random(7);
    final phase = t() * 2 * math.pi;
    // Dust.
    for (var i = 0; i < 26; i++) {
      final a = rnd.nextDouble() * 2 * math.pi;
      final r = 36 + rnd.nextDouble() * 20;
      canvas.drawCircle(
          c + Offset(math.cos(a), math.sin(a)) * r,
          0.6,
          Paint()..color = Colors.white.withValues(alpha: 0.12 + 0.1 * rnd.nextDouble()));
    }
    // One star per finished book, on two orbits; lines link neighbours.
    final pts = <Offset>[];
    final n = math.min(stars, 24);
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + i * (2 * math.pi / math.max(n, 6)) + (i.isOdd ? 0.2 : 0);
      final r = i.isOdd ? 50.0 : 42.0;
      pts.add(c + Offset(math.cos(a), math.sin(a)) * r);
    }
    final line = Paint()
      ..color = color.withValues(alpha: 0.25)
      ..strokeWidth = 0.6;
    for (var i = 1; i < pts.length; i++) {
      canvas.drawLine(pts[i - 1], pts[i], line);
    }
    for (var i = 0; i < pts.length; i++) {
      final tw = 0.75 + 0.25 * math.sin(phase + i * 1.7);
      canvas.drawCircle(pts[i], 5 * tw,
          Paint()..color = color.withValues(alpha: 0.25 * tw)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
      canvas.drawCircle(pts[i], 1.8, Paint()..color = Colors.white.withValues(alpha: tw));
    }
  }

  @override
  bool shouldRepaint(_SkyPainter old) => old.stars != stars || old.color != color;
}
