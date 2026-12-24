import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chapter.dart';
import '../models/novel.dart';
import '../services/audio_handler.dart';
import '../services/chapter_api.dart';
import '../services/novel_api.dart';
import '../services/offline_content_service.dart';
import '../services/storage.dart';
import '../services/tts/hindi_voices.dart';
import '../widget/audiobook_home_widget.dart';
import '../services/tts/kokoro_voices.dart';
import '../services/tts/remote_tts_engine.dart';
import 'audio_providers.dart';
import 'book_voices_provider.dart';
import 'progress_providers.dart';
import 'sleep_timer_provider.dart';
import 'tts_engine_provider.dart';

/// Coordinates high-level playback operations: loading a chapter, playing
/// a paragraph, auto-advancing, and loading the next chapter on completion.
///
/// Equivalent of the RN app's AudioContext but without state masking — the
/// underlying handler's own stream is the source of truth for isPlaying /
/// processingState, and this coordinator only persists high-level state.
class PlaybackCoordinator {
  PlaybackCoordinator(this._ref) {
    _wireCallbacks();
    // Push widget updates whenever the player transitions play/pause —
    // catches MediaSession-driven changes that don't go through this class.
    _playbackSub = _handler.playbackState.listen(_onHandlerPlayback);
    _restoreSpeed();
  }

  final Ref _ref;
  StreamSubscription<PlaybackState>? _playbackSub;
  DateTime? _lastProgressRefreshAt;

  AudiobookHandler get _handler => _ref.read(audioHandlerProvider);

  void _wireCallbacks() {
    _handler.setCallbacks(
      AudiobookCallbacks(
        isFetchingChapter: () => _fetching == _loadSeq,
        onAutoAdvance: _onAutoAdvance,
        onRemoteNext: _onRemoteNext,
        onRemotePrevious: _onRemotePrevious,
        onRemoteStop: _onRemoteStop,
      ),
    );
  }

  void _onHandlerPlayback(PlaybackState ps) {
    if (_ref.read(audioStateProvider).isPlaying != ps.playing) {
      _ref.read(audioStateProvider.notifier).setIsPlaying(ps.playing);
    }
    _pushWidgetState();
    // A real pause (UI, notification, headset, interruption) — not the
    // brief paused state between paragraphs — pushes the position to the
    // server right away so another device resumes from here.
    if (!ps.playing && !_handler.wantsPlayback) {
      _ref.read(progressProvider.notifier).flush();
    }
    // Throttled progress refresh on play transitions — the user may have
    // listened on another device since we last fetched, so we want fresh
    // server state to surface in the chapter/novel list. Throttle to 30s
    // so background buffering events don't trigger a flood of requests.
    if (ps.playing) {
      final now = DateTime.now();
      final last = _lastProgressRefreshAt;
      if (last == null || now.difference(last) > const Duration(seconds: 30)) {
        _lastProgressRefreshAt = now;
        _ref.read(progressProvider.notifier).refresh();
      }
    }
  }

  void _pushWidgetState() {
    final s = _ref.read(audioStateProvider);
    final idx = s.currentIndex;
    final paragraph = (idx != null && idx < s.content.length)
        ? s.content[idx]
        : '';
    // Use the handler's playbackState as the source of truth for isPlaying —
    // audioStateProvider lags behind when media buttons (widget/notification)
    // trigger play/pause directly on the handler.
    final handlerPlaying =
        _handler.playbackState.valueOrNull?.playing ?? s.isPlaying;
    AudiobookHomeWidget.updateState(
      novelTitle: s.novel?.title ?? '',
      chapterTitle: s.chapter?.chapterTitle ?? '',
      paragraphText: paragraph,
      isPlaying: handlerPlaying,
      speed: s.playbackSpeed,
    );
  }

  bool _disposed = false;

  void dispose() {
    _disposed = true;
    _playbackSub?.cancel();
  }

  // ---- "Previously…" recap ----

  /// Where to pick up once the recap ends. Non-null only while a recap is
  /// loaded in place of a chapter.
  ({Novel novel, Chapter chapter, int paragraph})? _recapResume;

  /// The chapter number a recap is loaded under. Never a real chapter, so it
  /// is never mistaken for one (no offline files, no recorded audio, never
  /// written to progress).
  static const recapChapterNumber = 0;

  bool get isPlayingRecap => _recapResume != null;

