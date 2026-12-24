import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';


import '../lumen/aura_palette.dart';
import '../lumen/chapter_names.dart';
import '../lumen/lumen_dock.dart';
import '../lumen/lumen_settings.dart';
import '../lumen/lumen_tokens.dart';
import '../lumen/playback_pulse.dart';
import '../lumen/word_light.dart';
import '../models/chapter.dart';
import '../models/downloaded_chapter.dart';
import '../models/novel.dart';
import '../widgets/story_sheet.dart';
import '../providers/audio_providers.dart';
import '../providers/download_providers.dart';
import '../providers/playback_coordinator.dart';
import '../providers/passages_provider.dart';
import '../providers/progress_providers.dart';
import '../providers/reader_settings_provider.dart';
import '../providers/tts_engine_provider.dart';
import '../router.dart';
import '../services/chapter_api.dart';
import '../services/offline_content_service.dart';
import '../services/tts/hindi_voices.dart';
import '../theme/app_theme.dart';
import '../widgets/bottom_player_height.dart';
import '../widgets/global_mini_player.dart';
import '../widgets/passages.dart';
import '../widgets/scroll_to_list_item.dart';
import '../services/load_error.dart';

class ReaderScreen extends ConsumerStatefulWidget {
  const ReaderScreen({
    super.key,
    required this.novel,
    required this.chapter,
    this.startParagraph,
    this.chapters = const [],
  });
  final Novel novel;
  final Chapter chapter;
  final int? startParagraph;
  final List<Chapter> chapters;

  @override
  ConsumerState<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends ConsumerState<ReaderScreen> {
  final _scroll = ScrollController();

  /// The chapter being shown. Starts as the route's chapter and is replaced
  /// once content loads if that one only carried a "Chapter N" placeholder
  /// title (resume from server progress, downloads screen).
  late Chapter _chapter = widget.chapter;

  /// GlobalKeys are only needed for the paragraphs [Scrollable.ensureVisible]
  /// might target (auto-scroll / follow-mode), not for every paragraph the
  /// user has ever scrolled past — an unbounded map here grows for the life
  /// of the screen on a long chapter. [_pruneItemKeys] caps it to a window
  /// around whatever was most recently built.
  final _itemKeys = <int, GlobalKey>{};
  static const _maxItemKeys = 80;
  static const _itemKeyWindow = 40;
  bool _initialized = false;
  bool _autoScrolling = false;
  bool _followMode = false;

  /// Lumen focus field steps aside for a while after the reader scrolls by
  /// hand, so reading ahead isn't dimmed.
  DateTime? _userScrolledAt;
  List<Chapter> _localChapters = [];

  /// Chapter content for *this* screen only — independent of whatever the
  /// audio handler is currently playing. Decoupling the displayed content
  /// from `audioStateProvider.content` is what fixes the cross-chapter
  /// highlight bug: when the user navigates between chapters while a
  /// different chapter is still playing, this screen always shows the
  /// chapter it was opened with, never the playing chapter's text.
  /// Who speaks in each paragraph, by index into the chapter's text.
  Map<int, String> _speakers = const {};
  List<String> _displayContent = const [];
  bool _contentLoading = true;
  Object? _contentError;

  @override
  void initState() {
    super.initState();
    _armQuiet();
    // Opened to listen: stay with the voice until the reader scrolls away.
    _followMode =
        ref.read(lumenEnabledProvider) && widget.startParagraph != null;
    _localChapters = List.of(widget.chapters);
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
  }

  @override
  void dispose() {
    _quietTimer?.cancel();
    // Not during teardown: the dock listens and would rebuild.
    Future.microtask(() => lumenReaderQuiet.value = false);
    // Clear keys eagerly so any stale GlobalKey references can't be
    // resurrected by a late frame callback after navigation.
    _itemKeys.clear();
    _scroll.dispose();
    super.dispose();
  }

  String get _titleLine =>
      chapterTitleLine(_chapter.chapterNumber, _chapter.chapterTitle);

  Future<void> _init() async {
    if (_initialized) return;
    _initialized = true;
    // Load chapter list in the background so prev/next buttons activate even
    // when the reader is opened from the mini player or downloads screen.
    // Also when the list stops at this chapter: the chapter screen passes only
    // the pages it has loaded.
    if (_localChapters.isEmpty ||
        (_listIncomplete && _listedChapter(1) == null)) {
      unawaited(_loadChapterList());
    }

    await _loadDisplayContent();

    // Once content is loaded, optionally auto-scroll to the start paragraph.
    final start = widget.startParagraph;
    if (start != null && mounted) {
      // Let the page finish arriving first: jumping through a long chapter
      // lays out many paragraphs, which would stutter the transition.
      await _routeSettled();
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _scrollToActive(start);
    }
  }

  Future<void> _loadDisplayContent() async {
    try {
      // Offline-first lookup, falling back to the network. This is the same
      // logic the coordinator uses, kept local so the reader can render
      // without mutating audio state.
      final offline = await offlineContentService.getOfflineChapterContent(
        widget.novel.slug,
        _chapter.chapterNumber,
      );
      final loaded =
          offline ??
          await chapterApi.getChapterContent(
            chapterNumber: _chapter.chapterNumber,
            novelSlug: widget.novel.slug,
          );
      final raw = loaded.content;
      if (!mounted) return;
      final realTitle = loaded.chapterTitle?.trim() ?? '';
      if (realTitle.isNotEmpty && realTitle != _chapter.chapterTitle) {
        _chapter = Chapter(
          chapterNumber: _chapter.chapterNumber,
          chapterTitle: realTitle,
          id: _chapter.id,
          wordCount: _chapter.wordCount,
        );
      }
      // The target decides how the *playing* chapter gets its audio, so
      // reading another chapter must not move it. Playing this one will.
      final loadedNow = ref.read(audioStateProvider);
      if (loadedNow.chapter == null ||
          (loadedNow.novel?.slug == widget.novel.slug &&
              loadedNow.chapter?.chapterNumber == _chapter.chapterNumber)) {
        ref
            .read(savedAudioTargetProvider.notifier)
            .set(
              slug: widget.novel.slug,
              chapterNumber: _chapter.chapterNumber,
              lines: raw,
            );
      }
      setState(() {
        _displayContent = [_titleLine, ...raw];
        _speakers = loaded.speakers;
        _contentLoading = false;
        _contentError = null;
      });
      // Record progress as soon as the chapter is actually opened and
      // readable — not just when playback starts. Playing a paragraph
      // (`_playParagraph`) also calls this via `loadChapter`; both paths
      // converge on the same optimistic-update-then-persist notifier, so
      // this is a no-op duplicate rather than a conflicting write.
      unawaited(
        ref
            .read(progressProvider.notifier)
            .updateProgress(widget.novel.slug, _chapter.chapterNumber),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _contentLoading = false;
        _contentError = e;
      });
    }
  }

