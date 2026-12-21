import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/chapter.dart';
import '../models/novel.dart';
import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/progress_providers.dart';
import '../router.dart';
import '../widgets/book_cover.dart';
import '../widgets/recap_chip.dart';
import 'aura_palette.dart';
import 'disintegrate.dart';
import 'flip_card.dart';
import 'glass.dart';
import 'lumen_fx.dart';
import 'lumen_settings.dart';
import 'lumen_tokens.dart';
import 'playback_pulse.dart';
import 'press_tilt.dart';
import 'soft_glow.dart';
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
            SliverToBoxAdapter(
                child: _Hero(novel: r.$1, position: r.$2, onOpen: onOpen)),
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
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 170),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 14,
                crossAxisSpacing: 12,
                childAspectRatio: 0.52,
              ),
              delegate: SliverChildBuilderDelegate(
                (_, i) => Disintegrate(
                  id: 'book:${books[i].slug}',
                  child: PressTilt(child: _Tile(
                  novel: books[i],
                  lastChapter: progress[books[i].slug]?.chapter,
                  selecting: selecting,
                  selected: selected.contains(books[i].slug),
                  onTap: () => onOpen(books[i]),
                  onLongPress: onSelect(books[i]),
                ))),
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
  const _Hero(
      {required this.novel, required this.position, required this.onOpen});
  final Novel novel;
  final ReadingPosition position;
  final void Function(Novel) onOpen;

  @override
  ConsumerState<_Hero> createState() => _HeroState();
}

class _HeroState extends ConsumerState<_Hero> with _TiltUser {
  bool _flipped = false;

  /// Resume was tapped and the chapter is still loading.
  bool _starting = false;

