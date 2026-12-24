import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../models/novel.dart';
import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/progress_providers.dart';
import '../widgets/book_cover.dart';
import '../widgets/bottom_player_height.dart';
import '../widgets/library_order.dart';
import '../widgets/recap_chip.dart';
import 'aura_palette.dart';
import 'chapter_names.dart';
import 'listening_time.dart';
import 'lumen_backdrop.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';
import 'removal_fade.dart';

/// Library: the book you're in with one Resume button, the others you've
/// started, then every book. All actions (open, select, delete, refresh)
/// are the screen's own.
class LumenLibraryView extends ConsumerWidget {
  const LumenLibraryView({
    super.key,
    required this.books,
    required this.resume,
    required this.selecting,
    required this.selected,
    required this.onOpen,
    required this.onSelect,
    required this.onRefresh,
    required this.filter,
    required this.onFilter,
  });

  final List<Novel> books;
  final (Novel, ReadingPosition)? resume;
  final bool selecting;
  final Set<String> selected;
  final void Function(Novel) onOpen;

  /// Null for books the user can't select (not the owner).
  final VoidCallback? Function(Novel) onSelect;
  final Future<void> Function() onRefresh;
  final LibraryFilter filter;
  final ValueChanged<LibraryFilter> onFilter;

  static const _gutter = 22.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(progressProvider);
    final r = resume;
    final started = [
      if (r != null)
        for (final b in books)
          if (progress[b.slug] != null && b.slug != r.$1.slug) b,
    ]..sort((a, b) => compareRecentFirst(progress[a.slug]!, progress[b.slug]!));