  /// Completes once this page's enter transition has finished.
  Future<void> _routeSettled() async {
    final anim = ModalRoute.of(context)?.animation;
    if (anim == null || anim.isCompleted) return;
    final done = Completer<void>();
    void check(AnimationStatus st) {
      if (st == AnimationStatus.completed && !done.isCompleted) done.complete();
    }

    anim.addStatusListener(check);
    await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    anim.removeStatusListener(check);
  }

  Future<void> _scrollToActive(int index) async {
    if (!_scroll.hasClients) return;
    _autoScrolling = true;
    try {
      await scrollToListItem(_scroll, _itemKeys, index);
    } finally {
      _autoScrolling = false;
    }
  }

  /// Evicts keys far from [builtIndex] once the map grows past
  /// [_maxItemKeys], so scrolling through a long chapter doesn't hold onto a
  /// GlobalKey per paragraph forever.
  void _pruneItemKeys(int builtIndex) {
    if (_itemKeys.length <= _maxItemKeys) return;
    _itemKeys.removeWhere((i, _) => (i - builtIndex).abs() > _itemKeyWindow);
  }

  bool _onUserScroll(ScrollStartNotification n) {
    // Real user drag → exit follow mode and interrupt any auto-scroll.
    if (n.dragDetails != null) {
      _userScrolledAt = DateTime.now();
      if (_autoScrolling && _scroll.hasClients) _scroll.jumpTo(_scroll.offset);
      _autoScrolling = false;
      if (_followMode) setState(() => _followMode = false);
    }
    return false;
  }

  /// True when the audio state's currently-loaded chapter matches the
  /// chapter this screen is displaying. Highlights, follow-mode scrolling,
  /// and the "now playing" indicator all gate on this so audio belonging
  /// to a different chapter never paints onto this screen.
  bool _isPlayingThisChapter(AudioState state) {
    return state.novel?.slug == widget.novel.slug &&
        state.chapter?.chapterNumber == _chapter.chapterNumber;
  }

