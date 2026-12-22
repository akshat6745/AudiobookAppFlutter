import 'package:flutter/material.dart';

import '../widgets/book_cover.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';

/// A page lit from the top by the book's colour. A still gradient: it is
/// painted once and only fades when the book changes.
class LumenBackdrop extends StatelessWidget {
  const LumenBackdrop({super.key, required this.accent, required this.child});
  final Color accent;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: lumenReduced(context)
        ? Duration.zero
        : const Duration(milliseconds: 450),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          lumenTint(accent, 0.20),
          lumenTint(accent, 0.11),
          LumenColors.base,
        ],
        stops: const [0, 0.28, 0.62],
      ),
    ),
    child: child,
  );
}

/// A cover that stands off the page: rounder, with a soft shadow.
class LumenCover extends StatelessWidget {
  const LumenCover({
    super.key,
    required this.slug,
    required this.title,
    required this.width,
    this.radius = 14,
  });
  final String slug;
  final String title;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      boxShadow: const [
        BoxShadow(
          color: Color(0x80000000),
          blurRadius: 28,
          offset: Offset(0, 12),
        ),
      ],
    ),
    child: BookCover(slug: slug, title: title, width: width, radius: radius),
  );
}

/// A thin rounded progress bar. Decorative: the number is always in text.
class LumenBar extends StatelessWidget {
  const LumenBar({super.key, required this.value, required this.color});
  final double value;
  final Color color;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: LinearProgressIndicator(
      value: value.clamp(0.0, 1.0),
      minHeight: 4,
      borderRadius: BorderRadius.circular(2),
      color: color,
      backgroundColor: LumenColors.ink.withValues(alpha: 0.14),
    ),
  );
}
