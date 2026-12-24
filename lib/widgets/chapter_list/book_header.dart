import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/ai_providers.dart';
import '../../lumen/lumen_book_header.dart';
import '../../lumen/lumen_settings.dart';

import '../../models/novel.dart';
import '../../providers/progress_providers.dart';
import '../../theme/app_theme.dart';
import '../book_cover.dart';

/// Top of the book page: cover, title, author, overall progress, the one
/// primary action (resume / start listening), and secondary actions.
/// Scrolls with the chapter list so chapters keep the screen.
class BookHeader extends ConsumerStatefulWidget {
  const BookHeader({
    super.key,
    required this.novel,
    required this.position,
    required this.resumeLabel,
    required this.lumenAction,
    required this.onListen,
    required this.onDownloadNext,
    required this.downloadingNext,
    this.onShowPassages,
  });

  final Novel novel;
  final ReadingPosition? position;

  /// e.g. "Chapter 12 · The Storm" — where Listen will start.
  final String resumeLabel;

  /// The button's text in the Lumen look ("Resume chapter 4").
  final String lumenAction;
  final VoidCallback onListen;
  final VoidCallback? onDownloadNext;
  final bool downloadingNext;
  final VoidCallback? onShowPassages;

  @override
  ConsumerState<BookHeader> createState() => _BookHeaderState();
}

class _BookHeaderState extends ConsumerState<BookHeader> {
  bool _expanded = false;

  /// EPUB descriptions often carry markup; show plain text.
  static String _plain(String raw) => raw
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  @override
  Widget build(BuildContext context) {
    final novel = widget.novel;
    final pos = widget.position;
    final total = novel.chapterCount;
    final started = pos != null;
    final fraction = (started && total != null && total > 0)
        ? (pos.chapter / total).clamp(0.0, 1.0)
        : null;
    final description = _plain(novel.description ?? '');

    if (ref.watch(lumenEnabledProvider)) {
      return LumenBookHeader(
        novel: novel,
        description: description,
        action: widget.lumenAction,
        onListen: widget.onListen,
        onDownloadNext: widget.onDownloadNext,
        downloadingNext: widget.downloadingNext,
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              BookCover(slug: novel.slug, title: novel.title, width: 96),
              const SizedBox(width: AppSpace.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          height: 1.2),
                    ),
                    if (novel.author != null) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text(novel.author!,
                          style: const TextStyle(
                              fontSize: 14, color: AppColors.textMuted)),
                    ],
                    const SizedBox(height: AppSpace.md),
                    Text(
                      started
                          ? 'Chapter ${pos.chapter}${total != null ? ' of $total' : ''}'
                          : '${total ?? '?'} chapters · not started',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textMuted),
                    ),
                    if (bookAnalysisLabel(ref, novel)
                        case final ready?) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text(ready,
                          style: const TextStyle(
                              fontSize: 12, color: AppColors.textMuted)),
                    ],
                    if (fraction != null) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                            value: fraction, minHeight: 4),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: AppSpace.lg),
            Semantics(
              container: true,
              button: true,
              hint: _expanded ? 'Shows less' : 'Shows all',
              child: InkWell(
              borderRadius: BorderRadius.circular(AppSpace.sm),
              onTap: () => setState(() => _expanded = !_expanded),
              child: AnimatedSize(
                duration: const Duration(milliseconds: 200),
                alignment: Alignment.topCenter,
                child: Text(
                  description,
                  maxLines: _expanded ? null : 3,
                  overflow:
                      _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppText.serifFamily,
                    fontFamilyFallback: AppText.serifFallback,
                    fontSize: 14,
                    height: 1.5,
                    color: AppColors.textDark.withValues(alpha: 0.85),
                  ),
                ),
              ),
            )),
          ],
          const SizedBox(height: AppSpace.lg),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.card)),
            ),
            onPressed: widget.onListen,
            icon: const Icon(Icons.headphones_rounded),
            label: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(started ? 'Resume listening' : 'Start listening',
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
                Text(widget.resumeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w400)),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: widget.downloadingNext ? null : widget.onDownloadNext,
                  icon: widget.downloadingNext
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.download_for_offline_outlined,
                          size: 18),
                  label: Text(
                      widget.downloadingNext ? 'Downloading…' : 'Download next 5'),
                ),
              ),
              if (widget.onShowPassages != null) ...[
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onShowPassages,
                    icon: const Icon(Icons.format_quote_rounded, size: 18),
                    label: const Text('Saved passages'),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          const Text('CHAPTERS', style: AppText.overline),
        ],
      ),
    );
  }
}
