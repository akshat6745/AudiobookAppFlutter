import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/novel.dart';
import '../providers/ai_providers.dart';
import 'aura_palette.dart';
import 'lumen_backdrop.dart';
import 'lumen_tokens.dart';

/// Top of the book page: cover, title, author and one main action. Scrolls
/// with the chapters.
class LumenBookHeader extends ConsumerStatefulWidget {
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
  ConsumerState<LumenBookHeader> createState() => _LumenBookHeaderState();
}

class _LumenBookHeaderState extends ConsumerState<LumenBookHeader> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final novel = widget.novel;
    final ready = bookAnalysisLabel(ref, novel);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: LumenCover(slug: novel.slug, title: novel.title, width: 168),
          ),
          const SizedBox(height: 24),
          Text(
            novel.title,
            textAlign: TextAlign.center,
            style: LumenText.book.copyWith(fontSize: 28),
          ),
          if (novel.author != null) ...[
            const SizedBox(height: 6),
            Text(
              novel.author!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, color: LumenColors.text),
            ),
          ],
          if (ready != null) ...[
            const SizedBox(height: 8),
            Text(ready, textAlign: TextAlign.center, style: LumenText.small),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            style: lumenPill(56, ref.watch(accentForSlugProvider(novel.slug))),
            onPressed: widget.onListen,
            icon: const Icon(Icons.play_arrow_rounded, size: 24),
            label: Text(
              widget.action,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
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
                      fontSize: 14,
                      height: 1.5,
                      color: LumenColors.text,
                    ),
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
                TextSpan(
                  text: 'Chapters',
                  children: [
                    if (novel.chapterCount != null)
                      TextSpan(
                        text: '  ${novel.chapterCount}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w400,
                          color: LumenColors.muted,
                        ),
                      ),
                  ],
                ),
                style: LumenText.section,
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  backgroundColor: LumenColors.ink.withValues(alpha: 0.08),
                  padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
                  minimumSize: const Size(0, 38),
                  shape: const StadiumBorder(),
                ),
                onPressed: widget.downloadingNext
                    ? null
                    : widget.onDownloadNext,
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(
                  widget.downloadingNext ? 'Downloading…' : 'Download next 5',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
