import 'dart:async';
import 'dart:convert' show base64Encode;
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/paragraph_audio.dart';
import 'offline_content_service.dart';
import 'saved_chapter_audio.dart';
import 'tts/hindi_voices.dart';
import 'tts/remote_tts_engine.dart';
import 'tts/speech_pieces.dart';
import 'tts/tts_engine.dart';

/// Cache key: (novel slug, chapter number, paragraph index). Using the full
/// triple — not just the paragraph index — is what makes chapter switches
/// safe: paragraph 10 of chapter 5 and paragraph 10 of chapter 6 are
/// structurally different keys and can never collide, no matter what order
/// their loads/preloads/evictions happen to finish in.
typedef _CacheKey = (String novel, int chapter, int index);

/// Thrown to reject an awaiter of an in-flight load when the playback
/// session changes (chapter switch, voice change, engine swap) before the
/// load finishes. Callers treat this the same as "no audio yet" — they
/// never see stale data.
class _StaleSessionException implements Exception {
  @override
  String toString() =>
      'AudioCacheManager: session changed before this request completed';
}

/// In-memory + on-disk cache for paragraph audio.
///
/// Port of the React Native `AudioCacheManager` with:
///   * Ultra-priority immediate-next preload
///   * Character threshold accumulator (independent of playback speed —
///     the player applies speed, not the cache)
///   * rolling eviction: 5 paragraphs behind, the character window ahead
///   * Offline-first lookup
///
/// ## Session safety
/// Every entry is keyed by `(novel, chapter, paragraphIndex)`, and every
/// context change ([setContext] with a new novel/chapter, [updateVoices],
/// [updateEngine]) bumps an internal generation counter. Any async load that
/// was in flight when the generation changed discards its result instead of
/// writing it into the cache — this is what prevents audio generated for a
/// previous chapter (or previous voice/engine) from ever being served under
/// a new one, even if that old request finishes late.
class AudioCacheManager {
  final Map<_CacheKey, ParagraphAudioData> _cache = {};
  final Map<_CacheKey, Completer<void>> _activeRequests = {};
  String _narratorVoice;
  String _dialogueVoice;
  String _hindiVoice = kDefaultHindiVoice;
  final AudioCacheConfig _config;

  String? _currentNovelName;
  int? _currentChapterNumber;

  /// Bumped by [setContext] (chapter switch), [updateVoices], and
  /// [updateEngine] — the current playback session's identity. Async work
  /// captures this on entry and checks it again before mutating shared
  /// state; a mismatch means "this result belongs to a session that no
  /// longer exists" and is discarded.
  int _generation = 0;

  _OfflineBundle? _offlineCache;

  TtsEngine _engine;

  /// Hindi paragraphs always use the online engine (the on-device Kokoro
  /// model is English-only). Created lazily, only when the active engine
  /// isn't already the remote one; injectable for tests.
  TtsEngine? _hindiEngine;
  bool _useSavedAudio = false;
  final SavedChapterAudio _savedAudio;

  // Preload pump: keep _preloadChars characters of upcoming
  // audio (paragraphs after _preloadAnchor, not counting it) ready or generating.
  int _preloadAnchor = -1;
  List<String> _preloadParagraphs = const [];
  Timer? _preloadTimer;

  int get _preloadChars => _engine.isOnDevice
      ? min(_config.onDevicePreloadCharacters, _config.preloadCharacterThreshold)
      : _config.preloadCharacterThreshold;
  int get _maxPreloads =>
      _engine.isOnDevice ? 1 : _config.maxConcurrentPreloads;

  /// Failed loads in a row, and the pending retry. While a retry is pending
  /// the pump stays idle: a dead server fails in milliseconds, and retrying
  /// at once would spin the CPU and radio for as long as it stays down.
  int _loadFailures = 0;
  Timer? _retryTimer;

  bool _playbackActive = true;
  Timer? _pauseTimer;

