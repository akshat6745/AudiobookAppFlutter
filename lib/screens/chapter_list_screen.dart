import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../lumen/chapter_names.dart';
import '../lumen/aura_palette.dart';
import '../lumen/lumen_backdrop.dart';
import '../lumen/lumen_settings.dart';
import 'package:go_router/go_router.dart';

import '../models/chapter.dart';
import '../models/downloaded_chapter.dart';
import '../models/novel.dart';
import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/download_providers.dart';
import '../providers/progress_providers.dart';
import '../router.dart';
import '../services/chapter_api.dart';
import '../services/tts/hindi_voices.dart';
import '../services/novel_api.dart';
import '../theme/app_theme.dart';
import '../widgets/chapter_list/chapter_list_body.dart';
import '../widgets/chapter_list/book_header.dart';
import '../widgets/bottom_player_height.dart';
import '../widgets/passages.dart';
import '../widgets/chapter_list/jump_to_page_dialog.dart';
import '../widgets/chapter_list/pagination_bar.dart';
import '../widgets/global_mini_player.dart';

/// Paginated list of chapters for a novel. Hosts a "Continue Reading"
/// card, the chapter list, and a [PaginationBar]; delegates rendering
/// of each section to widgets in `lib/widgets/chapter_list/`.
class ChapterListScreen extends ConsumerStatefulWidget {
  const ChapterListScreen({super.key, required this.novel});
  final Novel novel;

  @override
  ConsumerState<ChapterListScreen> createState() => _ChapterListScreenState();
}

class _ChapterListScreenState extends ConsumerState<ChapterListScreen> {
  /// Cached pages — `Map<page number, chapters on that page>`. Keeping
  /// this in memory means flipping back to a previously-viewed page is
  /// instant and we don't lose what we've already paid network cost for.
  final Map<int, List<Chapter>> _pageCache = {};

  /// Persists scroll offsets per-page so the user returns to where they
  /// were inside a page after going prev/next/jump and coming back.
  final Map<int, double> _scrollOffsetByPage = {};
  final ScrollController _scroll = ScrollController();

  int _currentPage = 1;
  int _totalPages = 1;
  bool _isLoading = false;
  Object? _error;

  /// Suppress the persistence listener during page transitions. Without
  /// this, the listener fires while the new page's ListView lays out
  /// (briefly reporting offset 0) and clobbers the saved offset before
  /// our restore frame callback runs.
  bool _suppressOffsetPersist = false;

  bool _downloadingNext = false;

