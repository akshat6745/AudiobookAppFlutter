import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'aura_palette.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';

/// Where the spoken edge is, by character share × audio progress (the same
/// proportional timing as the website), snapped forward to the end of the
/// word so words light whole. Pure, unit-tested.
int litCharCount(String text, double progress) {
  if (text.isEmpty || progress <= 0) return 0;
  if (progress >= 1) return text.length;
  var n = (text.length * progress).floor();
  while (n < text.length && text[n] != ' ') {
    n++;
  }
  return n;
}

/// A paragraph whose words light up as they're spoken. Text never moves;
/// only colour changes (accessibility guardrail). Rebuilds only when the
/// lit edge crosses a word.
class WordLightText extends ConsumerStatefulWidget {
  const WordLightText({
    super.key,
    required this.text,
    required this.style,
    this.textAlign,
  });

  final String text;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  ConsumerState<WordLightText> createState() => _WordLightTextState();
}

class _WordLightTextState extends ConsumerState<WordLightText> {
  PlaybackPulse? _pulse;
  int _lit = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = ref.read(playbackPulseProvider);
    if (p != _pulse) {
      _pulse?.removeListener(_onPulse);
      _pulse = p..addListener(_onPulse);
      _lit = litCharCount(widget.text, p.progress);
    }
  }

  @override
  void didUpdateWidget(WordLightText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _lit = 0;
  }

  void _onPulse() {
    final n = litCharCount(widget.text, _pulse!.progress);
    if (n != _lit) setState(() => _lit = n);
  }

  @override
  void dispose() {
    _pulse?.removeListener(_onPulse);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aura = ref.watch(currentAuraProvider);
    final lit = _lit.clamp(0, widget.text.length);
    return Text.rich(
      TextSpan(children: [
        TextSpan(
          text: widget.text.substring(0, lit),
          style: TextStyle(
            color: LumenColors.ink,
            shadows: [
              Shadow(
                  blurRadius: 14,
                  color: aura.dominant.withValues(alpha: 0.55)),
            ],
          ),
        ),
        TextSpan(
          text: widget.text.substring(lit),
          style: TextStyle(color: LumenColors.ink.withValues(alpha: 0.72)),
        ),
      ]),
      style: widget.style,
      textAlign: widget.textAlign,
    );
  }
}
