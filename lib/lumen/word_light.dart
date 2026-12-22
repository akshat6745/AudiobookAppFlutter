import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    this.paragraphIndex,
    this.onLit,
  });

  /// Told how many characters are lit, whenever that changes.
  final ValueChanged<int>? onLit;

  final String text;

  /// App paragraph index this text belongs to. When set, words light only
  /// while the player has this paragraph loaded (no stale progress).
  final int? paragraphIndex;
  final TextStyle style;
  final TextAlign? textAlign;

  @override
  ConsumerState<WordLightText> createState() => _WordLightTextState();
}

class _WordLightTextState extends ConsumerState<WordLightText> {
  PlaybackPulse? _pulse;
  int _lit = 0;

  // A new paragraph starts dark. For a moment the player still holds the
  // previous paragraph's audio (position near its end), which would light
  // the whole new paragraph and then drop back to grey. Follow playback
  // only once the player has loaded *this* paragraph, and never move
  // backwards within it.
  void _resetFor(PlaybackPulse p) {
    _lit = 0;
    _sync(p);
  }

  bool _ours(PlaybackPulse p) =>
      widget.paragraphIndex == null || p.loadedIndex == widget.paragraphIndex;

  void _sync(PlaybackPulse p) {
    if (!_ours(p)) return;
    final n = litCharCount(widget.text, p.progress);
    if (n <= _lit) return;
    _lit = n;
    if (widget.onLit != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onLit?.call(_lit);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = ref.read(playbackPulseProvider);
    if (p != _pulse) {
      _pulse?.removeListener(_onPulse);
      _pulse = p..addListener(_onPulse);
      _resetFor(p);
    }
  }

  @override
  void didUpdateWidget(WordLightText old) {
    super.didUpdateWidget(old);
    if ((old.text != widget.text ||
            old.paragraphIndex != widget.paragraphIndex) &&
        _pulse != null) {
      _resetFor(_pulse!);
    }
  }

  void _onPulse() {
    final before = _lit;
    _sync(_pulse!);
    if (_lit != before) setState(() {});
  }

  @override
  void dispose() {
    _pulse?.removeListener(_onPulse);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lit = _lit.clamp(0, widget.text.length);
    return Text.rich(
      TextSpan(children: [
        TextSpan(
          text: widget.text.substring(0, lit),
          style: const TextStyle(color: Colors.white),
        ),
        TextSpan(
          text: widget.text.substring(lit),
          style: const TextStyle(color: LumenColors.dim),
        ),
      ]),
      style: widget.style,
      textAlign: widget.textAlign,
    );
  }
}
