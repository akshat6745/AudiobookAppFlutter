import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/chapter.dart';
import '../models/downloaded_chapter.dart';
import '../models/novel.dart';
import '../providers/audio_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/download_providers.dart';
import '../providers/last_position_provider.dart';
import '../providers/progress_providers.dart';
import '../router.dart';
import '../services/chapter_api.dart';
import '../services/tts/hindi_voices.dart';
import '../services/novel_api.dart';
import '../theme/app_theme.dart';
import '../widgets/chapter_list/chapter_list_body.dart';
import '../widgets/chapter_list/continue_reading_card.dart';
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

  @override
  void initState() {
    super.initState();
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

  Future<void> _startDownload(Chapter chapter) async {
    // Hindi chapters are generated with the Hindi voice for both roles.
    final hindi = isMostlyDevanagari(chapter.chapterTitle);
    final narrator = hindi
        ? ref.read(hindiVoiceProvider)
        : ref.read(narratorVoiceProvider);
    final dialogue = hindi
        ? ref.read(hindiVoiceProvider)
        : ref.read(dialogueVoiceProvider);
    await ref
        .read(downloadsProvider.notifier)
        .startDownload(
          DownloadRequest(
            novelName: widget.novel.slug,
            chapterNumber: chapter.chapterNumber,
            narratorVoice: narrator,
            dialogueVoice: dialogue,
          ),
        );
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
    final lastChapter = ref.watch(
      progressProvider.select((m) => m[widget.novel.slug]),
    );
    // Only `.items` is read in this build — `isLoading`/`active` changing
    // (e.g. a different chapter's download progressing) shouldn't rebuild
    // the whole list.
    final downloadItems = ref.watch(downloadsProvider.select((s) => s.items));
    // Exact paragraph, but only when it belongs to the chapter the server
    // says was last read (the server value wins across devices).
    final savedPosition =
        ref.watch(lastPositionProvider.select((m) => m[widget.novel.slug]));
    final position =
        savedPosition?.chapter == lastChapter ? savedPosition : null;

    final chapters = _pageCache[_currentPage] ?? const <Chapter>[];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.novel.title),
        actions: [
          IconButton(
            tooltip: 'Refresh progress',
            icon: const Icon(Icons.refresh),
            onPressed: _onRefreshTapped,
          ),
          if (widget.novel.isOwner)
            PopupMenuButton<String>(
              tooltip: 'More options',
              onSelected: (v) {
                if (v == 'delete') _confirmAndDeleteNovel();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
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
      body: Stack(
        children: [
          Column(
            children: [
              if (lastChapter != null)
                ContinueReadingCard(
                  position: position,
                  chapterNumber: lastChapter,
                  chapterTitle: _resolveChapterTitle(lastChapter),
                  onTap: () {
                    final chapter =
                        _findChapter(lastChapter) ??
                        Chapter(
                          chapterNumber: lastChapter,
                          chapterTitle: 'Chapter $lastChapter',
                        );
                    _openReader(chapter, startParagraph: position?.paragraph);
                  },
                ),
              Expanded(
                child: ChapterListBody(
                  chapters: chapters,
                  isLoading: _isLoading,
                  error: _error,
                  lastChapter: lastChapter,
                  downloads: downloadItems,
                  scrollController: _scroll,
                  onRetry: () => _loadPage(_currentPage),
                  findDownload: (ch) => _findDownload(downloadItems, ch),
                  onPlay: (ch) => _openReader(ch),
                  onDownload: _startDownload,
                ),
              ),
              PaginationBar(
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
      ),
    );
  }
}
