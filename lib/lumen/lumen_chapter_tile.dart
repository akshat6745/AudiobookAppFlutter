import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import 'aura_palette.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// Book page chapters as a timeline of light (§4.2): a vertical line glows
/// up to where you are; finished chapters are bright dots, the current one
/// pulses, downloaded ones carry a small solid ring.
class LumenChapterTile extends ConsumerStatefulWidget {
  const LumenChapterTile({
    super.key,
    required this.chapter,
    required this.isLastRead,
    required this.isRead,
    required this.downloaded,
    required this.downloading,
    required this.onOpen,
    required this.onPlay,
    required this.onDownload,
  });

  final Chapter chapter;
  final bool isLastRead;
  final bool isRead;
  final bool downloaded;
  final bool downloading;
  final VoidCallback onOpen;
  final VoidCallback onPlay;
  final VoidCallback onDownload;

  @override
  ConsumerState<LumenChapterTile> createState() => _LumenChapterTileState();
}

class _LumenChapterTileState extends ConsumerState<LumenChapterTile>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulse;

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aura = ref.watch(currentAuraProvider);
    final animate = widget.isLastRead &&
        lumenTierOf(context, ref) != LumenTier.still;
    if (animate && _pulse == null) {
      _pulse = AnimationController(
          vsync: this, duration: const Duration(milliseconds: 1800))
        ..repeat(reverse: true);
      // Pulse for a while, then hold still (idle = no work).
      Future.delayed(const Duration(seconds: 12), () => _pulse?.stop());
    } else if (!animate && _pulse != null) {
      _pulse!.dispose();
      _pulse = null;
    }
    final lit = widget.isRead || widget.isLastRead;
    final c = widget.chapter;

    return Semantics(
      button: true,
      label: 'Chapter ${c.chapterNumber}, ${c.chapterTitle}',
      value: widget.isRead
          ? 'Finished'
          : widget.isLastRead
              ? 'In progress'
              : widget.downloaded
                  ? 'Downloaded'
                  : null,
      child: InkWell(
        onTap: widget.onOpen,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 44,
                child: CustomPaint(
                  painter: _TimelinePainter(
                    repaint: _pulse,
                    pulse: () => _pulse?.value ?? 1,
                    color: aura.dominant,
                    above: lit,
                    below: widget.isRead,
                    finished: widget.isRead,
                    current: widget.isLastRead,
                    downloaded: widget.downloaded,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.isLastRead
                            ? 'CHAPTER ${c.chapterNumber} · NOW'
                            : 'CHAPTER ${c.chapterNumber}',
                        style: LumenText.label(
                            widget.isLastRead ? aura.dominant : null),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        c.chapterTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: widget.isRead
                              ? LumenColors.inkMid
                              : LumenColors.ink,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: widget.downloaded
                    ? 'Downloaded'
                    : widget.downloading
                        ? 'Downloading…'
                        : 'Download',
                onPressed: widget.downloaded || widget.downloading
                    ? null
                    : widget.onDownload,
                icon: Icon(
                  widget.downloaded
                      ? Icons.download_done_rounded
                      : widget.downloading
                          ? Icons.downloading_rounded
                          : Icons.download_outlined,
                  size: 20,
                  color: widget.downloaded ? aura.dominant : LumenColors.inkLow,
                ),
              ),
              IconButton(
                tooltip: 'Play chapter ${c.chapterNumber}',
                onPressed: widget.onPlay,
                icon: Icon(Icons.play_arrow_rounded,
                    color: widget.isLastRead ? aura.dominant : LumenColors.inkMid),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({
    super.repaint,
    required this.pulse,
    required this.color,
    required this.above,
    required this.below,
    required this.finished,
    required this.current,
    required this.downloaded,
  });

  final double Function() pulse;
  final Color color;
  final bool above, below, finished, current, downloaded;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final mid = size.height / 2;
    // Lit segments glow via a wide faint stroke under the line, not a blur
    // filter (every visible tile repaints while the list flies by).
    void seg(Offset a, Offset b, bool on) {
      if (on) {
        canvas.drawLine(a, b,
            Paint()
              ..strokeWidth = 5
              ..color = color.withValues(alpha: 0.18));
      }
      canvas.drawLine(
          a,
          b,
          Paint()
            ..strokeWidth = on ? 2 : 1
            ..color = on
                ? color.withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.1));
    }

    seg(Offset(x, 0), Offset(x, mid), above);
    seg(Offset(x, mid), Offset(x, size.height), below);

    final c = Offset(x, mid);
    if (current) {
      final p = pulse();
      final r = 12 + 6 * p;
      canvas.drawCircle(
          c,
          r,
          Paint()
            ..shader = RadialGradient(colors: [
              color.withValues(alpha: 0.4 + 0.25 * p),
              color.withValues(alpha: 0),
            ]).createShader(Rect.fromCircle(center: c, radius: r)));
      canvas.drawCircle(c, 5.5, Paint()..color = Colors.white);
    } else if (finished) {
      canvas.drawCircle(c, 4.5, Paint()..color = color);
    } else {
      canvas.drawCircle(c, 3.5, Paint()..color = Colors.white.withValues(alpha: 0.18));
    }
    if (downloaded) {
      canvas.drawCircle(
          c,
          8.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color.withValues(alpha: 0.9));
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.color != color ||
      old.above != above ||
      old.below != below ||
      old.current != current ||
      old.finished != finished ||
      old.downloaded != downloaded;
}

/// Lights the app with [slug]'s aura while mounted (book page).
class LumenBookFocus extends ConsumerStatefulWidget {
  const LumenBookFocus({super.key, required this.slug});
  final String slug;

  @override
  ConsumerState<LumenBookFocus> createState() => _LumenBookFocusState();
}

class _LumenBookFocusState extends ConsumerState<LumenBookFocus> {
  late final StateController<String?> _focus =
      ref.read(focusedBookSlugProvider.notifier);

  @override
  void initState() {
    super.initState();
    Future.microtask(() => _focus.state = widget.slug);
  }

  @override
  void dispose() {
    final f = _focus;
    final slug = widget.slug;
    Future.microtask(() {
      if (f.state == slug) f.state = null;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