  /// Narrates [lines] (the stored chapter summaries) with the current
  /// narrator, then loads [resumeChapter] and plays from [resumeParagraph]
  /// (app index). Progress is not touched until the real chapter plays.
  Future<void> playRecap({
    required Novel novel,
    required List<String> lines,
    required Chapter resumeChapter,
    required int resumeParagraph,
  }) async {
    if (lines.isEmpty) return;
    _loadSeq++; // a chapter still loading must not replace the recap
    await _handler.pauseForTransition();
    final recapChapter = Chapter(
      chapterNumber: recapChapterNumber,
      chapterTitle: 'Previously…',
    );
    _ref
        .read(audioStateProvider.notifier)
        .loadChapter(
            novel: novel, chapter: recapChapter, content: lines, startIndex: 0);
    _recapResume =
        (novel: novel, chapter: resumeChapter, paragraph: resumeParagraph);
    // A recap is always synthesized, never streamed from recorded chapter
    // audio: switch that off before the first paragraph is requested.
    _ref.read(savedAudioTargetProvider.notifier).set(
        slug: novel.slug, chapterNumber: recapChapterNumber, lines: lines);
    final cache = _ref.read(audioCacheProvider);
    await cache.setUseSavedAudio(false);
    await _applyBookVoices(novel.slug);
    cache.setContext(novel.slug, recapChapterNumber);
    _handler.setParagraphs(lines);
    await _handler.setMetadata(
      novelName: novel.title,
      chapterTitle: 'Previously…',
      artworkUri: novelApi.coverUrl(novel.slug),
    );
    _pushWidgetState();
    await playParagraph(0);
  }

  Future<void> _finishRecap() async {
    final r = _recapResume;
    if (r == null) return;
    await _continueWith(r.novel, r.chapter, paragraph: r.paragraph);
  }

  // ---- Chapter loading ----

  /// Load a chapter into the audio state. Used when starting playback for
  /// a chapter we aren't already playing (tap-to-play, auto-advance).
  ///
  /// Idempotent: if the chapter is already loaded with the same novel, this
  /// returns early without resetting `currentIndex` so an in-progress
  /// playback keeps its highlight.
  ///
  /// [startParagraph] is where playback will begin (here with [autoPlay], or
  /// by the caller); it is highlighted from the moment the chapter appears.
  ///
  /// Returns false when a newer load replaced this one while it was
  /// fetching: the last tap wins, whatever order the network answers in.
  /// Also when [stillWanted] says no by then; the old chapter stays loaded.
  Future<bool> loadChapter({
    required Novel novel,
    required Chapter chapter,
    List<String>? initialContent,
    bool autoPlay = false,
    int startParagraph = 0,
    bool Function()? stillWanted,
  }) async {
    final load = ++_loadSeq;
    var resolvedChapter = chapter;
    final current = _ref.read(audioStateProvider);
    final alreadyLoaded =
        current.novel?.slug == novel.slug &&
        current.chapter?.chapterNumber == chapter.chapterNumber &&
        current.content.isNotEmpty;

    List<String> prepared;
    if (alreadyLoaded) {
      _recapResume = null;
      prepared = current.content;
    } else {
      // Silence whatever is currently playing immediately — before resolving
      // content or touching the cache/handler — so a chapter switch can never
      // leave old audio audible while the new chapter loads. `pauseForTransition`
      // (not `pause` or `stop`) keeps the MediaSession and playback intent
      // alive; `setParagraphs` below is what actually starts the new session
      // (bumps the handler's generation).
      if (initialContent == null) _fetching = load;
      await _handler.pauseForTransition();

      final List<String> content;
      if (initialContent != null) {
        content = initialContent;
      } else {
        final ChapterContent resolved;
        try {
          resolved = await _resolveContent(novel, chapter);
        } catch (_) {
          // Replaced meanwhile: its failure concerns nobody any more.
          if (load != _loadSeq) return false;
          rethrow;
        } finally {
          if (_fetching == load) _fetching = null;
        }
        if (load != _loadSeq) return false;
        if (stillWanted != null && !stillWanted()) return false;
        content = resolved.content;
        // Callers that only know the chapter number (auto-advance, resume
        // from server progress) pass a "Chapter N" placeholder title; the
        // content response carries the real one. Without this the title
        // line is narrated as "Chapter 5: Chapter 5".
        final realTitle = resolved.chapterTitle?.trim() ?? '';
        if (realTitle.isNotEmpty) {
          resolvedChapter = Chapter(
            chapterNumber: chapter.chapterNumber,
            chapterTitle: realTitle,
            id: chapter.id,
            wordCount: chapter.wordCount,
          );
        }
      }
      chapter = resolvedChapter;
      // Client-side convention: content[0] is the chapter title.
      final titleLine = chapterTitleLine(
        chapter.chapterNumber,
        chapter.chapterTitle,
      );
      prepared = [titleLine, ...content];
      // A real chapter (tap elsewhere, Resume) ends a recap. Not earlier: if
      // it can't be loaded, the recap must still know where to resume.
      _recapResume = null;
      _ref
          .read(savedAudioTargetProvider.notifier)
          .set(
            slug: novel.slug,
            chapterNumber: chapter.chapterNumber,
            lines: content,
          );

      _ref
          .read(audioStateProvider.notifier)
          .loadChapter(
              novel: novel,
              chapter: chapter,
              content: prepared,
              startIndex: startParagraph);

      // Voice casting: switch to this book's remembered voices before any
      // audio is generated (after the audio state names the new novel, so
      // the voice listeners in main.dart file the change under this book).
      await _applyBookVoices(novel.slug);

      // Prepare cache + handler context.
      final cache = _ref.read(audioCacheProvider);
      cache.setContext(novel.slug, chapter.chapterNumber);
      _handler.setParagraphs(prepared);
      await _handler.setMetadata(
        novelName: novel.title,
        chapterTitle: titleLine,
        artworkUri: novelApi.coverUrl(novel.slug),
      );

      // Progress is written by playParagraph (with the exact paragraph),
      // which always follows a load.
    }

    _pushWidgetState();

    if (autoPlay && prepared.isNotEmpty) {
      await playParagraph(startParagraph);
    }
    return true;
  }