  void _flip() => setState(() => _flipped = !_flipped);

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
      lumenToggle(ref);
      return;
    }
    if (_starting) return;
    setState(() => _starting = true);
    final messenger = ScaffoldMessenger.of(context);
    coord
        .playChapterParagraph(
            novel: widget.novel, chapter: _chapter, paragraphIndex: _paragraph)
        .catchError((Object _) {
      messenger.showSnackBar(const SnackBar(
          content: Text("Couldn't load that chapter. "
              'Check your connection and try again.')));
    }).whenComplete(() {
      if (mounted) setState(() => _starting = false);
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
    final isPlaying = ref.watch(steadyNarratingProvider);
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
            // Tap the cover: open the book. Long-press: it turns over in 3D
            // to show the book's back.
            child: FlipCard(
              flipped: _flipped,
              front: Semantics(
                button: true,
                label: 'Open book',
                child: GestureDetector(
                  onTap: () => widget.onOpen(novel),
                  onLongPress: _flip,
                  child: SoftGlow(
                    color: aura.dominant.withValues(alpha: 0.32),
                    spread: 42,
                    offset: const Offset(0, 18),
                    child: BookCover(
                        slug: novel.slug, title: novel.title, width: 150),
                  ),
                ),
              ),
              back: GestureDetector(
                onTap: _flip,
                child: SizedBox(
                  width: 150,
                  height: 225,
                  child: LumenGlass(
                    radius: 8,
                    tint: aura.dominant,
                    blurBehind: false,
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(novel.author?.toUpperCase() ?? 'UNKNOWN AUTHOR',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: LumenText.label()),
                        const SizedBox(height: 6),
                        Expanded(
                          child: Text(
                            (novel.description?.trim().isNotEmpty ?? false)
                                ? novel.description!.trim()
                                : 'No description yet.',
                            overflow: TextOverflow.fade,
                            style: TextStyle(
                                fontSize: 11,
                                height: 1.4,
                                color: LumenColors.inkMid),
                          ),
                        ),
                        if (novel.chapterCount != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                                'CH ${widget.position.chapter} / ${novel.chapterCount}',
                                style: LumenText.label(aura.dominant)),
                          ),
                        Row(children: [
                          Expanded(
                            child: _BackButton(
                                label: 'Read', onTap: _openReader),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _BackButton(
                                label: 'Chapters',
                                onTap: () => widget.onOpen(novel)),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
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
                  if (_starting && !isLoaded)
                    const SizedBox.square(
                      dimension: 26,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  else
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
          if (!isLoaded) ...[
            const SizedBox(height: 10),
            RecapChip(
              novel: novel,
              resumeChapter: widget.position.chapter,
              resumeParagraph: _paragraph,
              lumen: true,
            ),
          ],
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

/// Cylinder carousel: covers stand on the rim of a rotating drum. Fling it
/// and it spins with momentum, then snaps a cover to the front.
class _OrbitState extends ConsumerState<_Orbit>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pos; // in items; wraps around
  StateController<String?>? _focus;
  int _front = 0;
  static const _itemPx = 95.0;

  @override
  void initState() {
    super.initState();
    _pos = AnimationController.unbounded(vsync: this)..addListener(_onMove);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _focus ??= ref.read(focusedBookSlugProvider.notifier);
  }

  @override
  void dispose() {
    _pos.dispose();
    // Hand the light back to whatever is playing.
    final f = _focus;
    if (f != null) Future.microtask(() => f.state = null);
    super.dispose();
  }

  int _wrap(int i) => i % widget.books.length;

  void _onMove() {
    final f = _wrap(_pos.value.round());
    if (f == _front) return;
    _front = f;
    if (ref.read(lumenSettingsProvider).haptics) LumenHaptics.tick();
    _focus?.state = widget.books[f].slug;
  }

  TickerFuture _snapTo(double target, double velocity) {
    return _pos.animateWith(SpringSimulation(
        LumenMotion.spring(LumenSpring.glide), _pos.value, target, velocity));
  }

  void _end(DragEndDetails d) {
    final v = -d.velocity.pixelsPerSecond.dx / _itemPx;
    // Momentum: coast as friction would, then land on the nearest cover.
    final coast = _pos.value + v * 0.35;
    _snapTo(coast.roundToDouble(), v);
  }

  void _tap(int i) {
    final cur = _pos.value;
    final n = widget.books.length;
    // Shortest way round to book i.
    var delta = (i - cur) % n;
    if (delta > n / 2) delta -= n;
    if (delta.abs() < 0.5) {
      widget.onOpen(widget.books[i]);
    } else {
      // One tap: the book spins to the front and opens on the way, without
      // waiting for the spring to settle. A drag meanwhile cancels it.
      final book = widget.books[i];
      _snapTo((cur + delta).roundToDouble(), 0);
      Future.delayed(const Duration(milliseconds: 160), () {
        if (mounted && _pos.isAnimating) widget.onOpen(book);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = lumenTierOf(context, ref) == LumenTier.still;
    final n = widget.books.length;
    return SizedBox(
      height: 210,
      child: LayoutBuilder(builder: (context, box) {
        final radius = box.maxWidth * 0.34;
        // Fixed spacing: with many books only the front five stand on the
        // drum (the rest wait behind), so it never turns into a wall.
        const step = 2 * math.pi / 9;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _pos.stop(),
          onHorizontalDragUpdate: (d) =>
              _pos.value -= d.delta.dx / _itemPx,
          onHorizontalDragEnd: _end,
          child: AnimatedBuilder(
            animation: _pos,
            builder: (context, _) {
              final items = <(double, Widget)>[];
              for (var i = 0; i < n; i++) {
                var d = (i - _pos.value) % n;
                if (d > n / 2) d -= n;
                if (d.abs() > 2.4) continue;
                final theta = d * step;
                final z = math.cos(theta);
                final x = math.sin(theta) * radius;
                final depth = (z + 1) / 2; // 0 back .. 1 front
                final cover = GestureDetector(
                  onTap: () => _tap(i),
                  child: BookCover(
                      slug: widget.books[i].slug,
                      title: widget.books[i].title,
                      width: 108),
                );
                items.add((
                  z,
                  Center(
                    child: reduced
                        ? Transform.translate(offset: Offset(x, 0), child: cover)
                        : Opacity(
                            opacity: (0.25 + 0.75 * depth).clamp(0.0, 1.0),
                            child: Transform(
                              alignment: Alignment.center,
                              transform: Matrix4.identity()
                                ..setEntry(3, 2, 0.0016)
                                ..translateByDouble(
                                    x, 0, -(1 - z) * radius * 0.9, 1)
                                ..rotateY(theta),
                              child: cover,
                            ),
                          ),
                  ),
                ));
              }
              items.sort((a, b) => a.$1.compareTo(b.$1));
              return Stack(children: [for (final it in items) it.$2]);
            },
          ),
        );
      }),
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
          blurBehind: false,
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

class _BackButton extends StatelessWidget {
  const _BackButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(LumenRadius.pill),
            border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            color: Colors.white.withValues(alpha: 0.06),
          ),
          child: Text(label,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: LumenColors.ink)),
        ),
      ),
    );
  }
}
