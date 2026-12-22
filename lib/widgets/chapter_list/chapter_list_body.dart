import 'package:flutter/material.dart';

import '../../models/chapter.dart';
import '../../models/downloaded_chapter.dart';
import '../../theme/app_theme.dart';
import 'chapter_tile.dart';
import '../../services/load_error.dart';

/// The middle section of the chapter list screen — handles loading,
/// error, and empty states for the current page and renders the list
/// of [ChapterTile]s otherwise. Pulled out of the screen to keep the
/// orchestrator small and to make the state-branching logic testable.
class ChapterListBody extends StatelessWidget {
  const ChapterListBody({
    super.key,
    required this.slug,
    required this.chapters,
    required this.isLoading,
    required this.error,
    required this.lastChapter,
    required this.downloads,
    required this.scrollController,
    required this.onRetry,
    required this.findDownload,
    required this.onOpen,
    required this.onPlay,
    required this.onDownload,
    this.header,
    this.bottomPadding = 8,
  });

  /// Room for a player that covers the end of the list.
  final double bottomPadding;

  /// Book header; scrolls with the list as its first item.
  final Widget? header;

  final String slug;
  final List<Chapter> chapters;
  final bool isLoading;
  final Object? error;
  final int? lastChapter;
  final List<DownloadedChapter> downloads;
  final ScrollController scrollController;
  final VoidCallback onRetry;
  final DownloadedChapter? Function(Chapter) findDownload;
  final void Function(Chapter) onOpen;
  final void Function(Chapter) onPlay;
  final Future<void> Function(Chapter) onDownload;

  /// Non-list states still show the header above them.
  Widget _withHeader(Widget child) => header == null
      ? child
      : ListView(
          controller: scrollController,
          children: [header!, SizedBox(height: 240, child: child)],
        );

  @override
  Widget build(BuildContext context) {
    if (isLoading && chapters.isEmpty) {
      return _withHeader(const Center(child: CircularProgressIndicator()));
    }
    if (error != null && chapters.isEmpty) {
      return _withHeader(Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline,
                  color: AppColors.accent, size: 32),
              const SizedBox(height: 12),
              Text(
                "Couldn't load the chapters.\n${loadErrorText(error)}",
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ));
    }
    if (chapters.isEmpty) {
      return _withHeader(
          const Center(child: Text('No chapters on this page.')));
    }
    final offset = header == null ? 0 : 1;
    return ListView.builder(
      controller: scrollController,
      padding: EdgeInsets.only(bottom: bottomPadding),
      itemCount: chapters.length + offset,
      itemBuilder: (_, rawIndex) {
        if (rawIndex < offset) return header!;
        final ch = chapters[rawIndex - offset];
        return ChapterTile(
          slug: slug,
          chapter: ch,
          isLastRead: lastChapter == ch.chapterNumber,
          // Chapters before the one you're on count as read.
          isRead: lastChapter != null && ch.chapterNumber < lastChapter!,
          download: findDownload(ch),
          onOpen: () => onOpen(ch),
          onPlay: () => onPlay(ch),
          onDownload: () => onDownload(ch),
        );
      },
    );
  }
}
