import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import 'aura_palette.dart';
import 'listening_time.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';

/// The chapter as one line of bars, in the rhythm of its sentences. Heard
/// bars carry the book's colour, the one being spoken moves with the voice.
/// It is also the seek bar: tap or drag to any paragraph.
class VoiceLine extends ConsumerStatefulWidget {
  const VoiceLine({super.key});

  static const _count = 52;

  @override
  ConsumerState<VoiceLine> createState() => _VoiceLineState();
}

class _VoiceLineState extends ConsumerState<VoiceLine> {
  /// Where the finger is (0–1) while dragging, then until the chosen
  /// paragraph is the current one.
  double? _drag;
  int? _target;

  List<double> _bars = const [];
  ChapterTimeline? _barsFor;

  void _to(double dx, double width) {
    final t = ref.read(chapterTimelineProvider);
    if (t.content.isEmpty) return;
    final f = (dx / width).clamp(0.0, 1.0);
    final i = t.indexAt(f);
    if (i != _target && ref.read(lumenSettingsProvider).haptics) {
      LumenHaptics.tick();
    }
    setState(() {
      _drag = f;
      _target = i;
    });
  }

  Future<void> _release() async {
    final i = _target;
    if (i == null) return;
    // Optimistic: the current paragraph changes at once, its audio follows.
    final done = ref.read(playbackCoordinatorProvider).playParagraph(i);
    setState(() => _drag = _target = null);
    ref.read(steadyNarratingProvider.notifier).now(true);
    await done;
  }

  @override
  Widget build(BuildContext context) {
    final timeline = ref.watch(chapterTimelineProvider);
    final index =
        ref.watch(audioStateProvider.select((s) => s.currentIndex)) ?? 0;
    final speed = ref.watch(audioStateProvider.select((s) => s.playbackSpeed));
    final accent = ref.watch(currentAccentProvider);
    final pulse = ref.watch(playbackPulseProvider);
    final coord = ref.read(playbackCoordinatorProvider);
    if (!identical(_barsFor, timeline)) {
      _barsFor = timeline;
      _bars = timeline.bars(VoiceLine._count);
    }

    // Only while the player holds this paragraph: between two, it still has
    // the previous one's position.
    double now() =>
        _drag ??
        timeline.fractionAt(
            index, pulse.loadedIndex == index ? pulse.progress : 0);
    final at = _drag ?? timeline.fractionAt(index);
    final total = timeline.minutes / speed;
    String said(double f) =>
        '${(f * 100).round()}%, ${timeline.leftLabel(f, speed)}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          slider: true,
          label: 'Position in chapter',
          value: said(at),
          increasedValue: said(timeline.fractionAt(
              math.max(0, math.min(index + 1, timeline.content.length - 1)))),
          decreasedValue:
              said(timeline.fractionAt(math.max(0, index - 1))),
          onIncrease: coord.playNext,
          onDecrease: coord.playPrevious,
          child: LayoutBuilder(
            builder: (_, box) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                _to(d.localPosition.dx, box.maxWidth);
                _release();
              },
              onHorizontalDragStart: (d) =>
                  _to(d.localPosition.dx, box.maxWidth),
              onHorizontalDragUpdate: (d) =>
                  _to(d.localPosition.dx, box.maxWidth),
              onHorizontalDragEnd: (_) => _release(),
              onHorizontalDragCancel: () =>
                  setState(() => _drag = _target = null),
              child: RepaintBoundary(
                child: CustomPaint(
                  size: const Size.fromHeight(56),
                  painter: _BarsPainter(
                    repaint: pulse,
                    bars: _bars,
                    accent: accent,
                    now: now,
                    level: () => _drag != null ? 1 : pulse.level,
                  ),
                ),
              ),
            ),
          ),
        ),
        ExcludeSemantics(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(at * total < 0.5 ? 'Start' : minutesLabel(at * total),
                  style: LumenText.small),
              const SizedBox(width: 12),
              Flexible(
                child: Text(timeline.leftLabel(at, speed),
                    textAlign: TextAlign.end, style: LumenText.small),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required Listenable repaint,
    required this.bars,
    required this.accent,
    required this.now,
    required this.level,
  }) : super(repaint: repaint);

  final List<double> bars;
  final Color accent;
  final double Function() now;
  final double Function() level;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final step = size.width / bars.length;
    final here = (now() * bars.length).floor().clamp(0, bars.length - 1);
    final heard = Paint()
      ..color = accent
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final ahead = Paint()
      ..color = LumenColors.ink.withValues(alpha: 0.2)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const tallest = 34.0;
    final mid = size.height / 2;
    for (var i = 0; i < bars.length; i++) {
      var h = bars[i] * tallest;
      if (i == here) h = math.max(h, 10) + level() * 8;
      final x = (i + 0.5) * step;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2),
          i <= here ? heard : ahead);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => true;
}