  int _loadSeq = 0;

  /// The load (see [_loadSeq]) whose text is being fetched right now.
  int? _fetching;

  /// For [loadChapter]: false once playback was paused after this call (the
  /// button, the sleep timer, headphones pulled out). A chapter chosen while
  /// paused is always wanted.
  bool Function() _unlessPaused() {
    final wasPlaying = _handler.wantsPlayback;
    return () => !wasPlaying || _handler.wantsPlayback;
  }

  /// Atomic "play this paragraph in this chapter" operation. Used by the
  /// reader screen so taps don't race with chapter loading — guarantees
  /// the audio state matches the user's intended chapter before playback
  /// starts. Pass `content` if the screen already has it loaded (avoids
  /// a redundant network round-trip).
  Future<void> playChapterParagraph({
    required Novel novel,
    required Chapter chapter,
    required int paragraphIndex,
    List<String>? content,
  }) async {
    final loaded = await loadChapter(
        novel: novel,
        chapter: chapter,
        initialContent: content,
        startParagraph: paragraphIndex,
        stillWanted: _unlessPaused());
    if (loaded) await playParagraph(paragraphIndex);
  }

  /// Applies the voices remembered for [slug], if any, and only when they
  /// belong to the engine that will actually synthesize (a Kokoro id sent to
  /// the online engine fails the request). Goes through
  /// `AudioCacheManager.updateVoices` so stale audio is invalidated.
  Future<void> _applyBookVoices(String slug) async {
    final voices = _ref.read(bookVoicesProvider.notifier);
    await voices.ready;
    final saved = _ref.read(bookVoicesProvider)[slug];
    if (saved == null) return;
    final engine = _ref.read(activeTtsEngineProvider).valueOrNull;
    if (engine == null) return;
    final isOnline = engine is RemoteTtsEngine;
    if (KokoroVoices.isKokoro(saved.narrator) == isOnline ||
        KokoroVoices.isKokoro(saved.dialogue) == isOnline) {
      return;
    }
    final narrator = _ref.read(narratorVoiceProvider.notifier);
    final dialogue = _ref.read(dialogueVoiceProvider.notifier);
    if (narrator.state == saved.narrator && dialogue.state == saved.dialogue) {
      return;
    }
    narrator.state = saved.narrator;
    dialogue.state = saved.dialogue;
    await _ref
        .read(audioCacheProvider)
        .updateVoices(saved.narrator, saved.dialogue);
  }

  Future<ChapterContent> _resolveContent(Novel novel, Chapter chapter) async {
    // Offline-first: try downloaded content before network.
    final offline = await offlineContentService.getOfflineChapterContent(
      novel.slug,
      chapter.chapterNumber,
    );
    if (offline != null) return offline;
    return chapterApi.getChapterContent(
      chapterNumber: chapter.chapterNumber,
      novelSlug: novel.slug,
    );
  }

