import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../lumen/fly_through.dart';
import '../../lumen/lumen_chapter_tile.dart';
import '../../lumen/press_tilt.dart';
import '../../lumen/lumen_settings.dart';

import '../../models/chapter.dart';
import '../../models/downloaded_chapter.dart';
import '../../theme/app_theme.dart';

/// Single row in the chapter list. Renders the chapter number/title,
/// a "LAST READ" badge when applicable, plus download + play actions.
class ChapterTile extends ConsumerWidget {
  const ChapterTile({
    super.key,
    required this.chapter,
    required this.isLastRead,
    this.isRead = false,
    required this.download,
    required this.onOpen,
    required this.onPlay,
    required this.onDownload,
  });

  final Chapter chapter;
  final bool isLastRead;
  final bool isRead;
  final DownloadedChapter? download;
  /// Tapping the row opens the text; the play button also starts the voice.
  final VoidCallback onOpen;
  final VoidCallback onPlay;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloaded = download?.status == DownloadStatusValue.completed;
    final downloading = download?.status == DownloadStatusValue.pending ||
        download?.status == DownloadStatusValue.processing;
    if (ref.watch(lumenEnabledProvider)) {
      return FlyThrough(
        enabled: lumenTierOf(context, ref) != LumenTier.still,
        child: PressTilt(
          maxAngle: 0.12,
          child: LumenChapterTile(
            chapter: chapter,
            isLastRead: isLastRead,
            isRead: isRead,
            downloaded: downloaded,
            downloading: downloading,
            onOpen: onOpen,
            onPlay: onPlay,
            onDownload: onDownload,
          ),
        ),
      );
    }

    return Card(
      color: isLastRead
          ? AppColors.primary.withValues(alpha: 0.12)
          : AppColors.cardDark,
      child: ListTile(
        leading: isRead
            ? const Icon(Icons.check_circle_rounded,
                color: AppColors.success, semanticLabel: 'Read')
            : isLastRead
                ? const Icon(Icons.play_circle_outline_rounded,
                    color: AppColors.primary, semanticLabel: 'In progress')
                : const Icon(Icons.circle_outlined,
                    color: AppColors.outline, semanticLabel: 'Not started'),
        title: Text(
          'Chapter ${chapter.chapterNumber}',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: isRead ? AppColors.textMuted : null,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              chapter.chapterTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (isLastRead)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Text(
                    'LAST READ',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                downloaded
                    ? Icons.check_circle
                    : (downloading ? Icons.downloading : Icons.download),
                color: downloaded
                    ? AppColors.success
                    : (downloading ? AppColors.accent : Colors.white70),
              ),
              onPressed: downloaded || downloading ? null : onDownload,
            ),
            IconButton(
              tooltip: 'Play chapter ${chapter.chapterNumber}',
              icon: const Icon(Icons.play_arrow, color: AppColors.primary),
              onPressed: onPlay,
            ),
          ],
        ),
        onTap: onOpen,
      ),
    );
  }
}
