import 'package:flutter/material.dart';

import '../models/novel.dart';
import '../widgets/book_cover.dart';
import 'lumen_tokens.dart';

/// Top of the book page: cover, title, author and one main action. Scrolls
/// with the chapters.
class LumenBookHeader extends StatefulWidget {
  const LumenBookHeader({
    super.key,
    required this.novel,
    required this.description,
    required this.action,
    required this.onListen,
    required this.onDownloadNext,
    required this.downloadingNext,
  });

  final Novel novel;

  /// Plain text; may be empty.
  final String description;

  /// "Resume chapter 2" or "Start listening".
  final String action;
  final VoidCallback onListen;
  final VoidCallback? onDownloadNext;
  final bool downloadingNext;

  @override
  State<LumenBookHeader> createState() => _LumenBookHeaderState();
}

class _LumenBookHeaderState extends State<LumenBookHeader> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final novel = widget.novel;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
              child:
                  BookCover(slug: novel.slug, title: novel.title, width: 128)),
          const SizedBox(height: 18),
          Text(novel.title,
              textAlign: TextAlign.center,
              style: LumenText.book.copyWith(fontSize: 28)),
          if (novel.author != null) ...[
            const SizedBox(height: 6),
            Text(novel.author!,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 15, color: LumenColors.muted)),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            style: lumenPill(52),
            onPressed: widget.onListen,
            icon: const Icon(Icons.play_arrow_rounded, size: 24),
            label: Text(widget.action,
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (widget.description.isNotEmpty) ...[
            const SizedBox(height: 18),
            Semantics(
              button: true,
              hint: _expanded ? 'Shows less' : 'Shows all',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _expanded = !_expanded),
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  alignment: Alignment.topCenter,
                  child: Text(
                    widget.description,
                    maxLines: _expanded ? null : 3,
                    overflow: _expanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 14, height: 1.5, color: LumenColors.muted),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          // Wraps at large text sizes.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text.rich(
                TextSpan(text: 'Chapters', children: [
                  if (novel.chapterCount != null)
                    TextSpan(
                        text: '  ${novel.chapterCount}',
                        style: const TextStyle(
                            fontWeight: FontWeight.w400,
                            color: LumenColors.muted)),
                ]),
                style: LumenText.section,
              ),
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed:
                    widget.downloadingNext ? null : widget.onDownloadNext,
                child: Text(widget.downloadingNext
                    ? 'Downloading…'
                    : 'Download next 5'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
