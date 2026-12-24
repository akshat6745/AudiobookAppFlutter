import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../providers/audio_providers.dart';
import 'aura_palette.dart';
import 'chapter_names.dart';
import 'listening_time.dart';
import 'lumen_tokens.dart';

/// One straight chapter row: the book's own number, the title, how long it
/// is. The chapter you're in is bold; the ones behind you step back.
class LumenChapterTile extends ConsumerWidget {
  const LumenChapterTile({
    super.key,
    required this.slug,
    required this.chapter,
    required this.isLastRead,
    required this.isRead,
    required this.downloaded,
    required this.downloading,
    required this.onOpen,
    required this.onPlay,
    required this.onDownload,
  });

  final String slug;
  final Chapter chapter;
  final bool isLastRead;
  final bool isRead;
  final bool downloaded;
  final bool downloading;
  final VoidCallback onOpen;
  final VoidCallback onPlay;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = chapter;
    final name = ChapterName.of(c);
    final speed = ref.watch(audioStateProvider.select((s) => s.playbackSpeed));
    // Exact place only for the chapter the player holds.
    final (int, double)? here = !isLastRead
        ? null
        : ref.watch(
            audioStateProvider.select(
              (s) =>
                  s.novel?.slug == slug &&
                      s.chapter?.chapterNumber == c.chapterNumber &&
                      s.currentIndex != null
                  ? (s.currentIndex!, s.playbackSpeed)
                  : null,
            ),
          );
    final String? time;
    if (here != null) {
      final t = ref.watch(chapterTimelineProvider);
      time = t.leftLabel(t.fractionAt(here.$1), here.$2);
    } else {
      time = c.wordCount == null
          ? null
          : minutesLabel(minutesForWords(c.wordCount!, speed));
    }
    final tone = isRead ? LumenColors.muted : LumenColors.ink;

    return Semantics(
      button: true,
      value: isRead
          ? 'Finished'
          : isLastRead
          ? 'In progress'
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        // The chapter you're in stands out as a card.
        child: Material(
          color: isLastRead
              ? lumenTint(ref.watch(accentForSlugProvider(slug)), 0.2)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(LumenRadius.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    SizedBox(
                      width: 34,
                      child: Text(
                        name.number?.toString() ?? '',
                        style: TextStyle(
                          fontSize: 14,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          fontWeight: isLastRead ? FontWeight.w600 : null,
                          color: isLastRead
                              ? ref.watch(accentForSlugProvider(slug))
                              : LumenColors.muted,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        name.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: isLastRead ? FontWeight.w600 : null,
                          color: tone,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (downloaded || downloading)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          downloaded
                              ? Icons.download_done_rounded
                              : Icons.downloading_rounded,
                          size: 16,
                          color: LumenColors.muted,
                          semanticLabel: downloaded
                              ? 'Downloaded'
                              : 'Downloading',
                        ),
                      ),
                    if (time != null)
                      ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 48),
                        child: Text(
                          time,
                          textAlign: TextAlign.end,
                          style: const TextStyle(
                            fontSize: 14,
                            color: LumenColors.muted,
                          ),
                        ),
                      ),
                    PopupMenuButton<VoidCallback>(
                      tooltip: 'Options for ${name.short}',
                      icon: const Icon(
                        Icons.more_vert_rounded,
                        size: 18,
                        color: LumenColors.muted,
                      ),
                      onSelected: (run) => run(),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: onPlay,
                          child: const Text('Listen'),
                        ),
                        PopupMenuItem(value: onOpen, child: const Text('Read')),
                        PopupMenuItem(
                          value: onDownload,
                          enabled: !downloaded && !downloading,
                          child: Text(
                            downloaded
                                ? 'Downloaded'
                                : downloading
                                ? 'Downloading…'
                                : 'Download',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
