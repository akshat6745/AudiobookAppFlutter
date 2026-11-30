import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/chapter.dart';
import '../models/novel.dart';
import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/progress_providers.dart';
import '../router.dart';
import '../widgets/book_cover.dart';
import 'aura_palette.dart';
import 'glass.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'voice_orb.dart';

/// Library "orbit" (§4.1): the current book floats as a 3D hero above its
/// orb, other in-progress books orbit behind it, then a calm 3-column grid.
/// All actions (open, select, delete, refresh) are the screen's own.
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
  });

  final List<Novel> books;
  final (Novel, ReadingPosition)? resume;
  final bool selecting;
  final Set<String> selected;
  final void Function(Novel) onOpen;

  /// Null for books the user can't select (not the owner).
  final VoidCallback? Function(Novel) onSelect;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(progressProvider);
    final r = resume;
    final orbiting = [
      for (final b in books)
        if (progress[b.slug] != null && b.slug != r?.$1.slug) b,
    ];
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        slivers: [
          if (r != null)
            SliverToBoxAdapter(child: _Hero(novel: r.$1, position: r.$2)),
          if (orbiting.length > 1 && !selecting) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Text('CONTINUE', style: LumenText.label()),
              ),
            ),
            SliverToBoxAdapter(
                child: _Orbit(books: orbiting, onOpen: onOpen)),
          ],
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
              child: Text('ALL BOOKS', style: LumenText.label()),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 14,
                crossAxisSpacing: 12,
                childAspectRatio: 0.52,
              ),
              delegate: SliverChildBuilderDelegate(
                (_, i) => _Tile(
                  novel: books[i],
                  lastChapter: progress[books[i].slug]?.chapter,
                  selecting: selecting,
                  selected: selected.contains(books[i].slug),
                  onTap: () => onOpen(books[i]),
                  onLongPress: onSelect(books[i]),
                ),
                childCount: books.length,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Subscribes to device tilt only while mounted and allowed.
mixin _TiltUser<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool _held = false;

  bool tiltWanted() =>
      lumenTierOf(context, ref) == LumenTier.full &&
      ref.watch(lumenSettingsProvider.select((s) => s.tilt));

  void syncTilt(bool want) {
    if (want == _held) return;
    _held = want;
    want ? LumenTilt.acquire() : LumenTilt.release();
  }

  @override
  void dispose() {
    if (_held) LumenTilt.release();
    super.dispose();
  }
}

class _Hero extends ConsumerStatefulWidget {
  const _Hero({required this.novel, required this.position});
  final Novel novel;
  final ReadingPosition position;

  @override
  ConsumerState<_Hero> createState() => _HeroState();
}

class _HeroState extends ConsumerState<_Hero> with _TiltUser {
  Chapter get _chapter => Chapter(
        chapterNumber: widget.position.chapter,
        chapterTitle: 'Chapter ${widget.position.chapter}',
      );

  int get _paragraph => widget.position.paragraph ?? 0;

  void _openReader() => context.push('/reader',
      extra: ReaderArgs(
          novel: widget.novel, chapter: _chapter, startParagraph: _paragraph));