  // ---- Playback ----

  Future<void> playParagraph(int index) async {
    final audio = _ref.read(audioStateProvider);
    if (index < 0 || index >= audio.content.length) return;

    _ref.read(audioStateProvider.notifier).setCurrentIndex(index);
    _ref.read(audioStateProvider.notifier).setIsLoading(true);

    final novel = audio.novel;
    final chapter = audio.chapter;
    if (novel != null && chapter != null && !isPlayingRecap) {
      // Server is the only store for position (throttled + serialized in
      // ProgressNotifier; flushed on pause/stop/background).
      _ref
          .read(progressProvider.notifier)
          .recordPosition(novel.slug, chapter.chapterNumber, index);
    }

    // AudiobookHandler.playParagraph silences any previous audio via
    // pauseForTransition() after atomically recording the new index/load
    // state, so _wantsPlayback stays true across auto-advance transitions.
    final ok = await _handler.playParagraph(
      paragraphIndex: index,
      paragraphText: audio.content[index],
    );

    _ref.read(audioStateProvider.notifier).setIsLoading(false);
    // A superseded call (e.g. a stuck load restarted by play) returns false
    // while the newer one is already playing — don't report "stopped".
    final live = _handler.playbackState.valueOrNull?.playing ?? false;
    _ref.read(audioStateProvider.notifier).setIsPlaying(ok || live);
    if (!ok && !live && _handler.lastLoadFailed) {
      _ref.read(playbackErrorProvider.notifier).state++;
    }
    _pushWidgetState();
  }

  /// Playback switched between recorded and generated audio: start the current
  /// paragraph again from the new source. Never starts a paused book.
  Future<void> onAudioSourceChanged() async {
    final index = _ref.read(audioStateProvider).currentIndex;
    if (index == null) return;
    if (!_handler.wantsPlayback && !_handler.lastLoadFailed) return;
    await playParagraph(index);
  }

  Future<void> toggle() async {
    await _handler.toggle();
    final playing =
        _handler.playbackState.valueOrNull?.playing ?? _handler.wantsPlayback;
    _ref.read(audioStateProvider.notifier).setIsPlaying(playing);
    _pushWidgetState();
  }

  /// Explicit pause (sleep timer expiry). Unlike [toggle], never resumes.
  Future<void> pause() async {
    await _handler.pause();
    _ref.read(audioStateProvider.notifier).setIsPlaying(false);
    _pushWidgetState();
    await _ref.read(progressProvider.notifier).flush();
  }

  /// Called after a server refresh when the app comes back to the
  /// foreground. If another device (e.g. the website) moved this novel's
  /// bookmark while we were away and we're not actively playing, the
  /// loaded session is stale: tear it down so the mini player disappears
  /// and "Continue listening" offers the server's checkpoint instead of
  /// resuming (and then re-uploading) the old spot.
  Future<void> dropSessionIfMovedElsewhere() async {
    final s = _ref.read(audioStateProvider);
    final novel = s.novel;
    if (novel == null || s.currentIndex == null) return;
    if (_handler.wantsPlayback) return; // actively listening here
    final progress = _ref.read(progressProvider.notifier);
    // Listened on offline: the position below is ours, nobody moved it.
    if (progress.hasUnsent(novel.slug)) return;
    final server = _ref.read(progressProvider)[novel.slug];
    final mine = progress.lastAckedFromThisDevice(novel.slug);
    if (server == null || mine == null) return;
    // The server still holds what this device last wrote → nobody else moved it.
    if (server.samePlace(mine)) return;
    // Same chapter with no paragraph from the server = a backend without
    // paragraph tracking (pre-migration), not a move elsewhere.
    if (server.paragraph == null && server.chapter == mine.chapter) return;
    await stop();
  }

  /// The listener has picked a speed since the app started.
  bool _speedChosen = false;

  Future<void> setSpeed(double speed) async {
    _speedChosen = true;
    await _applySpeed(speed);
    await Storage.setString(StorageKeys.playbackSpeed, '$speed');
  }

  Future<void> _applySpeed(double speed) async {
    await _handler.setSpeed(speed);
    if (_disposed) return;
    _ref.read(audioStateProvider.notifier).setSpeed(speed);
  }

  Future<void> _restoreSpeed() async {
    final saved = double.tryParse(
        await Storage.getString(StorageKeys.playbackSpeed) ?? '');
    if (saved == null || _speedChosen || _disposed) return;
    await _applySpeed(saved);
  }

