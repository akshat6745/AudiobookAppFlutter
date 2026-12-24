import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/audio_providers.dart';
import 'chapter_names.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'word_light.dart';

/// The paragraph being spoken, a few lines at a time: its words light up and
/// the lines move up with the voice. A tap opens the text itself.
class SpokenText extends ConsumerStatefulWidget {
  const SpokenText({super.key, required this.onTap});
  final VoidCallback onTap;

  static const _lines = 5;
  static final _style = LumenText.book.copyWith(
    fontSize: 18,
    height: 1.5,
    fontWeight: FontWeight.w400,
  );

  static double heightOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(18) * 1.5 * _lines;

  @override
  ConsumerState<SpokenText> createState() => _SpokenTextState();
}

class _SpokenTextState extends ConsumerState<SpokenText> {
  final _scroll = ScrollController();
  final _painter = TextPainter(textDirection: TextDirection.ltr);
  double _width = 0;
  double _to = 0;

  @override
  void dispose() {
    _scroll.dispose();
    _painter.dispose();
    super.dispose();
  }

  /// Keeps the word being spoken on the second line.
  void _follow(String text, int lit) {
    if (!mounted || !_scroll.hasClients || _width <= 0) return;
    _painter
      ..text = TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(SpokenText._style),
      )
      ..textScaler = MediaQuery.textScalerOf(context)
      ..layout(maxWidth: _width);
    final line = _painter.preferredLineHeight;
    final y = _painter
        .getOffsetForCaret(TextPosition(offset: lit), Rect.zero)
        .dy;
    final to = (y - line).clamp(0.0, _scroll.position.maxScrollExtent);
    if ((to - _to).abs() < 1) return;
    _to = to;
    if (lumenReduced(context)) {
      _scroll.jumpTo(to);
    } else {
      _scroll.animateTo(
        to,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final (index, text) = ref.watch(
      audioStateProvider.select((s) {
        final i = s.currentIndex;
        if (i == null || i < 0 || i >= s.content.length) return (0, '');
        final chapter = s.chapter;
        return i == 0 && chapter != null
            ? (0, ChapterName.of(chapter).name)
            : (i, s.content[i]);
      }),
    );
    // The list is told about a new paragraph once it has laid it out.
    ref.listen(audioStateProvider.select((s) => s.currentIndex), (_, _) {
      _to = 0;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
    return Semantics(
      button: true,
      // The scrolling text would be read apart from its own button.
      label: text,
      hint: 'Opens the text',
      onTap: widget.onTap,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          height: SpokenText.heightOf(context),
          width: double.infinity,
          child: LayoutBuilder(
            builder: (_, box) {
              _width = box.maxWidth;
              return SingleChildScrollView(
                controller: _scroll,
                // Moves with the voice; a drag still closes the player.
                physics: const NeverScrollableScrollPhysics(),
                child: SizedBox(
                  width: box.maxWidth,
                  child: WordLightText(
                    text: text,
                    paragraphIndex: index,
                    style: SpokenText._style,
                    onLit: (n) => _follow(text, n),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