  @override
  void initState() {
    super.initState();
    // After the page transition: loading the voice uses a lot of CPU.
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) ref.read(audioCacheProvider).warmUp();
    });
    _scroll.addListener(_persistScrollOffset);
    _loadPage(1);
    // Refresh server-side progress when entering this screen so the
    // "last read" badge / Continue Reading card reflect cross-device state.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(progressProvider.notifier).refreshNovel(widget.novel.slug);
    });
  }

  @override
  void dispose() {
    _scroll.removeListener(_persistScrollOffset);
    _scroll.dispose();
    super.dispose();
  }

  // ---- Pagination state ----

  void _persistScrollOffset() {
    if (_suppressOffsetPersist) return;
    if (!_scroll.hasClients) return;
    _scrollOffsetByPage[_currentPage] = _scroll.offset;
  }

  Future<void> _loadPage(int page) async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final cached = _pageCache[page];
      ChapterListResponse? resp;
      if (cached == null) {
        resp = await chapterApi.getChaptersList(widget.novel.slug, page: page);
        _pageCache[page] = resp.chapters;
      }

      if (!mounted) return;
      _suppressOffsetPersist = true;
      setState(() {
        _currentPage = page;
        if (resp != null) _totalPages = resp.totalPages;
        _isLoading = false;
      });

      // Restore the scroll offset we left this page at, after the new
      // ListView has had a chance to lay out its children.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          if (!mounted || !_scroll.hasClients) return;
          final saved = _scrollOffsetByPage[page] ?? 0.0;
          final clamped = saved.clamp(0.0, _scroll.position.maxScrollExtent);
          _scroll.jumpTo(clamped);
        } finally {
          _suppressOffsetPersist = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      _suppressOffsetPersist = false;
      setState(() {
        _isLoading = false;
        _error = e;
      });
    }
  }

  Future<void> _goToPage(int page) async {
    if (page < 1 || page > _totalPages) return;
    if (page == _currentPage) return;
    _persistScrollOffset();
    await _loadPage(page);
  }

  Future<void> _onJumpTapped() async {
    final result = await showJumpToPageDialog(
      context,
      currentPage: _currentPage,
      totalPages: _totalPages,
    );
    if (result != null) await _goToPage(result);
  }

  Future<void> _onRefreshTapped() async {
    await ref
        .read(progressProvider.notifier)
        .refreshNovel(widget.novel.slug, force: true);
    if (!mounted) return;
    // Drop the page cache so the chapter list itself re-fetches if the
    // backend has new chapters; preserve the current page index.
    setState(() {
      _pageCache.clear();
      _scrollOffsetByPage.clear();
    });
    await _loadPage(_currentPage);
  }

  // ---- Lookup helpers ----

  /// Aggregate every chapter we've fetched so far across all loaded
  /// pages. Passed to [ReaderScreen] so prev/next chapter buttons work
  /// even across page boundaries.
  List<Chapter> _allLoadedChapters() {
    final all = <Chapter>[
      for (final entry in _pageCache.entries) ...entry.value,
    ];
    all.sort((a, b) => a.chapterNumber.compareTo(b.chapterNumber));
    return all;
  }

  Chapter? _findChapter(int number) {
    for (final list in _pageCache.values) {
      for (final c in list) {
        if (c.chapterNumber == number) return c;
      }
    }
    return null;
  }

  String _resolveChapterTitle(int number) =>
      _findChapter(number)?.chapterTitle ?? 'Chapter $number';

  DownloadedChapter? _findDownload(List<DownloadedChapter> list, Chapter ch) {
    try {
      return list.firstWhere(
        (d) =>
            d.novelName == widget.novel.slug &&
            d.chapterNumber == ch.chapterNumber,
      );
    } catch (_) {
      return null;
    }
  }

  // ---- Navigation ----

  void _openReader(Chapter chapter, {int? startParagraph}) {
    context.push(
      '/reader',
      extra: ReaderArgs(
        novel: widget.novel,
        chapter: chapter,
        startParagraph: startParagraph,
        chapters: List.unmodifiable(_allLoadedChapters()),
      ),
    );
  }

  void _showPassages() => showSavedPassagesSheet(
        context,
        novel: widget.novel,
        onOpen: (p) => _openReader(
          _findChapter(p.chapterNumber) ??
              Chapter(
                  chapterNumber: p.chapterNumber,
                  chapterTitle: 'Chapter ${p.chapterNumber}'),
          startParagraph: p.readerIndex,
        ),
      );

  /// "chapter 4", or the title of a chapter without a number.
  String _resumeName(ReadingPosition pos) {
    final target = _listenTarget(pos).$1;
    // The chapter may be on a page of the list that isn't loaded.
    final name = ChapterName.of(
      ref.watch(chapterInfoProvider((widget.novel.slug, target.chapterNumber))) ??
          target,
    );
    return name.number != null ? 'chapter ${name.number}' : name.short;
  }

  Future<void> _startDownload(Chapter chapter) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(downloadsProvider.notifier)
          .startDownload(_downloadRequest(chapter));
    } catch (_) {
      messenger.showSnackBar(SnackBar(
        content: Text("Couldn't download chapter ${chapter.chapterNumber}. "
            'Check your connection and try again.'),
      ));
    }
  }

  DownloadRequest _downloadRequest(Chapter chapter) {
    // Hindi chapters are generated with the Hindi voice for both roles.
    final hindi = isMostlyDevanagari(chapter.chapterTitle);
    final narrator = hindi
        ? ref.read(hindiVoiceProvider)
        : ref.read(narratorVoiceProvider);
    final dialogue = hindi
        ? ref.read(hindiVoiceProvider)
        : ref.read(dialogueVoiceProvider);
    return DownloadRequest(
      novelName: widget.novel.slug,
      bookTitle: widget.novel.title,
      chapterNumber: chapter.chapterNumber,
      narratorVoice: narrator,
      dialogueVoice: dialogue,
    );
  }

  /// Where "Listen" starts: the server's position, else the first chapter.
  (Chapter, int) _listenTarget(ReadingPosition? pos) {
    if (pos != null) {
      final chapter = _findChapter(pos.chapter) ??
          Chapter(
              chapterNumber: pos.chapter,
              chapterTitle: 'Chapter ${pos.chapter}');
      return (chapter, pos.paragraph ?? 0);
    }
    final all = _allLoadedChapters();
    final first = all.isNotEmpty
        ? all.first
        : const Chapter(chapterNumber: 1, chapterTitle: 'Chapter 1');
    return (first, 0);
  }

  /// Read-along: open the text at the position and start the voice there.
  Future<void> _listen(ReadingPosition? pos) {
    final (chapter, paragraph) = _listenTarget(pos);
    return _playFrom(chapter, paragraph);
  }

  /// A chapter's play button: from its start, or from the saved paragraph
  /// when it is the chapter being read.
  Future<void> _playChapter(Chapter chapter, ReadingPosition? pos) => _playFrom(
      chapter,
      pos?.chapter == chapter.chapterNumber ? pos?.paragraph ?? 0 : 0);

  Future<void> _playFrom(Chapter chapter, int paragraph) async {
    _openReader(chapter, startParagraph: paragraph);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(playbackCoordinatorProvider).playChapterParagraph(
            novel: widget.novel,
            chapter: chapter,
            paragraphIndex: paragraph,
          );
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
        content: Text("Couldn't start playback. Check your connection."),
      ));
    }
  }

  /// Downloads up to five chapters from the current one onward that aren't
  /// already on the phone.
  Future<void> _downloadNext(ReadingPosition? pos) async {
    if (_downloadingNext) return;
    final start = _listenTarget(pos).$1.chapterNumber;
    final total = widget.novel.chapterCount;
    final have = {
      for (final d in ref.read(downloadsProvider).items)
        if (d.novelName == widget.novel.slug &&
            d.status != DownloadStatusValue.error)
          d.chapterNumber,
    };
    final targets = <int>[];
    for (var n = start; targets.length < 5; n++) {
      if (total != null && n > total) break;
      if (n > start + 50) break; // safety: don't scan forever
      if (!have.contains(n)) targets.add(n);
    }
    final messenger = ScaffoldMessenger.of(context);
    if (targets.isEmpty) {
      messenger.showSnackBar(const SnackBar(
          content: Text('The next chapters are already downloaded.')));
      return;
    }
    setState(() => _downloadingNext = true);
    final failed = await ref.read(downloadsProvider.notifier).downloadAll([
      for (final n in targets)
        _downloadRequest(_findChapter(n) ??
            Chapter(chapterNumber: n, chapterTitle: 'Chapter $n')),
    ]);
    if (!mounted) return;
    setState(() => _downloadingNext = false);
    final ok = targets.length - failed;
    messenger.showSnackBar(SnackBar(
      content: Text(failed == 0
          ? 'Downloaded chapters ${targets.first}–${targets.last}.'
          : 'Downloaded $ok of ${targets.length}. Try again for the rest.'),
    ));
  }

  // ---- Build ----

  /// Owner-only, behind the app bar's overflow menu plus a confirmation
  /// dialog so a novel can't be deleted by an accidental tap. Pops back to
  /// the library with `true` so it refreshes.
  Future<void> _confirmAndDeleteNovel() async {
    final novel = widget.novel;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete novel?'),
        content: Text(
          '"${novel.title}" will be removed from your library. '
          'This only deletes the copy you uploaded and can\'t be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    String? error;
    try {
      if (!await novelApi.deleteNovel(novel.slug)) error = '';
    } on DioException catch (e) {
      final data = e.response?.data;
      error = data is Map ? (data['detail'] as String? ?? '') : '';
    } catch (_) {
      error = '';
    }
    if (!mounted) return;
    if (error != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            error.isNotEmpty ? error : 'Could not delete "${novel.title}".',
          ),
        ),
      );
      return;
    }

    // Don't keep narrating a novel that no longer exists.
    if (ref.read(audioStateProvider).novel?.slug == novel.slug) {
      await ref.read(playbackCoordinatorProvider).stop();
    }
    ref.read(progressProvider.notifier).refresh(force: true);
    messenger.showSnackBar(
      SnackBar(content: Text('Deleted "${novel.title}".')),
    );
    if (mounted) context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    // Narrowed to this novel's own entry — progressProvider is a global
    // map across every novel, so without this any *other* novel's progress
    // update (e.g. from a background refresh while this screen happens to
    // be open) rebuilt this whole chapter list.
    final position = ref.watch(
      progressProvider.select((m) => m[widget.novel.slug]),
    );
    final lumen = ref.watch(lumenEnabledProvider);
    // Only `.items` is read in this build — `isLoading`/`active` changing
    // (e.g. a different chapter's download progressing) shouldn't rebuild
    // the whole list.
    final downloadItems = ref.watch(downloadsProvider.select((s) => s.items));

    final page = Scaffold(
      backgroundColor: lumen ? Colors.transparent : null,
      appBar: AppBar(
        backgroundColor: lumen ? Colors.transparent : null,
        // The header carries the title; keep the bar quiet.
        title: const SizedBox.shrink(),
        actions: [
          if (!lumen)
            IconButton(
              tooltip: 'Refresh progress',
              icon: const Icon(Icons.refresh),
              onPressed: _onRefreshTapped,
            ),
          if (lumen || widget.novel.isOwner)
            PopupMenuButton<String>(
              tooltip: 'More options',
              onSelected: (v) {
                if (v == 'delete') _confirmAndDeleteNovel();
                if (v == 'refresh') _onRefreshTapped();
                if (v == 'passages') _showPassages();
              },
              itemBuilder: (_) => [
                if (lumen) ...const [
                  PopupMenuItem(
                      value: 'passages', child: Text('Saved passages')),
                  PopupMenuItem(
                      value: 'refresh', child: Text('Refresh progress')),
                ],
                if (widget.novel.isOwner) const PopupMenuItem(
                  value: 'delete',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.delete_outline, color: AppColors.error),
                    title: Text(
                      'Delete novel',
                      style: TextStyle(color: AppColors.error),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: ValueListenableBuilder<double>(
        // The page bar already sits above the player.
        valueListenable: bottomPlayerHeight,
        builder: (context, player, _) =>
            _body(position, downloadItems,
                bottomPadding: _totalPages > 1
                    ? 8
                    : 8 +
                        (player > 0
                            ? player
                            : MediaQuery.paddingOf(context).bottom)),
      ),
    );
    if (!lumen) return page;
    return LumenBackdrop(
      accent: ref.watch(accentForSlugProvider(widget.novel.slug)),
      child: page,
    );
  }

  Widget _body(ReadingPosition? position,
      List<DownloadedChapter> downloadItems,
      {required double bottomPadding}) {
    final lastChapter = position?.chapter;
    final chapters = _pageCache[_currentPage] ?? const <Chapter>[];
    return Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: ChapterListBody(
                  slug: widget.novel.slug,
                  bottomPadding: bottomPadding,
                  chapters: chapters,
                  isLoading: _isLoading,
                  error: _error,
                  lastChapter: lastChapter,
                  downloads: downloadItems,
                  scrollController: _scroll,
                  onRetry: () => _loadPage(_currentPage),
                  findDownload: (ch) => _findDownload(downloadItems, ch),
                  onOpen: (ch) => _openReader(ch),
                  onPlay: (ch) => _playChapter(ch, position),
                  onDownload: _startDownload,
                  header: BookHeader(
                    novel: widget.novel,
                    position: position,
                    resumeLabel: () {
                      final (ch, para) = _listenTarget(position);
                      final title = _resolveChapterTitle(ch.chapterNumber);
                      // A title that is itself a "Chapter N" heading (the
                      // book's own numbering, which differs from the app's
                      // section number) only adds confusion here.
                      final base = RegExp(r'^\s*chapter\b',
                                  caseSensitive: false)
                              .hasMatch(title)
                          ? 'Chapter ${ch.chapterNumber}'
                          : 'Chapter ${ch.chapterNumber} · $title';
                      return para > 0 ? '$base · paragraph $para' : base;
                    }(),
                    lumenAction: position == null
                        ? 'Start listening'
                        : 'Resume ${_resumeName(position)}',
                    onListen: () => _listen(position),
                    onDownloadNext: () => _downloadNext(position),
                    downloadingNext: _downloadingNext,
                    onShowPassages: _showPassages,
                  ),
                ),
              ),
              if (_totalPages > 1) PaginationBar(
                currentPage: _currentPage,
                totalPages: _totalPages,
                isLoading: _isLoading,
                onPrev: _currentPage > 1
                    ? () => _goToPage(_currentPage - 1)
                    : null,
                onNext: _currentPage < _totalPages
                    ? () => _goToPage(_currentPage + 1)
                    : null,
                onJump: _totalPages > 1 ? _onJumpTapped : null,
              ),
            ],
          ),
          const Align(
            alignment: Alignment.bottomCenter,
            child: GlobalMiniPlayer(),
          ),
        ],
      );
  }
}