  @override
  Widget build(BuildContext context) {
    // Narrowed to just the 3 scalars this screen actually renders from
    // AudioState — isPlaying/isLoading/content/playbackSpeed all change far
    // more often (e.g. 3x per paragraph turn, via setIsLoading/setIsPlaying)
    // than novel/chapter/currentIndex do, and previously every one of those
    // changes rebuilt this whole screen (including the paragraph ListView)
    // even though none of them affect what's rendered here.
    final novelSlug = ref.watch(
      audioStateProvider.select((s) => s.novel?.slug),
    );
    final chapterNumber = ref.watch(
      audioStateProvider.select((s) => s.chapter?.chapterNumber),
    );
    final currentIndex = ref.watch(
      audioStateProvider.select((s) => s.currentIndex),
    );
    final isThisChapter =
        novelSlug == widget.novel.slug &&
        chapterNumber == _chapter.chapterNumber;

    // Follow mode: auto-scroll to active paragraph whenever it changes,
    // but only while (a) the user has opted in via the AppBar button AND
    // (b) the audio state's chapter matches this screen — otherwise an
    // auto-advance in a different chapter would scroll our paragraphs.
    ref.listen<AudioState>(audioStateProvider, (prev, next) {
      if (!_followMode) return;
      if (!_isPlayingThisChapter(next)) return;
      if (prev?.currentIndex == next.currentIndex) return;
      final idx = next.currentIndex;
      if (idx == null) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToActive(idx);
      });
    });

    final hasPlaying = isThisChapter && currentIndex != null;

    ref.listen(steadyNarratingProvider, (_, listening) {
      if (listening) return _armQuiet();
      _quietTimer?.cancel();
      lumenReaderQuiet.value = false;
    });

    // Narrowed to just this chapter's own download record + active-transfer
    // flag — without this, any other chapter's download progressing (a
    // frequent update while a queue is running) rebuilt every open reader.
    final downloadInfo = ref.watch(
      downloadsProvider.select((s) {
        final record = _findDownload(s.items);
        return (record, s.active.containsKey(record?.downloadId));
      }),
    );
    final downloadRecord = downloadInfo.$1;
    final downloaded = downloadRecord?.status == DownloadStatusValue.completed;
    final downloading =
        downloadRecord?.status == DownloadStatusValue.pending ||
        downloadRecord?.status == DownloadStatusValue.processing ||
        downloadInfo.$2;

    final lumen = ref.watch(lumenEnabledProvider);
    return Scaffold(
      // The text runs under Lumen's bar, so it fills the space the buttons
      // leave.
      extendBodyBehindAppBar: lumen,
      appBar: lumen
          ? _lumenBar(hasPlaying ? currentIndex : null,
              downloaded: downloaded, downloading: downloading)
          : AppBar(
        titleSpacing: 0,
        bottom: _ReaderTitleBar(
          title: widget.novel.title,
          chapter: 'Chapter ${_chapter.chapterNumber}',
          textScaler: MediaQuery.textScalerOf(context),
        ),
        actions: [
          StoryButton(novel: widget.novel),
          _ChapterNavButton(
            icon: Icons.chevron_left,
            tooltip: 'Previous chapter',
            chapter: _adjacentChapter(-1),
            novel: widget.novel,
            allChapters: _localChapters,
            context: context,
          ),
          _ChapterNavButton(
            icon: Icons.chevron_right,
            tooltip: 'Next chapter',
            chapter: _adjacentChapter(1),
            novel: widget.novel,
            allChapters: _localChapters,
            context: context,
          ),
          if (hasPlaying)
            IconButton(
              tooltip: _followMode
                  ? 'Following playback (tap to stop)'
                  : 'Scroll to playing paragraph and follow',
              icon: Icon(
                _followMode ? Icons.my_location : Icons.location_searching,
                color: _followMode ? AppColors.primary : null,
              ),
              onPressed: () {
                // Guarded by `hasPlaying` above, which already required
                // `currentIndex != null` — Dart promotes it to non-null `int`
                // here since it's a final local.
                if (_followMode) {
                  setState(() => _followMode = false);
                } else {
                  setState(() => _followMode = true);
                  _scrollToActive(currentIndex);
                }
              },
            ),
          IconButton(
            tooltip: downloaded
                ? 'Downloaded for offline playback'
                : (downloading ? 'Downloading\u2026' : 'Download for offline'),
            icon: Icon(
              downloaded
                  ? Icons.check_circle
                  : (downloading ? Icons.downloading : Icons.download),
              color: downloaded
                  ? AppColors.success
                  : (downloading ? AppColors.accent : null),
            ),
            onPressed: downloaded || downloading ? null : _startDownload,
          ),
          IconButton(
            tooltip: 'Reading settings',
            onPressed: () => _showSettings(context),
            icon: const Icon(Icons.text_fields),
          ),
        ],
      ),
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _wake(),
        child: Stack(
        children: [
          Builder(
            builder: (context) => _buildBody(currentIndex, isThisChapter,
                top: lumen ? MediaQuery.paddingOf(context).top : 0),
          ),
          // The clock stays readable over the text.
          if (lumen)
            _StatusBarFade(inset: MediaQuery.viewPaddingOf(context).top),
          if (lumen && hasPlaying && !_followMode)
            ValueListenableBuilder<double>(
              // Just above the dock, whatever its height.
              valueListenable: bottomPlayerHeight,
              builder: (_, player, child) => Positioned(
                left: 0,
                right: 0,
                bottom: player + AppSpace.sm,
                child: child!,
              ),
              child: Center(
                child: ValueListenableBuilder<bool>(
                  valueListenable: lumenReaderQuiet,
                  builder: (_, quiet, chip) => IgnorePointer(
                    ignoring: quiet,
                    child: AnimatedOpacity(
                      opacity: quiet ? 0 : 1,
                      duration: const Duration(milliseconds: 260),
                      child: chip,
                    ),
                  ),
                  child: ActionChip(
                  avatar: const Icon(Icons.graphic_eq_rounded, size: 18),
                  label: const Text('Back to voice ↓'),
                  // Opaque: it floats over the book's text.
                  color: WidgetStatePropertyAll(
                      Theme.of(context).colorScheme.surface),
                  onPressed: () {
                    setState(() {
                      _followMode = true;
                      _userScrolledAt = null;
                    });
                    _scrollToActive(currentIndex);
                  },
                )),
              ),
            ),
          const Align(
            alignment: Alignment.bottomCenter,
            child: GlobalMiniPlayer(),
          ),
        ],
      )),
    );
  }

  /// Lumen's bar: follow, ask, text settings, and a menu for the rest. While
  /// you just listen the buttons slide away; the book and chapter stay.
  PreferredSizeWidget _lumenBar(
    int? playing, {
    required bool downloaded,
    required bool downloading,
  }) {
    final prev = _adjacentChapter(-1);
    final next = _adjacentChapter(1);
    final title = _ReaderTitleBar(
      title: widget.novel.title,
      chapter: ChapterName.of(_chapter).short,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final buttons = AppBar(
      primary: false, // the status bar's space is added below
      titleSpacing: 0,
      actions: [
        if (playing != null)
          IconButton(
            tooltip: _followMode
                ? 'Following playback (tap to stop)'
                : 'Scroll to playing paragraph and follow',
            icon: Icon(
              _followMode ? Icons.my_location : Icons.location_searching,
              color: _followMode ? ref.watch(currentAccentProvider) : null,
            ),
            onPressed: () {
              setState(() => _followMode = !_followMode);
              if (_followMode) _scrollToActive(playing);
            },
          ),
        StoryButton(novel: widget.novel),
        IconButton(
          tooltip: 'Reading settings',
          onPressed: () => _showSettings(context),
          icon: const Icon(Icons.text_fields),
        ),
        PopupMenuButton<VoidCallback>(
          tooltip: 'More options',
          onSelected: (run) => run(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: () => _openChapter(prev!),
              enabled: prev != null,
              child: const Text('Previous chapter'),
            ),
            PopupMenuItem(
              value: () => _openChapter(next!),
              enabled: next != null,
              child: const Text('Next chapter'),
            ),
            PopupMenuItem(
              value: _startDownload,
              enabled: !downloaded && !downloading,
              child: Text(downloaded
                  ? 'Downloaded'
                  : downloading
                      ? 'Downloading\u2026'
                      : 'Download chapter'),
            ),
          ],
        ),
      ],
    );
    final height = kToolbarHeight + title.preferredSize.height;
    final inset = MediaQuery.viewPaddingOf(context).top;
    return PreferredSize(
      preferredSize: Size.fromHeight(height),
      // Always the full height, so the text below doesn't shift when the
      // buttons go. The freed part is empty and lets touches through.
      child: SizedBox(
        height: inset + height,
        child: Align(
          alignment: Alignment.topCenter,
          child: Listener(
            onPointerDown: (_) => _wake(),
            child: Material(
              color: Theme.of(context).appBarTheme.backgroundColor ??
                  LumenColors.base,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(height: inset),
                  ValueListenableBuilder<bool>(
                    valueListenable: lumenReaderQuiet,
                    child: buttons,
                    builder: (_, quiet, child) => TweenAnimationBuilder<double>(
                      tween: Tween(end: quiet ? 0 : 1),
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: IgnorePointer(ignoring: quiet, child: child),
                      builder: (_, shown, child) => ClipRect(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          heightFactor: shown,
                          child: Opacity(opacity: shown, child: child),
                        ),
                      ),
                    ),
                  ),
                  title,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openChapter(Chapter c) => context.pushReplacement(
        '/reader',
        extra: ReaderArgs(
            novel: widget.novel, chapter: c, chapters: _localChapters),
      );

  // ---- Lumen: the top buttons step aside while you listen ----

  static const _quietAfter = Duration(seconds: 5);
  Timer? _quietTimer;

  /// The current touch brought the controls back, so it does nothing else.
  bool _touchWoke = false;

  void _wake() {
    _touchWoke = lumenReaderQuiet.value;
    lumenReaderQuiet.value = false;
    _armQuiet();
  }

  void _armQuiet() {
    _quietTimer?.cancel();
    if (!ref.read(lumenEnabledProvider)) return;
    _quietTimer = Timer(_quietAfter, () {
      if (!mounted) return;
      final listening = ref.read(steadyNarratingProvider) &&
          _isPlayingThisChapter(ref.read(audioStateProvider));
      if (!listening) return; // starting to listen arms it again
      // Never hide controls from a screen reader, or under another page.
      if (MediaQuery.accessibleNavigationOf(context)) return;
      final onTop = ModalRoute.of(context)?.isCurrent ?? true;
      if (!onTop || lumenPlayerCovering.value) return _armQuiet();
      lumenReaderQuiet.value = true;
    });
  }

  Widget _buildBody(int? currentIndex, bool isThisChapter,
      {required double top}) {
    if (_contentLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_contentError != null && _displayContent.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline,
                color: AppColors.accent,
                size: 32,
              ),
              const SizedBox(height: 12),
              Text(
                "Couldn't load this chapter.\n${loadErrorText(_contentError)}",
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () {
                  setState(() {
                    _contentLoading = true;
                    _contentError = null;
                  });
                  _loadDisplayContent();
                },
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    final settings = ref.watch(readerSettingsProvider);
    // Reader indexes of passages saved in this chapter (server-backed).
    final savedIndexes = ref.watch(
      passagesProvider(widget.novel.slug).select(
        (a) => {
          for (final p in a.valueOrNull ?? const [])
            if (p.chapterNumber == _chapter.chapterNumber) p.readerIndex,
        },
      ),
    );
    final family = settings.serif ? AppText.serifFamily : null;
    final fallback = settings.serif ? AppText.serifFallback : null;
    final lumen = ref.watch(lumenEnabledProvider);
    final narrating =
        lumen &&
        isThisChapter &&
        currentIndex != null &&
        // Steady: the split-second stop between paragraphs must not drop
        // focus mode and flash every paragraph back to full brightness.
        ref.watch(steadyNarratingProvider);
    final scrolled = _userScrolledAt;
    final focusOn =
        narrating &&
        (_followMode ||
            scrolled == null ||
            DateTime.now().difference(scrolled) > const Duration(seconds: 8));
    final accent =
        lumen ? ref.watch(currentAccentProvider) : AppColors.primary;
    // The book's own chapter title, instead of "Chapter 6: CHAPTER IV".
    final ownTitle = lumen ? ChapterName.of(_chapter).name : null;
    return NotificationListener<ScrollStartNotification>(
      onNotification: _onUserScroll,
      child: Center(
        // Comfortable measure on tablets / landscape: ~65–75 chars per line.
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              AppSpace.sm,
              top + AppSpace.lg,
              AppSpace.sm,
              140,
            ),
            itemCount: _displayContent.length + 1,
            itemBuilder: (_, index) {
              if (index == _displayContent.length) return _buildEndOfChapter();
              final key = _itemKeys.putIfAbsent(index, () => GlobalKey());
              _pruneItemKeys(index);
              // Highlight ONLY when the audio state belongs to this chapter
              // AND the active index matches — never paint another chapter's
              // playback onto this screen.
              final isActive = isThisChapter && currentIndex == index;
              final isTitle = index == 0;
              final isSaved = savedIndexes.contains(index);
              final textStyle = TextStyle(
                fontFamily: family,
                fontFamilyFallback: fallback,
                fontSize: isTitle ? settings.fontSize + 6 : settings.fontSize,
                fontWeight: isTitle ? FontWeight.w600 : FontWeight.normal,
                height: isTitle ? 1.3 : 1.65,
                // Focus field: everything but the voice recedes. Dimmed
                // through the text colour, not an Opacity/blur layer, so it
                // costs nothing per frame.
                color: lumen
                    ? focusOn && !isActive
                        ? LumenColors.dim
                        : isActive || isTitle
                            ? LumenColors.ink
                            : LumenColors.text
                    : isActive || isTitle
                        ? AppColors.textDark
                        : AppColors.textDark.withValues(alpha: 0.88),
              );
              final line = isTitle && ownTitle != null
                  ? ownTitle
                  : _displayContent[index];
              Widget text = isActive && narrating
                  ? WordLightText(
                      key: ValueKey('wl-${_chapter.chapterNumber}-$index'),
                      paragraphIndex: index,
                      text: line,
                      style: textStyle,
                    )
                  : Text(line, style: textStyle);
              final speaker = isTitle || !settings.speakerNames
                  ? null
                  : _speakers[index - 1];
              if (speaker != null) {
                text = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    text,
                    const SizedBox(height: 2),
                    Text(
                      speaker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: lumen ? LumenColors.dim : AppColors.textMuted,
                      ),
                    ),
                  ],
                );
              }
              return Semantics(
                key: key,
                button: true,
                hint:
                    'Double tap to listen from here. Long press for '
                    'save and share.',
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  margin: EdgeInsets.only(bottom: isTitle ? AppSpace.lg : 2),
                  decoration: BoxDecoration(
                    color: isActive && !lumen
                        ? AppColors.primary.withValues(alpha: 0.10)
                        : Colors.transparent,
                    borderRadius:
                        lumen ? null : BorderRadius.circular(AppSpace.sm),
                    border: Border(
                      left: BorderSide(
                        color: isActive
                            ? accent
                            : isSaved
                            ? (lumen ? LumenColors.muted : AppColors.primary)
                                  .withValues(alpha: 0.35)
                            : Colors.transparent,
                        width: lumen ? 2 : 3,
                      ),
                    ),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppSpace.sm),
                    onTap: () => _onParagraphTap(index),
                    onLongPress: isTitle
                        ? null
                        : () => showParagraphActions(
                            context,
                            novel: widget.novel,
                            chapter: _chapter,
                            readerIndex: index,
                            text: _displayContent[index],
                            onListen: () => _onParagraphTap(index),
                          ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.md,
                        vertical: AppSpace.sm,
                      ),
                      child: text,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  /// Closing card: what comes next, so finishing a chapter has a next step.
  Widget _buildEndOfChapter() {
    final next = _adjacentChapter(1);
    final nextName = next != null && ref.watch(lumenEnabledProvider)
        ? ChapterName.of(next)
        : null;
    final chaptersKnown = _localChapters.isNotEmpty;
    if (!chaptersKnown) return const SizedBox(height: AppSpace.xl);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.xxl,
        AppSpace.md,
        AppSpace.lg,
      ),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadius.card),
        clipBehavior: Clip.antiAlias,
        child: next == null
            ? Padding(
                padding: const EdgeInsets.all(AppSpace.xl),
                child: Column(
                  children: [
                    Icon(
                      Icons.auto_stories_rounded,
                      color: Theme.of(context).colorScheme.primary,
                      size: 32,
                    ),
                    const SizedBox(height: AppSpace.md),
                    Text(
                      'You\'ve reached the end of ${widget.novel.title}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              )
            : Semantics(
                button: true,
                child: InkWell(
                onTap: () => context.pushReplacement(
                  '/reader',
                  extra: ReaderArgs(
                    novel: widget.novel,
                    chapter: next,
                    chapters: _localChapters,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.lg),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('UP NEXT', style: AppText.overline),
                            const SizedBox(height: AppSpace.xs),
                            Text(
                              nextName?.short ??
                                  'Chapter ${next.chapterNumber}',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (nextName != null
                                ? nextName.name != nextName.short
                                : next.chapterTitle.isNotEmpty &&
                                      next.chapterTitle !=
                                          'Chapter ${next.chapterNumber}')
                              Text(
                                nextName?.title ?? next.chapterTitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppColors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.arrow_forward_rounded,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ],
                  ),
                ),
              )),
      ),
    );
  }

  Future<void> _onParagraphTap(int index) async {
    // This touch only brought the controls back.
    if (_touchWoke) return;
    if (ref.read(lumenEnabledProvider)) setState(() => _followMode = true);
    // Choosing a paragraph to hear puts you back with the voice: focus
    // mode shouldn't wait out the "recently scrolled" delay.
    if (_userScrolledAt != null) setState(() => _userScrolledAt = null);
    // Strip the prepended title line (index 0) before passing the
    // paragraph list to the coordinator — the coordinator re-adds the
    // title in `loadChapter`, matching the offline-audio off-by-one
    // mapping (paragraph 0 → title.mp3).
    final paragraphs = _displayContent.length > 1
        ? _displayContent.sublist(1)
        : <String>[];
    await ref
        .read(playbackCoordinatorProvider)
        .playChapterParagraph(
          novel: widget.novel,
          chapter: _chapter,
          paragraphIndex: index,
          content: paragraphs,
        );
    // Refresh server progress so the chapter list / novel list reflect
    // the latest cross-device state shortly after we kick off playback.
    if (mounted) {
      ref.read(progressProvider.notifier).refresh();
    }
  }

  Future<void> _loadChapterList() async {
    try {
      final first = await chapterApi.getChaptersList(widget.novel.slug);
      var all = List<Chapter>.of(first.chapters);
      if (first.totalPages > 1) {
        final rest = await Future.wait([
          for (var p = 2; p <= first.totalPages; p++)
            chapterApi.getChaptersList(widget.novel.slug, page: p),
        ]);
        for (final r in rest) {
          all.addAll(r.chapters);
        }
        all.sort((a, b) => a.chapterNumber.compareTo(b.chapterNumber));
      }
      if (mounted) setState(() => _localChapters = all);
    } catch (_) {}
  }

  int get _chapterCount => widget.novel.chapterCount ?? 0;

  bool get _listIncomplete => _localChapters.length < _chapterCount;

  Chapter? _adjacentChapter(int delta) {
    if (_localChapters.isEmpty) return null;
    final listed = _listedChapter(delta);
    if (listed != null || !_listIncomplete) return listed;
    // Beyond the loaded pages: the book's chapter count says it exists, and
    // its real title comes with its text.
    final number = _chapter.chapterNumber + delta;
    if (number < 1 || number > _chapterCount) return null;
    return Chapter(chapterNumber: number, chapterTitle: 'Chapter $number');
  }

  Chapter? _listedChapter(int delta) {
    final idx = _localChapters.indexWhere(
      (c) => c.chapterNumber == _chapter.chapterNumber,
    );
    if (idx == -1) return null;
    final target = idx + delta;
    if (target < 0 || target >= _localChapters.length) return null;
    return _localChapters[target];
  }

  DownloadedChapter? _findDownload(List<DownloadedChapter> list) {
    try {
      return list.firstWhere(
        (d) =>
            d.novelName == widget.novel.slug &&
            d.chapterNumber == _chapter.chapterNumber,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _startDownload() async {
    // Hindi chapters are generated with the Hindi voice for both roles.
    final hindi = isMostlyDevanagari(_chapter.chapterTitle);
    final narrator = hindi
        ? ref.read(hindiVoiceProvider)
        : ref.read(narratorVoiceProvider);
    final dialogue = hindi
        ? ref.read(hindiVoiceProvider)
        : ref.read(dialogueVoiceProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(downloadsProvider.notifier)
          .startDownload(
            DownloadRequest(
              novelName: widget.novel.slug,
              bookTitle: widget.novel.title,
              chapterNumber: _chapter.chapterNumber,
              narratorVoice: narrator,
              dialogueVoice: dialogue,
            ),
          );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            "Couldn't download this chapter. "
            'Check your connection and try again.',
          ),
        ),
      );
    }
  }

  void _showSettings(BuildContext context) {
    final handler = ref.read(audioHandlerProvider);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setModal) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Reading',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              Consumer(
                builder: (_, ref, __) {
                  final settings = ref.watch(readerSettingsProvider);
                  final notifier = ref.read(readerSettingsProvider.notifier);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Text('Text size'),
                          Expanded(
                            child: Slider(
                              min: ReaderSettings.minFont,
                              max: ReaderSettings.maxFont,
                              divisions:
                                  (ReaderSettings.maxFont -
                                          ReaderSettings.minFont)
                                      .toInt(),
                              value: settings.fontSize,
                              label: '${settings.fontSize.toInt()}',
                              onChanged: (v) => notifier.update(
                                settings.copyWith(fontSize: v),
                              ),
                            ),
                          ),
                        ],
                      ),
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: true, label: Text('Serif')),
                          ButtonSegment(value: false, label: Text('Sans')),
                        ],
                        selected: {settings.serif},
                        onSelectionChanged: (v) =>
                            notifier.update(settings.copyWith(serif: v.first)),
                      ),
                      const SizedBox(height: AppSpace.sm),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Speaker names'),
                        subtitle: const Text(
                          'Shows who is speaking under a paragraph. The names '
                          'come from AI and can be wrong. They may also give '
                          'away someone in disguise, or a full name the book '
                          'has not revealed yet.',
                          style: TextStyle(
                              fontSize: 13, color: AppColors.textMuted),
                        ),
                        value: settings.speakerNames,
                        onChanged: (v) => notifier
                            .update(settings.copyWith(speakerNames: v)),
                      ),
                    ],
                  );
                },
              ),
              const Divider(),
              const Text('Playback speed'),
              StreamBuilder<PlaybackState>(
                stream: handler.playbackState,
                builder: (_, snap) {
                  final current = snap.data?.speed ?? 1.0;
                  return Wrap(
                    spacing: 8,
                    children: [
                      for (final s in const [0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
                        ChoiceChip(
                          label: Text('${s}x'),
                          selected: (current - s).abs() < 0.01,
                          onSelected: (_) async {
                            await ref
                                .read(playbackCoordinatorProvider)
                                .setSpeed(s);
                          },
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Which book and chapter this is, on a line of its own: beside the icons
/// neither had room to be read.
class _StatusBarFade extends StatelessWidget {
  const _StatusBarFade({required this.inset});
  final double inset;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: IgnorePointer(
          child: Container(
            height: inset + 12,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  LumenColors.base,
                  LumenColors.base.withValues(alpha: 0.85),
                  LumenColors.base.withValues(alpha: 0),
                ],
                stops: const [0, 0.6, 1],
              ),
            ),
          ),
        ),
      );
}

class _ReaderTitleBar extends StatelessWidget implements PreferredSizeWidget {
  const _ReaderTitleBar({
    required this.title,
    required this.chapter,
    required this.textScaler,
  });

  final String title;
  final String chapter;
  final TextScaler textScaler;

  @override
  Size get preferredSize => Size.fromHeight(textScaler.scale(16) + 24);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: preferredSize.height,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    fontSize: 16, height: 1.25, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 16),
            Text(
              chapter,
              style: const TextStyle(
                  fontSize: 15, height: 1.25, color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChapterNavButton extends StatelessWidget {
  const _ChapterNavButton({
    required this.icon,
    required this.tooltip,
    required this.chapter,
    required this.novel,
    required this.allChapters,
    required this.context,
  });

  final IconData icon;
  final String tooltip;
  final Chapter? chapter;
  final Novel novel;
  final List<Chapter> allChapters;
  final BuildContext context;

  @override
  Widget build(BuildContext ctx) {
    return IconButton(
      tooltip: chapter != null
          ? '$tooltip: Ch ${chapter!.chapterNumber}'
          : tooltip,
      icon: Icon(icon, color: chapter != null ? null : Colors.white24),
      onPressed: chapter == null
          ? null
          : () => context.pushReplacement(
              '/reader',
              extra: ReaderArgs(
                novel: novel,
                chapter: chapter!,
                chapters: allChapters,
              ),
            ),
    );
  }
}