  Future<void> playNext() async {
    final s = _ref.read(audioStateProvider);
    final idx = s.currentIndex;
    if (idx == null) return;
    final next = idx + 1;
    if (next >= s.content.length) {
      if (isPlayingRecap) return _finishRecap();
      await _loadAndPlayNextChapter();
    } else {
      await playParagraph(next);
    }
  }

  Future<void> playPrevious() async {
    final s = _ref.read(audioStateProvider);
    final idx = s.currentIndex;
    if (idx == null || idx <= 0) return;
    await playParagraph(idx - 1);
  }

  /// Fully stop playback and reset audio state. Clears the MediaSession,
  /// dismisses the notification (handled in [AudiobookHandler.stop]), and
  /// resets the UI-facing audio state so the mini-player and any
  /// paragraph highlights disappear.
  Future<void> stop({bool save = true}) async {
    _loadSeq++; // a chapter still loading must not start after this
    _recapResume = null;
    _ref.read(sleepTimerProvider.notifier).cancel();
    if (save) await _ref.read(progressProvider.notifier).flush();
    await _handler.stopFromCoordinator();
    _ref.read(audioStateProvider.notifier).reset();
    // Push an empty widget state so the home-screen widget shows nothing
    // playing instead of a stale paragraph.
    AudiobookHomeWidget.updateState(
      novelTitle: '',
      chapterTitle: '',
      paragraphText: '',
      isPlaying: false,
      speed: 1.0,
    );
  }

  // ---- Callbacks from handler ----

  Future<bool> _onAutoAdvance(int from, int to) async {
    final s = _ref.read(audioStateProvider);
    if (to >= s.content.length && isPlayingRecap) {
      await _finishRecap();
      return true;
    }
    if (to >= s.content.length) {
      // "End of chapter" sleep timer: stop at the boundary instead of
      // loading the next chapter. Only the natural auto-advance path checks
      // this — a manual / remote "next" still crosses chapters.
      if (_ref.read(sleepTimerProvider.notifier).consumeEndOfChapter()) {
        await pause();
        return true;
      }
      await _loadAndPlayNextChapter();
      return true;
    }
    await playParagraph(to);
    return true;
  }

  Future<void> _onRemoteNext() => playNext();
  Future<void> _onRemotePrevious() => playPrevious();
  Future<void> _onRemoteStop() => stop();

  Future<void> _loadAndPlayNextChapter() async {
    final s = _ref.read(audioStateProvider);
    final novel = s.novel;
    final chapter = s.chapter;
    if (novel == null || chapter == null) return;
    final number = chapter.chapterNumber + 1;
    final total = novel.chapterCount;
    await _continueWith(
      novel,
      Chapter(chapterNumber: number, chapterTitle: 'Chapter $number'),
      mayNotExist: total != null && number > total,
    );
  }

  /// Fetches and plays the chapter that follows what was playing. On failure
  /// playback stops, with a message unless [mayNotExist] (end of the book).
  Future<void> _continueWith(
    Novel novel,
    Chapter chapter, {
    int paragraph = 0,
    bool mayNotExist = false,
  }) async {
    _ref.read(audioStateProvider.notifier).setIsLoading(true);
    try {
      // Paused while it was being fetched (sleep timer, headphones pulled
      // out): stay at the end of what was playing. Play moves on from there.
      await loadChapter(
          novel: novel,
          chapter: chapter,
          autoPlay: true,
          startParagraph: paragraph,
          stillWanted: _unlessPaused());
    } catch (_) {
      await _handler.pause();
      _ref.read(audioStateProvider.notifier).setIsPlaying(false);
      if (!mayNotExist) _ref.read(playbackErrorProvider.notifier).state++;
    } finally {
      _ref.read(audioStateProvider.notifier).setIsLoading(false);
    }
  }
}

/// "Chapter 7", or the recap's title (a recap is not a numbered chapter).
String nowPlayingLabel(Chapter? c) {
  if (c == null) return '';
  return c.chapterNumber == PlaybackCoordinator.recapChapterNumber
      ? c.chapterTitle
      : 'Chapter ${c.chapterNumber}';
}

/// Counts paragraphs/chapters that could not be loaded; main.dart shows a
/// message on each change.
final playbackErrorProvider = StateProvider<int>((_) => 0);

final playbackCoordinatorProvider = Provider<PlaybackCoordinator>(
  (ref) {
    final playback = PlaybackCoordinator(ref);
    ref.onDispose(playback.dispose);
    return playback;
  },
);