    return LayoutBuilder(
      builder: (context, box) {
        const gap = 14.0;
        final cover = (box.maxWidth - 2 * _gutter - 2 * gap) / 3;
        // Two lines of title, one of chapter, at the user's text size.
        final text = MediaQuery.textScalerOf(context).scale(13) * 1.35 * 3 + 12;
        final grid = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 18,
          crossAxisSpacing: gap,
          mainAxisExtent: cover * 1.5 + text,
        );
        // Wide enough that the next book peeks in from the edge.
        final rail = cover * 1.22;
        Widget tile(Novel b, [double? width]) => _Tile(
          novel: b,
          width: width ?? cover,
          position: progress[b.slug],
          selecting: selecting,
          selected: selected.contains(b.slug),
          onTap: () => onOpen(b),
          onLongPress: onSelect(b),
        );
        Widget heading(String title, [int? count]) => Text.rich(
              TextSpan(
                text: title,
                children: [
                  if (count != null)
                    TextSpan(
                      text: '  $count',
                      style: const TextStyle(
                        fontWeight: FontWeight.w400,
                        color: LumenColors.muted,
                      ),
                    ),
                ],
              ),
              style: LumenText.section,
            );

        return RefreshIndicator(
          onRefresh: onRefresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (r != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                    child: _Hero(novel: r.$1, position: r.$2, onOpen: onOpen),
                  ),
                ),
              if (started.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        _gutter, 28, _gutter, 12),
                    child: heading('Continue'),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: rail * 1.5 + text,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: _gutter),
                      itemCount: started.length.clamp(0, 10),
                      separatorBuilder: (_, _) => const SizedBox(width: gap),
                      itemBuilder: (_, i) =>
                          SizedBox(width: rail, child: tile(started[i], rail)),
                    ),
                  ),
                ),
              ],
              SliverToBoxAdapter(
                child: Padding(
                  // The button's own margin makes up the usual 28 and 12.
                  padding: const EdgeInsets.fromLTRB(_gutter, 16, 10, 0),
                  child: Row(
                    children: [
                      Expanded(child: heading(filter.label, books.length)),
                      LibraryOrderButton(
                        filter: filter,
                        onFilter: onFilter,
                        enabled: !selecting,
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: _gutter),
                sliver: SliverGrid(
                  gridDelegate: grid,
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => RemovalFade(
                      id: 'book:${books[i].slug}',
                      child: tile(books[i]),
                    ),
                    childCount: books.length,
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ValueListenableBuilder<double>(
                  valueListenable: bottomPlayerHeight,
                  builder: (_, h, _) => SizedBox(height: h + 24),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _Hero extends ConsumerStatefulWidget {
  const _Hero({
    required this.novel,
    required this.position,
    required this.onOpen,
  });
  final Novel novel;
  final ReadingPosition position;
  final void Function(Novel) onOpen;

  @override
  ConsumerState<_Hero> createState() => _HeroState();
}

class _HeroState extends ConsumerState<_Hero> {
  bool _starting = false;

  int get _paragraph => widget.position.paragraph ?? 0;

  void _resume(bool isLoaded) {
    if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.land();
    if (isLoaded) {
      lumenToggle(ref);
      return;
    }
    if (_starting) return;
    setState(() => _starting = true);
    final messenger = ScaffoldMessenger.of(context);
    ref
        .read(playbackCoordinatorProvider)
        .playChapterParagraph(
          novel: widget.novel,
          chapter: Chapter(
            chapterNumber: widget.position.chapter,
            chapterTitle: 'Chapter ${widget.position.chapter}',
          ),
          paragraphIndex: _paragraph,
        )
        .catchError((Object _) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text(
                "Couldn't load that chapter. "
                'Check your connection and try again.',
              ),
            ),
          );
        })
        .whenComplete(() {
          if (mounted) setState(() => _starting = false);
        });
  }

  @override
  Widget build(BuildContext context) {
    final novel = widget.novel;
    final number = widget.position.chapter;
    final isLoaded = ref.watch(
      audioStateProvider.select(
        (s) =>
            s.novel?.slug == novel.slug &&
            s.chapter?.chapterNumber == number &&
            s.currentIndex != null,
      ),
    );
    final isPlaying = isLoaded && ref.watch(steadyNarratingProvider);
    final info = ref.watch(chapterInfoProvider((novel.slug, number)));

    final accent = ref.watch(accentForSlugProvider(novel.slug));
    final String? detail;
    double? done; // of whatever [detail] measures
    if (isLoaded) {
      final timeline = ref.watch(chapterTimelineProvider);
      final (index, speed) = ref.watch(
        audioStateProvider.select(
          (s) => (s.currentIndex ?? 0, s.playbackSpeed),
        ),
      );
      done = timeline.fractionAt(index);
      detail = timeline.leftLabel(done, speed);
    } else if (_paragraph == 0 && info?.wordCount != null) {
      detail = minutesLabel(minutesForWords(info!.wordCount!));
    } else if (novel.chapterCount case final total? when total > 0) {
      done = number / total;
      detail = '${(done * 100).round().clamp(1, 100)}% of the book';
    } else {
      detail = null;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: ShapeDecoration(
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(LumenRadius.lg),
          side: BorderSide(color: LumenColors.ink.withValues(alpha: 0.07)),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [lumenTint(accent, 0.27), lumenTint(accent, 0.15)],
        ),
      ),
      child: LayoutBuilder(
        builder: (_, box) {
          return Row(
            children: [
              Semantics(
                button: true,
                label: 'Open book',
                child: GestureDetector(
                  onTap: () => widget.onOpen(novel),
                  child: LumenCover(
                    slug: novel.slug,
                    title: novel.title,
                    width: (box.maxWidth * 0.4).clamp(104, 170),
                  ),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      novel.title,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: LumenText.book,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        ChapterName.parse(
                          info?.chapterTitle ?? '',
                          number,
                        ).short,
                        ?detail,
                      ].join('\n'),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.45,
                        color: LumenColors.text,
                      ),
                    ),
                    if (done != null) ...[
                      const SizedBox(height: 10),
                      LumenBar(value: done, color: accent),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      style: lumenPill(46, accent),
                      onPressed: () => _resume(isLoaded),
                      icon: _starting && !isLoaded
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: LumenColors.base,
                              ),
                            )
                          : Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 22,
                            ),
                      label: Text(isPlaying ? 'Pause' : 'Resume'),
                    ),
                    if (!isPlaying)
                      RecapChip(
                        novel: novel,
                        resumeChapter: number,
                        resumeParagraph: _paragraph,
                        lumen: true,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Tile extends ConsumerWidget {
  const _Tile({
    required this.novel,
    required this.width,
    required this.position,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final Novel novel;
  final double width;
  final ReadingPosition? position;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = position;
    final total = novel.chapterCount ?? 0;
    final done = p == null || total == 0 ? null : p.chapter / total;
    final where = p == null
        ? null
        : done != null
        ? '${(done * 100).round().clamp(1, 100)}%'
        : 'Started';
    return Semantics(
      button: true,
      selected: selecting ? selected : null,
      label: where == null ? novel.title : '${novel.title}, $where',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                Opacity(
                  opacity: selecting && !selected ? 0.45 : 1,
                  child: BookCover(
                    slug: novel.slug,
                    title: novel.title,
                    width: width,
                    radius: 12,
                  ),
                ),
                if (selected)
                  const Positioned(
                    right: 6,
                    top: 6,
                    child: Icon(
                      Icons.check_circle_rounded,
                      color: LumenColors.ink,
                      size: 24,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              novel.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.35,
                color: LumenColors.ink,
              ),
            ),
            if (where != null)
              Row(
                children: [
                  if (done != null) ...[
                    Expanded(
                      child: LumenBar(
                        value: done,
                        color: ref.watch(accentForSlugProvider(novel.slug)),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(where, style: LumenText.small.copyWith(height: 1.35)),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