  void _resume(bool isLoaded) {
    if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.land();
    final coord = ref.read(playbackCoordinatorProvider);
    if (isLoaded) {
      coord.toggle();
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    coord
        .playChapterParagraph(
            novel: widget.novel, chapter: _chapter, paragraphIndex: _paragraph)
        .catchError((Object _) {
      messenger.showSnackBar(const SnackBar(
          content: Text("Couldn't load that chapter. "
              'Check your connection and try again.')));
    });
  }

  @override
  Widget build(BuildContext context) {
    final want = tiltWanted();
    syncTilt(want);
    final novel = widget.novel;
    final isLoaded = ref.watch(audioStateProvider.select((s) =>
        s.novel?.slug == novel.slug &&
        s.chapter?.chapterNumber == widget.position.chapter &&
        s.currentIndex != null));
    final isPlaying = ref.watch(audioStateProvider.select((s) => s.isPlaying));
    // Light the app with this book while it's the hero (unless another
    // book is playing, which then owns the light).
    final aura = ref.watch(auraForSlugProvider(novel.slug)).valueOrNull ??
        AuraColors.fallback;
    final p = widget.position.paragraph ?? 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        children: [
          ValueListenableBuilder<Offset>(
            valueListenable: LumenTilt.value,
            builder: (_, tilt, child) {
              final t = want ? tilt : Offset.zero;
              const max = 6 * math.pi / 180;
              return Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0012)
                  ..rotateX(-t.dy * max)
                  ..rotateY(t.dx * max),
                child: Stack(
                  children: [
                    child!,
                    // Glass reflection sweeping with the tilt.
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(6),
                            gradient: LinearGradient(
                              begin: Alignment(-1.4 + t.dx, -1),
                              end: Alignment(1.4 + t.dx, 1),
                              colors: [
                                Colors.transparent,
                                Colors.white.withValues(alpha: 0.16),
                                Colors.transparent,
                              ],
                              stops: const [0.35, 0.5, 0.65],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
            child: GestureDetector(
              onTap: _openReader,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  boxShadow: [
                    BoxShadow(
                      color: aura.dominant.withValues(alpha: 0.35),
                      blurRadius: 40,
                      spreadRadius: 2,
                      offset: const Offset(0, 18),
                    ),
                  ],
                ),
                child: BookCover(
                    slug: novel.slug, title: novel.title, width: 150),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(novel.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: LumenText.display.copyWith(fontSize: 26)),
          const SizedBox(height: 6),
          Text(
            p > 0
                ? 'Chapter ${widget.position.chapter} · paragraph $p'
                : 'Chapter ${widget.position.chapter}',
            style: TextStyle(fontSize: 13, color: LumenColors.inkMid),
          ),
          const SizedBox(height: 10),
          Semantics(
            button: true,
            label: isLoaded && isPlaying ? 'Pause' : 'Resume',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: () => _resume(isLoaded),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const OrbVisual(size: 96),
                  Icon(
                    isLoaded && isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white.withValues(alpha: 0.9),
                    size: 30,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Orbit extends ConsumerStatefulWidget {
  const _Orbit({required this.books, required this.onOpen});
  final List<Novel> books;
  final void Function(Novel) onOpen;

  @override
  ConsumerState<_Orbit> createState() => _OrbitState();
}

class _OrbitState extends ConsumerState<_Orbit> {
  final _page = PageController(viewportFraction: 0.36);
  StateController<String?>? _focus;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _focus ??= ref.read(focusedBookSlugProvider.notifier);
  }

  @override
  void dispose() {
    _page.dispose();
    // Hand the light back to whatever is playing.
    final f = _focus;
    if (f != null) Future.microtask(() => f.state = null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = lumenTierOf(context, ref) == LumenTier.still;
    return SizedBox(
      height: 190,
      child: PageView.builder(
        controller: _page,
        itemCount: widget.books.length,
        onPageChanged: (i) {
          if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.tick();
          _focus?.state = widget.books[i].slug;
        },
        itemBuilder: (_, i) => AnimatedBuilder(
          animation: _page,
          builder: (_, child) {
            final page = _page.hasClients && _page.position.haveDimensions
                ? _page.page!
                : 0.0;
            final d = (i - page).clamp(-2.0, 2.0);
            if (reduced) return child!;
            return Opacity(
              opacity: (1 - d.abs() * 0.35).clamp(0.3, 1.0),
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.0015)
                  ..translateByDouble(0.0, d.abs() * 14, 0.0, 1.0)
                  ..rotateY(-d * 0.55)
                  ..scaleByDouble(1 - d.abs() * 0.14, 1 - d.abs() * 0.14, 1.0, 1.0),
                child: child,
              ),
            );
          },
          child: GestureDetector(
            onTap: () => widget.onOpen(widget.books[i]),
            child: Center(
              child: BookCover(
                  slug: widget.books[i].slug,
                  title: widget.books[i].title,
                  width: 110),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tile extends ConsumerWidget {
  const _Tile({
    required this.novel,
    required this.lastChapter,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });
  final Novel novel;
  final int? lastChapter;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lite = lumenTierOf(context, ref) != LumenTier.full;
    final total = novel.chapterCount;
    final frac = (lastChapter != null && total != null && total > 0)
        ? (lastChapter! / total).clamp(0.0, 1.0)
        : null;
    final aura = ref.watch(currentAuraProvider);
    return Semantics(
      selected: selecting ? selected : null,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: LumenGlass(
          radius: LumenRadius.sm,
          lite: lite,
          tint: aura.dominant,
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (_, box) => Stack(
                  children: [
                    BookCover(
                        slug: novel.slug,
                        title: novel.title,
                        width: box.maxWidth),
                    if (selecting)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Icon(
                          selected
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: selected ? aura.dominant : Colors.white70,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(novel.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12,
                      height: 1.25,
                      fontWeight: FontWeight.w500,
                      color: LumenColors.ink)),
              const Spacer(),
              if (frac != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(1),
                  child: LinearProgressIndicator(
                    value: frac,
                    minHeight: 2,
                    color: aura.dominant,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