  /// Whether the listener wants audio. Paused: the on-device engine stops
  /// generating and failed preloads aren't retried.
  void setPlaybackActive(bool active) {
    if (_playbackActive == active) return;
    _playbackActive = active;
    _pauseTimer?.cancel();
    if (!active && _engine.isOnDevice) {
      // A long paragraph can take over a minute of full CPU. Drop it unless
      // this turns out to be a quick pause; it is generated again on play.
      _pauseTimer = Timer(_config.onDevicePauseGrace, _engine.cancelPending);
    }
    if (active) {
      _clearFailures();
      _pumpPreload();
    }
  }

  /// Playback stopped: drop queued and running work. Finished audio stays.
  void cancelPendingWork() => _startNewSession();

  void _clearFailures() {
    _loadFailures = 0;
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void _onLoadFailed() {
    _loadFailures++;
    final wait = _config.preloadRetryBase * (1 << min(_loadFailures - 1, 5));
    _retryTimer?.cancel();
    _retryTimer = Timer(
      wait > const Duration(minutes: 1) ? const Duration(minutes: 1) : wait,
      () {
        _retryTimer = null;
        _pumpPreload();
      },
    );
  }

  /// Optional override for the audio cache directory. When provided the
  /// manager writes WAV/MP3 files here instead of the platform temp dir.
  /// Used by unit tests to avoid platform-channel calls.
  final Directory? _cacheDirOverride;

  AudioCacheManager({
    required String narratorVoice,
    required String dialogueVoice,
    AudioCacheConfig config = const AudioCacheConfig(),
    TtsEngine? engine,
    TtsEngine? hindiEngine,
    Directory? cacheDirOverride,
    SavedChapterAudio? savedAudio,
  })  : _narratorVoice = narratorVoice,
        _dialogueVoice = dialogueVoice,
        _engine = engine ?? RemoteTtsEngine(),
        _hindiEngine = hindiEngine,
        _savedAudio = savedAudio ?? SavedChapterAudio(),
        _config = config,
        _cacheDirOverride = cacheDirOverride;

  // ---- Public API ----

  /// Switch the active novel/chapter. When it actually changes, this starts
  /// a new playback session: the generation counter is bumped, the preload
  /// timer and buffer are reset, and any request still in flight for the
  /// old chapter is failed so its awaiter bails out immediately instead of
  /// resolving into (or blocking on) stale state. This happens synchronously
  /// — the reset is atomic with respect to any caller of [getAudio].
  void setContext(String novelName, int chapterNumber) {
    final isNew = novelName != _currentNovelName ||
        chapterNumber != _currentChapterNumber;
    _currentNovelName = novelName;
    _currentChapterNumber = chapterNumber;
    if (isNew) {
      _offlineCache = null;
      _startNewSession();
    }
  }

  /// Update voices. Clears the cache when voices actually change.
  Future<void> updateVoices(String narrator, String dialogue) async {
    if (_narratorVoice == narrator && _dialogueVoice == dialogue) return;
    _narratorVoice = narrator;
    _dialogueVoice = dialogue;
    await clearCache();
  }

  /// Update the Hindi voice. Clears the cache when it actually changes.
  Future<void> updateHindiVoice(String voice) async {
    if (_hindiVoice == voice) return;
    _hindiVoice = voice;
    await clearCache();
  }

  /// Play stored R2 Opus for this chapter instead of synthesizing.
  /// Clears cached clips when the source changes so a paragraph is not
  /// replayed from the other engine.
  Future<void> setUseSavedAudio(bool enabled) async {
    if (_useSavedAudio == enabled) return;
    _useSavedAudio = enabled;
    await clearCache();
  }

  /// Swap the TTS engine (remote ↔ on-device Kokoro). Releases the previous
  /// engine's resources (e.g. the sherpa worker isolate + loaded model) and
  /// clears cached audio when the engine kind changes, because the cached
  /// format differs (mp3 for remote, wav for on-device).
  Future<void> updateEngine(TtsEngine engine) async {
    final old = _engine;
    if (identical(old, engine)) return;
    final sameKind = old.runtimeType == engine.runtimeType;
    _engine = engine;
    await old.dispose();
    if (!sameKind) {
      await clearCache();
    }
  }

  bool isAudioReady(int index) {
    final cached = _cache[_keyFor(index)];
    return cached != null && cached.isValid;
  }

  /// Get audio for a paragraph, awaiting its availability.
  /// Triggers preload as a side effect.
  Future<ParagraphAudioData?> getAudio({
    required int paragraphIndex,
    required String paragraphText,
    required List<String> allParagraphs,
    bool fresh = false,
  }) async {
    final key = _keyFor(paragraphIndex);

    final cached = _cache[key];
    if (cached != null && cached.isValid && cached.paragraphText == paragraphText) {
      _triggerPreload(paragraphIndex, allParagraphs);
      return cached;
    }

    if (_speaksOnDevice(paragraphText)) {
      return _getAsSpoken(key, paragraphIndex, paragraphText, allParagraphs);
    }

    final inFlight = _activeRequests[key];
    if (inFlight != null && !fresh) {
      try {
        // No time limit: a frozen request is cancelled by its stall
        // watchdog, which fails this future and falls through below.
        await inFlight.future;
        final loaded = _cache[key];
        if (loaded != null &&
            loaded.isValid &&
            loaded.paragraphText == paragraphText) {
          _triggerPreload(paragraphIndex, allParagraphs);
          return loaded;
        }
      } catch (_) {
        // Stale session or load failure — fall through to a fresh load.
      }
    }

    final data = await _loadAudioForParagraph(
      paragraphIndex,
      paragraphText,
      replaceInFlight: true,
    );
    if (data != null && data.isValid) {
      _triggerPreload(paragraphIndex, allParagraphs);
    }
    return data;
  }

  bool _speaksOnDevice(String text) =>
      !kIsWeb &&
      _engine.isOnDevice &&
      !_useSavedAudio &&
      !isMostlyDevanagari(text);

  /// A book was opened, so listening may start any moment.
  void warmUp() => _engine.warmUp();

  /// How fast the player runs: faster needs a longer head start.
  double playbackSpeed = 1;

  /// Time the on-device voice takes per character, from its latest parts.
  double _genMsPerChar = 0;

  /// On-device: returns as soon as enough of the paragraph exists to play
  /// through to its end; the rest keeps arriving in [ParagraphAudioData.parts].
  Future<ParagraphAudioData?> _getAsSpoken(_CacheKey key, int index,
      String text, List<String> allParagraphs) async {
    final gen = _generation;
    // A preload already running for it may be cancelled under us (a pause a
    // moment ago): then ask once more.
    var joined = _activeRequests.containsKey(key);
    while (true) {
      if (!_activeRequests.containsKey(key)) {
        // The listener is waiting for this paragraph: work for any other one
        // would only hold it up (the engine runs one at a time).
        if (_activeRequests.isNotEmpty) {
          _preloadAnchor = -1; // set again once this paragraph is ready
          _engine.cancelPending();
        }
        unawaited(_loadAudioForParagraph(index, text));
      }
      final entry = _cache[key];
      if (entry == null) return null;
      final playable = await _untilPlayable(entry);
      if (gen != _generation) return null;
      if (playable) {
        _triggerPreload(index, allParagraphs);
        return entry;
      }
      // Paused meanwhile: starting it again would keep the CPU busy for
      // audio nobody wants. Play asks for it afresh.
      if (!joined || !_playbackActive) return null;
      joined = false;
    }
  }

  Duration? _startDelay(ParagraphAudioData e) {
    if (e.parts.isEmpty) return null;
    final chars = e.parts.fold(0, (n, p) => n + p.chars);
    return speechStartDelay(
      readyMs: e.partsMs,
      remaining: e.partsLeft,
      genMsPerChar: _genMsPerChar,
      audioMsPerChar: chars == 0 ? 0 : e.partsMs / chars,
      speed: playbackSpeed,
    );
  }

  /// Completes when [e] can play through (true) or its loading ended (false
  /// unless it is whole).
  Future<bool> _untilPlayable(ParagraphAudioData e) async {
    final done = Completer<bool>();
    Timer? start;
    void check() {
      if (done.isCompleted) return;
      start?.cancel();
      if (!e.isLoading) return done.complete(e.isValid);
      final wait = _startDelay(e);
      if (wait == null) return;
      if (wait == Duration.zero) return done.complete(true);
      start = Timer(wait, () {
        if (!done.isCompleted) done.complete(true);
      });
    }

    e.addListener(check);
    check();
    final playable = await done.future;
    start?.cancel();
    e.removeListener(check);
    return playable;
  }

  /// The paragraph the player is going through part by part. A voice change
  /// clears the cache but not this one: it goes on in the new voice.
  ParagraphAudioData? _playing;
  _CacheKey? _playingKey;

  void setPlaying(ParagraphAudioData? entry) {
    _playing = entry;
    _playingKey = entry == null ? null : _keyFor(entry.paragraphIndex);
  }

  /// The player holds [entry] but generation stopped partway (a pause, a new
  /// voice): generate the rest. False when that is no longer possible, e.g.
  /// another chapter or the online voice.
  bool continueParagraph(ParagraphAudioData entry) {
    final key = _keyFor(entry.paragraphIndex);
    if (!identical(entry, _playing) ||
        key != _playingKey ||
        !_speaksOnDevice(entry.paragraphText)) {
      return false;
    }
    if (entry.isValid) return true;
    if (!identical(_cache[key], entry)) {
      if (_activeRequests.containsKey(key)) return false;
      _cache[key] = entry;
    }
    if (!_activeRequests.containsKey(key)) {
      unawaited(_loadAudioForParagraph(
          entry.paragraphIndex, entry.paragraphText));
    }
    return true;
  }

  /// Top up the preload buffer (e.g. on app pause). [count] is retained for
  /// API compatibility; buffer depth is character-driven now.
  void preloadAhead(int currentIndex, List<String> allParagraphs,
      {int count = 15}) {
    _preloadAnchor = currentIndex;
    _preloadParagraphs = allParagraphs;
    _pumpPreload();
  }

  /// Clear all cached audio and start a new session. Used on voice/engine
  /// change (where every cached byte is now wrong) and available for
  /// explicit full resets.
  Future<void> clearCache() async {
    _startNewSession();
    final uris =
        _cache.values
            .where((v) => !identical(v, _playing))
            .expand((v) => v.files)
            .where(_ownsFile)
            .toList();
    _cache.clear();
    _offlineCache = null;
    if (!kIsWeb) {
      for (final path in uris) {
        try {
          final f = File(path);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
      }
    }
  }

  // ---- Internals ----

  _CacheKey _keyFor(int index) =>
      (_currentNovelName ?? '', _currentChapterNumber ?? -1, index);

  /// Bumps the generation, cancels the preload timer/buffer, and fails any
  /// in-flight completers so their awaiters unblock immediately instead of
  /// resolving into a session that no longer exists. This is the "atomic
  /// queue reset" — every field it touches is mutated synchronously, before
  /// any await, so there is no window where old and new session state can
  /// interleave.
  void _startNewSession() {
    _generation++;
    _preloadTimer?.cancel();
    _preloadTimer = null;
    _preloadAnchor = -1;
    _preloadParagraphs = const [];
    _clearFailures();
    _engine.cancelPending();
    // Old chapter's network requests are useless now — cancel them so the
    // server isn't busy generating them while the new chapter waits.
    for (final s in _streams.values) {
      s.cancel();
    }
    _streams.clear();
    if (_activeRequests.isNotEmpty) {
      final stale = _activeRequests.values.toList();
      _activeRequests.clear();
      for (final c in stale) {
        if (!c.isCompleted) c.completeError(_StaleSessionException());
      }
    }
  }

  /// Stall detection for network synthesis. There is no limit on how long a
  /// paragraph may take — long paragraphs stream for minutes — only on how
  /// long it may go without receiving any audio.
  final Map<_CacheKey, _Stream> _streams = {};

  /// Whether [index]'s in-flight network load has gone
  /// [AudioCacheConfig.stallRestart]
  /// without receiving audio. False for loads that aren't streaming from
  /// the network (on-device synthesis, files), which can't freeze that way.
  bool isStalled(int index) {
    final s = _streams[_keyFor(index)];
    return s != null &&
        DateTime.now().difference(s.lastProgress) > _config.stallRestart;
  }

  Future<ParagraphAudioData?> _loadAudioForParagraph(
    int index,
    String text, {
    bool replaceInFlight = false,
  }) async {
    final key = _keyFor(index);
    final gen = _generation;

    final existing = _cache[key];
    if (existing != null && existing.isValid && existing.paragraphText == text) {
      return existing;
    }

    final previous = _activeRequests[key];
    if (previous != null) {
      if (!replaceInFlight) return null;
      // Take over from a stalled load: its waiters unblock and fall through,
      // and its late result (if any) is harmless — same text, same key.
      _activeRequests.remove(key);
      _streams.remove(key)?.cancel();
      if (!previous.isCompleted) previous.completeError(_StaleSessionException());
    }

    final completer = Completer<void>();
    _activeRequests[key] = completer;
    // A session teardown ([_startNewSession]) can fail this completer before
    // any concurrent `getAudio` call has started listening to it. Attach a
    // swallow-error listener up front so that case never surfaces as an
    // unhandled zone exception — real listeners (the "in flight" branch of
    // [getAudio]) still get the error via their own `await`.
    unawaited(completer.future.catchError((_) {}));

    // Parts already spoken are kept; the voice continues after them.
    final entry = existing != null &&
            existing.paragraphText == text &&
            existing.parts.isNotEmpty
        ? existing
        : ParagraphAudioData(paragraphIndex: index, paragraphText: text);
    entry
      ..isLoading = true
      ..interrupted = false;
    _cache[key] = entry;

    try {
      await _loadInternal(key, gen, index, text, entry);

      if (gen != _generation) {
        // The session moved on while this was in flight — discard rather
        // than surface (possibly stale-context) audio as valid.
        if (identical(_cache[key], entry)) _cache.remove(key);
        if (!completer.isCompleted) completer.complete();
        return null;
      }

      if (entry.isValid) {
        _clearFailures();
        if (!completer.isCompleted) completer.complete();
        return entry;
      } else {
        if (!completer.isCompleted) completer.complete();
        if (identical(_cache[key], entry)) _cache.remove(key);
        return null;
      }
    } catch (e) {
      entry.isLoading = false;
      entry.audioReceived = false;
      entry.interrupted = e is TtsCancelledException;
      if (gen == _generation &&
          e is! TtsCancelledException &&
          identical(_activeRequests[key], completer)) {
        _onLoadFailed();
      }
      if (!completer.isCompleted) completer.completeError(e);
      return null;
    } finally {
      if (identical(_activeRequests[key], completer)) _activeRequests.remove(key);
      entry
        ..isLoading = false
        ..changed();
      // A load finished — advance the preload buffer, but only for the
      // session it actually belongs to.
      if (gen == _generation) {
        _pumpPreload();
      }
    }
  }

  Future<void> _loadInternal(
    _CacheKey key,
    int gen,
    int index,
    String text,
    ParagraphAudioData entry,
  ) async {
    final novel = key.$1;
    final chapter = key.$2;

    if (_useSavedAudio) {
      final bytes = await _savedAudio.downloadParagraph(
        novel: novel,
        chapter: chapter,
        playbackIndex: index,
      );
      if (gen != _generation) return;
      if (bytes == null) {
        throw StateError(
          'AudioCacheManager: recorded audio missing for paragraph $index',
        );
      }
      if (kIsWeb) {
        entry.audioUri = 'data:audio/ogg;base64,${base64Encode(bytes)}';
      } else {
        final cachePath = await _ttsCachePath(index, 'ogg');
        await File(cachePath).writeAsBytes(bytes);
        if (gen != _generation) {
          try {
            await File(cachePath).delete();
          } catch (_) {}
          return;
        }
        entry.audioUri = cachePath;
      }
      entry.audioReceived = true;
      entry.isLoading = false;
      _cache[key] = entry;
      return;
    }

    // 1. Offline-first lookup (file system only available on mobile/desktop).
    if (!kIsWeb) {
      try {
        var offline = _offlineCache;
        if (offline == null || offline.novel != novel || offline.chapter != chapter) {
          final loaded = await _loadOfflineBundle(novel, chapter);
          if (gen != _generation) return; // session moved on mid-lookup
          offline = loaded;
          // Only promote to the shared cache slot if it still matches the
          // *current* context — an old lookup resolving late must never
          // clobber a newer bundle that's already loaded.
          if (novel == _currentNovelName && chapter == _currentChapterNumber) {
            _offlineCache = offline;
          }
        }

        if (offline != null && offline.paragraphCount > 0) {
          String? uri;
          if (index == 0) {
            uri = offline.titleAudio;
          } else if (index > 0 && index <= offline.paragraphCount) {
            uri = offline.paragraphAudios[index - 1];
          }
          if (uri != null) {
            final f = File(uri);
            if (f.existsSync() && (await f.length()) > 1024) {
              if (gen != _generation) return;
              entry.audioReceived = true;
              entry.audioUri = uri;
              entry.isLoading = false;
              _cache[key] = entry;
              return;
            }
          }
        }
      } catch (_) {
        // Fall through to TTS
      }
    }

    if (gen != _generation) return;

    // 2. On-device (Kokoro) or remote TTS via the active engine. Hindi
    //    paragraphs use the Hindi voice for both roles, always online.
    final hindi = isMostlyDevanagari(text);
    final engine = hindi && _engine is! RemoteTtsEngine
        ? (_hindiEngine ??= RemoteTtsEngine())
        : _engine;
    final paragraphVoice = hindi ? _hindiVoice : _narratorVoice;
    final dialogueVoice = hindi ? _hindiVoice : _dialogueVoice;
    if (engine.isOnDevice && !kIsWeb) {
      final dir = await _ttsCacheDir();
      if (gen != _generation) return;
      await engine.synthParts(
        text: text,
        paragraphVoice: paragraphVoice,
        dialogueVoice: dialogueVoice,
        from: entry.parts.length,
        onPart: (part) {
          if (gen != _generation) return;
          final path = _audioFilePath(
              dir, '${index}_${entry.parts.length}', part.audio.format);
          // Synchronous (a few hundred KB) so parts can't change order.
          File(path).writeAsBytesSync(part.audio.bytes);
          if (part.chars > 0 && part.genMs > 0) {
            final rate =
                max(0, part.genMs - pieceOverheadMs) / part.chars;
            _genMsPerChar =
                _genMsPerChar == 0 ? rate : (_genMsPerChar + rate) / 2;
          }
          entry
            ..parts.add(AudioPart(path, part.chars, part.audioMs))
            ..partsLeft = part.remaining
            ..audioUri ??= path
            ..changed();
        },
      );
      if (gen != _generation) return;
      if (entry.parts.isEmpty) {
        throw StateError('AudioCacheManager: no audio for paragraph $index');
      }
      entry
        ..audioReceived = true
        ..isLoading = false;
      return;
    }
    final TtsAudio audio;
    if (engine is RemoteTtsEngine) {
      final stream = _Stream();
      _streams[key] = stream;
      final limit = _config.stallCancel;
      final every = limit ~/ 8 < const Duration(seconds: 5)
          ? limit ~/ 8
          : const Duration(seconds: 5);
      final watchdog = Timer.periodic(every, (_) {
        if (DateTime.now().difference(stream.lastProgress) > limit) {
          stream.cancel();
        }
      });
      try {
        audio = await engine.synthStreaming(
          text: text,
          paragraphVoice: paragraphVoice,
          dialogueVoice: dialogueVoice,
          cancelToken: stream.token,
          onProgress: stream.touch,
        );
      } finally {
        watchdog.cancel();
        if (identical(_streams[key], stream)) _streams.remove(key);
      }
    } else {
      audio = await engine.synthParagraph(
        text: text,
        paragraphVoice: paragraphVoice,
        dialogueVoice: dialogueVoice,
      );
    }

    if (gen != _generation) return; // discard — session moved on mid-synthesis

    // Mirror the >1024-byte sanity check used for offline-downloaded files
    // (see offline_content_service.dart) so a truncated/corrupt synthesis
    // result — e.g. the backend returning an empty/error body with a 200 —
    // fails loudly instead of being cached and played as silence/noise.
    if (audio.bytes.length <= 1024) {
      throw StateError(
        'AudioCacheManager: synthesized audio too small '
        '(${audio.bytes.length} bytes) to be valid',
      );
    }

    if (kIsWeb) {
      // Web has no writable file system — store audio as an in-memory data URI
      // so just_audio can load it via a standard <audio src="data:..."> element.
      final mime = audio.format == 'wav' ? 'audio/wav' : 'audio/mpeg';
      entry.audioUri = 'data:$mime;base64,${base64Encode(audio.bytes)}';
    } else {
      final cachePath = await _ttsCachePath(index, audio.format);
      await File(cachePath).writeAsBytes(audio.bytes);
      if (gen != _generation) {
        // Session moved on while writing — clean up the orphaned file
        // instead of leaving it referenced by a discarded entry.
        try {
          await File(cachePath).delete();
        } catch (_) {}
        return;
      }
      entry.audioUri = cachePath;
    }

    entry.audioReceived = true;
    entry.isLoading = false;
    _cache[key] = entry;
  }

  Future<_OfflineBundle?> _loadOfflineBundle(String novel, int chapter) async {
    final result = await offlineContentService.getOfflineChapterAudio(
      novel,
      chapter,
    );
    if (result == null) return null;
    return _OfflineBundle(
      novel: novel,
      chapter: chapter,
      titleAudio: result.titleAudio,
      paragraphAudios: result.paragraphAudios,
      paragraphCount: result.paragraphAudios.length,
    );
  }

  /// Folder holding synthesized paragraph audio (set on first write).
  String? _tempAudioDir;

  /// Only files this cache wrote itself may be deleted. Downloaded chapters
  /// are played straight from their download folder, and those must survive
  /// eviction and voice changes.
  bool _ownsFile(String path) {
    final dir = _tempAudioDir;
    return dir != null && p.isWithin(dir, path);
  }

  Future<String> _ttsCachePath(int index, String ext) async =>
      _audioFilePath(await _ttsCacheDir(), '$index', ext);

  String _audioFilePath(String dir, String name, String ext) => p.join(
      dir, 'audio_${name}_${DateTime.now().millisecondsSinceEpoch}.$ext');

  Future<String> _ttsCacheDir() async {
    final base = _cacheDirOverride ?? await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'audio_cache'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    if (_tempAudioDir == null) {
      // First write this run: files left by earlier runs are untracked and
      // would otherwise pile up. Synchronous, so it finishes before any
      // caller writes into the folder.
      _tempAudioDir = dir.path;
      try {
        for (final f in dir.listSync()) {
          if (f is File) f.deleteSync();
        }
      } catch (_) {}
    }
    return dir.path;
  }

  // ---- Preload engine ----

  void _triggerPreload(int currentIndex, List<String> allParagraphs) {
    _preloadAnchor = currentIndex;
    _preloadParagraphs = allParagraphs;
    final gen = _generation;
    _preloadTimer?.cancel();
    _preloadTimer = Timer(const Duration(milliseconds: 1), () {
      if (gen != _generation) return; // session changed before this fired
      _pumpPreload();
      _cleanupCache(currentIndex);
    });
  }

  /// Keep [_preloadChars] characters of *upcoming*
  /// audio (paragraphs after [_preloadAnchor], not counting it) ready or being
  /// generated, generating up to [AudioCacheConfig.maxConcurrentPreloads]
  /// paragraphs at once (see that field's doc for why this is safe for both
  /// engines). Each completed load re-invokes this, advancing the buffer and
  /// topping up the concurrency window until the target is met (or the
  /// chapter ends).
  void _pumpPreload() {
    final anchor = _preloadAnchor;
    final paras = _preloadParagraphs;
    if (anchor < 0 || paras.isEmpty) return;
    if (_retryTimer != null) return; // backing off after a failure
    if (!_playbackActive && (_engine.isOnDevice || _loadFailures > 0)) return;
    // One at a time and in reading order: the rest of the paragraph being
    // heard comes before the next one. Finishing it calls this again.
    if (_engine.isOnDevice && _activeRequests.isNotEmpty) return;

    var bufferedChars = 0;
    var inFlightCount = 0;
    final toStart = <int>[];

    for (var i = anchor + 1; i < paras.length; i++) {
      if (bufferedChars >= _preloadChars) break;
      if (!_engine.isOnDevice && i - anchor > _config.maxParagraphsAhead) break;

      final key = _keyFor(i);
      final cached = _cache[key];
      final ready = cached != null && cached.isValid;
      final loading =
          _activeRequests.containsKey(key) || (cached != null && cached.isLoading);
      if (ready || loading) {
        bufferedChars += paras[i].length;
        if (loading) inFlightCount++;
      } else if (inFlightCount + toStart.length < _maxPreloads) {
        // Tentatively commit to starting this one now, counting its chars
        // toward the target immediately — otherwise a full concurrency
        // window of "about to start" paragraphs wouldn't stop the scan from
        // also queuing paragraphs well past the character threshold.
        toStart.add(i);
        bufferedChars += paras[i].length;
      } else {
        // No free concurrency slot left — stop; the next completed load
        // re-invokes this and picks up scanning from here.
        break;
      }
    }

    for (final i in toStart) {
      _loadAudioForParagraph(i, paras[i]);
    }
  }

  /// Index one past the last paragraph within the upcoming character window —
  /// the furthest paragraph to keep buffered ahead of [currentIndex].
  int _preloadHorizon(int currentIndex) {
    final paras = _preloadParagraphs;
    if (paras.isEmpty) return currentIndex + 1;
    var chars = 0;
    var i = currentIndex + 1;
    while (i < paras.length && chars < _preloadChars) {
      chars += paras[i].length;
      i++;
    }
    return i;
  }

  /// Rolling window, applied on every paragraph change: keep the last
  /// [_keepBehind] paragraphs (quick replay) and the upcoming character
  /// window; delete everything else, including other chapters' audio.
  static const _keepBehind = 5;

  void _cleanupCache(int currentIndex) {
    const keepBefore = _keepBehind;
    final keepStart = max(0, currentIndex - keepBefore);
    final keepEnd = _preloadHorizon(currentIndex);
    final novel = _currentNovelName;
    final chapter = _currentChapterNumber;

    final toDelete = <_CacheKey>[];
    final filesToDelete = <String>[];

    _cache.forEach((key, data) {
      // Entries from a chapter other than the current one are always
      // evictable — they can only be here because a stale load slipped
      // through before its session was fully torn down.
      final sameContext = key.$1 == novel && key.$2 == chapter;
      final index = key.$3;
      if (!sameContext || index < keepStart || index >= keepEnd) {
        toDelete.add(key);
        filesToDelete.addAll(data.files.where(_ownsFile));
      }
    });

    for (final key in toDelete) {
      _cache.remove(key);
    }

    if (!kIsWeb) {
      for (final path in filesToDelete) {
        () async {
          try {
            final f = File(path);
            if (f.existsSync()) await f.delete();
          } catch (_) {}
        }();
      }
    }
  }
}

/// One network synthesis in flight: when audio last arrived, and its cancel
/// handle.
class _Stream {
  final CancelToken token = CancelToken();
  DateTime lastProgress = DateTime.now();
  void touch() => lastProgress = DateTime.now();
  void cancel() {
    if (!token.isCancelled) token.cancel('stalled or superseded');
  }
}

class _OfflineBundle {
  final String novel;
  final int chapter;
  final String? titleAudio;
  final List<String?> paragraphAudios;
  final int paragraphCount;
  _OfflineBundle({
    required this.novel,
    required this.chapter,
    required this.titleAudio,
    required this.paragraphAudios,
    required this.paragraphCount,
  });
}
